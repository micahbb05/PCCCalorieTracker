import CoreGraphics
import Foundation
import FoundationModels
import ImageIO

/// Why this iPhone has no estimate, in words for the user.
nonisolated struct OnDeviceEstimateError: LocalizedError {
    let message: String
    var problem: AIJob.Problem?

    var errorDescription: String? { message }

    static let failed = OnDeviceEstimateError(message: "This iPhone couldn't estimate that. Try again.")
    static let label = OnDeviceEstimateError(message: "Couldn't read this label", problem: .label)
    static let numbers = OnDeviceEstimateError(message: "Couldn't read these numbers", problem: .numbers)
    static let photo = OnDeviceEstimateError(message: "Couldn't tell what this is", problem: .photo)
}

/// Estimates food photos and described meals with Apple's on-device model, free and without a connection.
///
/// The model only names the foods and how much there was, and isn't asked about words that are clear without it.
/// Calories come from the food list in the app, and the model's own numbers are used just for foods that aren't
/// in it. Answers have the server's JSON shape.
nonisolated enum OnDeviceFoodEstimator {
    /// `needsUpdate` is an iPhone that could do it, on an older iOS.
    enum Support { case ready, turnedOff, needsUpdate, missing }

    static var support: Support {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["AI_PHONE"] {
        case "off": return .turnedOff
        case "old": return .needsUpdate
        case "none": return .missing
        case .some: return .ready
        case nil: break
        }
        #endif
        guard #available(iOS 27.0, macOS 27.0, *) else {
            // Before iOS 26 nothing says so, but every device with Apple Intelligence has 8 GB of memory, and no other iPhone does.
            guard #available(iOS 26.0, macOS 26.0, *) else {
                return ProcessInfo.processInfo.physicalMemory > 7_000_000_000 ? .needsUpdate : .missing
            }
            // iOS 26 already knows whether the iPhone itself is able to.
            return SystemLanguageModel.default.availability == .unavailable(.deviceNotEligible) ? .missing : .needsUpdate
        }
        return switch SystemLanguageModel.default.availability {
        case .unavailable(.deviceNotEligible): .missing
        case .unavailable(.appleIntelligenceNotEnabled): .turnedOff
        // One that is still downloading says so when it is asked.
        default: .ready
        }
    }

    /// Everything eaten of one food, as the model sees it.
    struct Guess: Sendable {
        var name: String
        var amount: Double
        var unit: String
        /// What the whole amount weighs. Zero when unknown.
        var grams = 0.0
        var calories = 0.0
        var protein = 0.0
        var carbs = 0.0
        var fat = 0.0
    }

    // MARK: - Estimating

    /// - Parameter onEstimate: Called when the food has to be estimated, and not when its numbers are written in the photo.
    static func estimate(_ request: AIJobRequest, onEstimate: @escaping @Sendable () -> Void = {}) async throws -> Data {
        #if DEBUG
        if let answer = try await standIn(request, onEstimate: onEstimate) { return answer }
        #endif
        guard #available(iOS 27.0, macOS 27.0, *) else { throw OnDeviceEstimateError.failed }
        if let reason = OnDeviceNutritionReader.unavailableReason { throw OnDeviceEstimateError(message: reason) }
        let work = Task {
            await OnDeviceReadingQueue.shared.run { () -> Result<Data, any Error> in
                do { return .success(try await answer(request, onEstimate: onEstimate)) } catch { return .failure(error) }
            }
        }
        let limit = Task {
            try await Task.sleep(for: .seconds(90))
            work.cancel()
        }
        defer { limit.cancel() }
        let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard let result else { throw OnDeviceEstimateError.failed }
        do {
            return try result.get()
        } catch let error as OnDeviceEstimateError {
            throw error
        } catch {
            throw OnDeviceEstimateError.failed
        }
    }

    @available(iOS 27.0, macOS 27.0, *)
    private static func answer(_ request: AIJobRequest, onEstimate: @Sendable () -> Void) async throws -> Data {
        var previous = request.previous
        let pictures = request.images.prefix(4).compactMap { picture($0, side: 1024) }
        guard pictures.count == min(request.images.count, 4) else { throw OnDeviceEstimateError.photo }

        if request.images.count == 1, previous.isEmpty {
            let reading = await OnDeviceNutritionReader.attempt(request.images[0], prefersWeight: request.prefersWeight, fromRecipes: true)
            switch (reading.json, reading.kind) {
            case let (json?, _) where request.details.isEmpty: return json
            // "I had half" applies to the numbers that were read.
            case let (json?, _): previous = items(in: json)
            case (nil, .label): throw OnDeviceEstimateError.label
            // A guess at food in a picture of text would be made up.
            case (nil, .statedNumbers): throw OnDeviceEstimateError.numbers
            case (nil, .server("recipe")): throw OnDeviceEstimateError(message: "This iPhone can't read recipes from photos.")
            case (nil, _): break
            }
        }
        onEstimate()

        let units = request.prefersWeight ? "Give amounts in oz, except foods people count, such as eggs or slices." : "Give amounts in household units, such as cups, tbsp, slices or pieces."
        if previous.isEmpty, pictures.isEmpty { return try json(try await described(request.text)) }
        let guesses: [Guess]
        if !previous.isEmpty {
            let list = previous.map { "- \($0.name), \($0.amount.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))) \($0.unit)" }.joined(separator: "\n")
            guesses = try await ask(
                "You correct a list of foods someone ate. Return the whole list after the correction. Keep foods it doesn't mention exactly as they are.",
                "The list:\n\(list)\n\nThe correction: \(request.details)", []
            )
        } else {
            let note = request.details.isEmpty ? "" : " The person who ate it says: \(request.details)"
            guesses = try await ask(
                "You list the foods in a photo of a meal and estimate how much of each there is. Use plates, forks and hands for scale. List nothing when there is no food. \(units)",
                (pictures.count > 1 ? "These photos show the same meal. " : "") + "What foods are here, and how much of each?" + note, pictures
            )
        }
        if guesses.isEmpty, !pictures.isEmpty { throw OnDeviceEstimateError.photo }
        var items: [AIJobDraft.Item] = []
        for guess in guesses { items.append(await numbers(for: guess, keeping: previous)) }
        return try json(items)
    }

    @available(iOS 27.0, macOS 27.0, *)
    private static func described(_ text: String) async throws -> [AIJobDraft.Item] {
        var items: [AIJobDraft.Item] = []
        var parts: [String] = []
        for part in text.split(whereSeparator: { ",;+\n".contains($0) }).map({ $0.trimmingCharacters(in: .whitespaces) }) where !part.isEmpty {
            // Only what isn't clear is asked about, as the model can spoil amounts that were.
            let pieces = Self.pieces(of: part)
            var hasClear = false
            for piece in pieces where !hasClear { hasClear = await writtenFood(piece) != nil }
            let isWhole = await writtenFood(part) != nil
            parts += hasClear && !isWhole ? pieces : [part]
        }
        for part in parts {
            if let clear = await written(part) {
                items += clear
                continue
            }
            let guesses = try await ask(
                """
                You list the foods in a description of a meal, with how much of each was eaten. List every food that is mentioned and no others. \
                Keep the name of a restaurant or brand with its food. Copy the amount and the unit as they are written. \
                When there is no amount, use one typical portion.
                """,
                "I ate: \(part)", []
            )
            for guess in guesses { items.append(await numbers(for: guess)) }
        }
        return items
    }

    // MARK: - Plain words

    /// The foods in words that need no model, such as "2 eggs" or "toast with a tbsp of butter". Nil unless all of it is clear.
    static func written(_ text: String) async -> [AIJobDraft.Item]? {
        if let whole = await writtenFood(text) { return [whole] }
        let parts = pieces(of: text)
        guard parts.count > 1 else { return nil }
        var items: [AIJobDraft.Item] = []
        for part in parts {
            guard let item = await writtenFood(part) else { return nil }
            items.append(item)
        }
        return items
    }

    private static func pieces(of text: String) -> [String] {
        text.replacing(#/\s(?:and|with|&|plus)\s/#.ignoresCase(), with: "\n").split(separator: "\n").map(String.init)
    }

    private static let counts: [String: Double] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "half": 0.5, "½": 0.5, "¼": 0.25, "¾": 0.75, "⅓": 1.0 / 3, "⅔": 2.0 / 3,
    ]

    private static func writtenFood(_ text: String) async -> AIJobDraft.Item? {
        var words = text.lowercased().replacing(#/(\d)([a-z])/#) { "\($0.1) \($0.2)" }.split(separator: " ").map(String.init)
        var amount: Double?
        while let first = words.first {
            let fraction = first.split(separator: "/").compactMap { Double($0) }
            let number = Double(first) ?? counts[first] ?? (fraction.count == 2 && fraction[1] > 0 ? fraction[0] / fraction[1] : nil)
            guard let number else { break }
            // "1 1/2" adds up, and "half a" is still a half.
            if let before = amount { amount = number < 1 && before >= 1 ? before + number : before * number } else { amount = number }
            words.removeFirst()
        }
        var unit = ""
        if amount != nil, words.count > 1 {
            if words[0] == "fl", words[1] == "oz" { words.removeSubrange(0...1); unit = "fl oz" }
            else if size(words[0]) != nil || ["slice", "slices", "piece", "pieces"].contains(words[0]) { unit = words.removeFirst() }
        }
        if words.first == "of" { words.removeFirst() }
        let name = words.joined(separator: " ")
        guard !name.isEmpty, !name.contains(where: \.isNumber), let entry = await listed(name) else { return nil }
        let eaten = Guess(name: name, amount: amount ?? 1, unit: unit)
        if unit.isEmpty, let amount, let count = entry.units?.count {
            let counted = Guess(name: name, amount: amount, unit: count)
            if let scale = portion(of: entry, eaten: counted) {
                return item(name, amount, count, entry.calories * scale, entry.nutrients.mapValues { $0 * scale })
            }
        }
        guard !unit.isEmpty else {
            let isCounted = size(entry.unit) == nil
            // "2 eggs" is two of what the list has one of. "2 lattes" is two servings.
            let scale = amount.map { isCounted ? $0 / max(entry.amount, 0.01) : $0 } ?? 1
            return item(name, entry.amount * scale, entry.unit, entry.calories * scale, entry.nutrients.mapValues { $0 * scale })
        }
        guard let scale = portion(of: entry, eaten: eaten) else { return nil }
        return item(name, eaten.amount, unit, entry.calories * scale, entry.nutrients.mapValues { $0 * scale })
    }

    // MARK: - The model

    @available(iOS 27.0, macOS 27.0, *)
    @Generable
    struct FoodAnswer {
        @Guide(description: "Plain food name with how it was cooked, such as grilled chicken breast. No amounts") var name: String
        @Guide(description: "How much was eaten, as a decimal") var amount: Double
        @Guide(description: "Unit of the amount, such as oz, cup, slice, egg or tbsp") var unit: String
        @Guide(description: "What that whole amount weighs in grams") var grams: Double
        @Guide(description: "Calories in that whole amount") var calories: Double
        @Guide(description: "Protein in grams") var protein: Double
        @Guide(description: "Carbohydrate in grams") var carbs: Double
        @Guide(description: "Fat in grams") var fat: Double
    }

    @available(iOS 27.0, macOS 27.0, *)
    @Generable
    struct MealAnswer {
        @Guide(description: "Each food once", .maximumCount(12)) var foods: [FoodAnswer]
    }

    @available(iOS 27.0, macOS 27.0, *)
    private static func ask(_ instructions: String, _ request: String, _ pictures: [CGImage]) async throws -> [Guess] {
        // The stricter safety check often stops harmless food by mistake.
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        let session = LanguageModelSession(model: model, instructions: instructions)
        let answer = try await session.respond(generating: MealAnswer.self, options: GenerationOptions(sampling: .greedy)) {
            request
            for picture in pictures { Attachment(picture) }
        }.content
        return answer.foods.compactMap { food in
            let name = food.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, food.amount > 0 else { return nil }
            return Guess(
                name: name, amount: food.amount, unit: unit(food.unit), grams: max(food.grams, 0),
                calories: max(food.calories, 0), protein: max(food.protein, 0), carbs: max(food.carbs, 0), fat: max(food.fat, 0)
            )
        }
    }

    /// The model sometimes repeats the amount in the unit, or has no word for it.
    private static func unit(_ text: String) -> String {
        let words = text.lowercased().split(separator: " ").filter { Double($0) == nil }
        let unit = words.joined(separator: " ")
        return ["", "one", "unit", "units", "whole", "item", "portion"].contains(unit) ? "serving" : unit
    }

    private static func picture(_ data: Data, side: Int) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap {
            CGImageSourceCreateThumbnailAtIndex($0, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: side,
            ] as CFDictionary)
        }
    }

    // MARK: - Numbers

    private static func json(_ foods: [AIJobDraft.Item]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "mode": "food_photo", "estimatedHere": true,
            "items": foods.map { food -> [String: Any] in
                [
                    "name": food.name, "servingAmount": food.amount, "servingUnit": food.unit, "estimatedServings": 1, "calories": food.calories,
                    "protein": food.nutrients["g_protein"] ?? 0, "sourceType": "estimated", "nutrients": food.nutrients,
                ]
            },
        ] as [String: Any])
    }

    /// The numbers for one food: unchanged for one that was already listed, otherwise from the food list, and from the model as a last resort.
    static func numbers(for guess: Guess, keeping previous: [AIJobDraft.Item] = []) async -> AIJobDraft.Item {
        let words = Set(CommonFoods.words(guess.name))
        if let same = previous.first(where: { Set(CommonFoods.words($0.name)) == words }), same.amount > 0,
           let scale = ratio(guess.amount, guess.unit, to: same.amount, same.unit) {
            return item(same.name, guess.amount, guess.unit, Double(same.calories) * scale, same.nutrients.mapValues { Double($0) * scale })
        }
        if let entry = await listed(guess.name), let scale = portion(of: entry, eaten: guess) {
            return item(guess.name, guess.amount, guess.unit, entry.calories * scale, entry.nutrients.mapValues { $0 * scale })
        }
        let fromMacros = guess.protein * 4 + guess.carbs * 4 + guess.fat * 9
        return item(
            guess.name, guess.amount, guess.unit.isEmpty ? "serving" : guess.unit, guess.calories > 0 ? guess.calories : fromMacros,
            ["g_protein": guess.protein, "g_carbs": guess.carbs, "g_fat": guess.fat]
        )
    }

    private static func item(_ name: String, _ amount: Double, _ unit: String, _ calories: Double, _ nutrients: [String: Double]) -> AIJobDraft.Item {
        func whole(_ value: Double) -> Int { Int(min(max(value, 0), 99_999).rounded()) }
        return AIJobDraft.Item(
            name: name.prefix(1).uppercased() + name.dropFirst(), amount: max(amount, 0.01), unit: unit, calories: whole(calories), nutrients: nutrients.mapValues(whole)
        )
    }

    /// Words that don't make it another food.
    private static let plainWords: Set<String> = [
        "grilled", "baked", "roasted", "steamed", "boiled", "sauteed", "cooked", "homemade", "sliced", "chopped", "whole", "large", "medium", "small",
        "boneless", "skinless", "lean", "extra", "without", "skin", "plain", "regular", "unsalted", "salted", "enriched", "long", "grain",
        "raw", "dry", "uncooked", "fat", "reduced", "meat", "only", "classic", "original", "traditional",
    ]

    /// The food in the list with this name. Never a guess: "toast" isn't avocado toast.
    static func listed(_ name: String) async -> CommonFoods.Entry? {
        let words = CommonFoods.words(name)
        let plain = words.filter { !plainWords.contains($0) }
        for typed in [words, plain] where !typed.isEmpty {
            let text = typed.joined(separator: " ")
            let found = await CommonFoods.results(for: text)
            func isSame(_ entry: CommonFoods.Entry) -> Bool {
                if entry.aliases.contains(where: { $0 == text }) { return true }
                let own = Set(entry.words), brand = Set(CommonFoods.words(entry.brand)), size = Set(CommonFoods.words(entry.size))
                return Set(typed).isSubset(of: own.union(brand).union(size)) && own.subtracting(typed).subtracting(brand).isSubset(of: plainWords)
            }
            let raw: Set<String> = ["raw", "dry", "uncooked"]
            let same = found.isMenu ? [] : found.foods.filter(isSame)
            // People eat it cooked unless they say so.
            if let food = same.first(where: { raw.isDisjoint(with: $0.words) }) ?? same.first { return food }
            if !found.isMenu, let sizes = found.restaurantFoods.first(where: { $0.entries.contains(where: isSame) }) {
                return isSame(sizes.entries[sizes.usual]) ? sizes.entries[sizes.usual] : sizes.entries.first(where: isSame)
            }
        }
        return nil
    }

    /// How many of the entry's servings were eaten. Nil when the units can't be compared.
    static func portion(of entry: CommonFoods.Entry, eaten guess: Guess) -> Double? {
        if let exact = ratio(guess.amount, guess.unit, to: entry.amount, entry.unit) { return exact }
        // Such as 2 eggs, where the list has "1 large egg", or 1 burger where it has a serving.
        if size(guess.unit) == nil, size(entry.unit) == nil,
           entry.kind == .restaurant || ["serving", "piece"].contains(guess.unit) || CommonFoods.words(guess.unit).contains(where: { entry.unit.lowercased().contains($0) }) {
            return guess.amount / max(entry.amount, 0.01)
        }
        guard entry.metricAmount > 0 else { return nil }
        if let units = entry.units {
            // 2 large eggs, or a cup of rice, by what the list says one weighs.
            let size = units.size(of: guess.unit) ?? guess.unit.split(separator: " ").lazy.compactMap { units.size(of: String($0)) }.first
            if let size { return guess.amount * size / entry.metricAmount }
            if ["", "serving", "piece"].contains(guess.unit) { return guess.amount * (units.count.flatMap(units.size) ?? entry.metricAmount) / entry.metricAmount }
        }
        if let exact = ratio(guess.amount, guess.unit, to: entry.metricAmount, entry.metricUnit) { return exact }
        return guess.grams > 0 && entry.metricUnit == "g" ? guess.grams / entry.metricAmount : nil
    }

    private static func ratio(_ amount: Double, _ unit: String, to other: Double, _ otherUnit: String) -> Double? {
        guard other > 0 else { return nil }
        let (a, b) = (size(unit), size(otherUnit))
        if let a, let b { return a.isWeight == b.isWeight ? amount * a.scale / (other * b.scale) : nil }
        guard a == nil, b == nil else { return nil }
        return CommonFoods.words(unit) == CommonFoods.words(otherUnit) ? amount / other : nil
    }

    /// In grams or milliliters.
    private static func size(_ unit: String) -> (scale: Double, isWeight: Bool)? {
        switch unit.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". ")) {
        case "g", "gram", "grams": (1, true)
        case "oz", "ounce", "ounces": (28.3495, true)
        case "lb", "lbs", "pound", "pounds": (453.592, true)
        case "kg": (1000, true)
        case "ml", "milliliter", "milliliters": (1, false)
        case "l", "liter", "liters": (1000, false)
        case "cup", "cups": (240, false)
        case "tbsp", "tablespoon", "tablespoons": (15, false)
        case "tsp", "teaspoon", "teaspoons": (5, false)
        case "fl oz", "fluid ounce", "fluid ounces": (29.5735, false)
        default: nil
        }
    }

    private static func items(in json: Data) -> [AIJobDraft.Item] {
        let body = try? JSONSerialization.jsonObject(with: json) as? [String: Any]
        return (body?["items"] as? [[String: Any]] ?? []).compactMap { item in
            guard let name = item["name"] as? String, let amount = item["servingAmount"] as? Double, let unit = item["servingUnit"] as? String,
                  let calories = item["calories"] as? Int else { return nil }
            return AIJobDraft.Item(name: name, amount: amount, unit: unit, calories: calories, nutrients: item["nutrients"] as? [String: Int] ?? [:])
        }
    }

    // MARK: - Missing nutrients

    /// How much of a nutrient each food has, matched to its calories. Nil for one that isn't known.
    static func amounts(of nutrient: String, named label: String, unit: String, in foods: [(name: String, question: String, calories: Int)]) async throws -> [Int?] {
        var found: [Int?] = []
        for food in foods {
            if let entry = await listed(food.name), entry.calories > 0, let amount = entry.nutrients[nutrient] {
                found.append(Int((amount * Double(food.calories) / entry.calories).rounded()))
                continue
            }
            #if DEBUG
            if ProcessInfo.processInfo.environment["AI_PHONE"] != nil { found.append(nil); continue }
            #endif
            guard #available(iOS 27.0, macOS 27.0, *), OnDeviceNutritionReader.unavailableReason == nil else { found.append(nil); continue }
            let amount = await OnDeviceReadingQueue.shared.run { () -> Double? in
                let session = LanguageModelSession(instructions: "You estimate how much of a nutrient is in a food, for a typical version of it.")
                return try? await session.respond(
                    to: "How much \(label.lowercased()), in \(unit), is in this whole amount: \(food.question)?", generating: Double.self,
                    options: GenerationOptions(sampling: .greedy)
                ).content
            } ?? nil
            found.append(amount.map { Int(min(max($0, 0), 99_999).rounded()) })
        }
        return found
    }

    // MARK: - Tests

    #if DEBUG
    /// Takes the model's place where a test asks for it. The food list and everything after it are the real ones.
    private static func standIn(_ request: AIJobRequest, onEstimate: () -> Void) async throws -> Data? {
        guard let mode = ProcessInfo.processInfo.environment["AI_PHONE"] else { return nil }
        if request.images.isEmpty {
            onEstimate()
            try await Task.sleep(for: .seconds(1))
            var items: [AIJobDraft.Item] = []
            for part in request.text.split(separator: ",") { items += await written(part.trimmingCharacters(in: .whitespaces)) ?? [] }
            return try json(items)
        }
        switch mode {
        case "blur":
            try await Task.sleep(for: .seconds(1))
            throw OnDeviceEstimateError.label
        case "numbers":
            try await Task.sleep(for: .seconds(1))
            throw OnDeviceEstimateError.numbers
        case "label":
            try await Task.sleep(for: .seconds(1))
            return Data(#"{"mode":"nutrition_label","macrosStated":false,"readHere":true,"items":[{"name":"Greek yogurt","servingAmount":1,"servingUnit":"cup","estimatedServings":1,"calories":120,"protein":15,"sourceType":"real","nutrients":{"calories":120,"g_protein":15,"g_carbs":8,"g_fat":3}}]}"#.utf8)
        default:
            onEstimate()
            try await Task.sleep(for: .seconds(1))
            if mode == "unclear" { throw OnDeviceEstimateError.photo }
            var items: [AIJobDraft.Item] = []
            for guess in [
                Guess(name: "chicken breast", amount: 4, unit: "oz"), Guess(name: "white rice", amount: 1, unit: "cup", grams: 158),
                Guess(name: "green beans", amount: 0.5, unit: "cup", grams: 62),
            ] { items.append(await numbers(for: guess, keeping: request.previous)) }
            return try json(items)
        }
    }
    #endif
}
