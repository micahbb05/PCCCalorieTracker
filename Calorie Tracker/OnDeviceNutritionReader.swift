import CoreGraphics
import Foundation
import FoundationModels
import ImageIO
import UniformTypeIdentifiers
import Vision

// Compiled into both the app and the share extension.

/// Reads nutrition labels and screenshots with written numbers using Apple's on-device model.
///
/// Every answer needs two readings that agree: the model's, and one taken from the recognized text by plain
/// rules. Anything unusual, unclear or in disagreement returns nil, and the caller sends the picture to the server.
nonisolated enum OnDeviceNutritionReader {
    static let enabledKey = "readNutritionOnDevice"

    /// Set while AI needs a subscription, when reading here saves everyone's Pro estimates.
    static let planReadsKey = "aiPlanReadsLabels"

    /// In the shared group, so the share extension sees it too.
    static var isEnabled: Bool {
        guard let defaults = UserDefaults(suiteName: "group.Micah.Calorie-Tracker") else { return false }
        return defaults.bool(forKey: enabledKey) || defaults.bool(forKey: planReadsKey)
    }

    /// Why this device can't do it, or nil when it can.
    static var unavailableReason: String? {
        guard #available(iOS 27.0, macOS 27.0, *) else { return "Needs iOS 27." }
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(.deviceNotEligible): return "This iPhone doesn't have Apple Intelligence."
        case .unavailable(.appleIntelligenceNotEnabled): return "Turn on Apple Intelligence in iOS Settings to use this."
        case .unavailable(.modelNotReady): return "Apple Intelligence is still getting ready. Try again later."
        case .unavailable: return "Apple Intelligence isn't available right now."
        }
    }

    /// The server's JSON shape for this picture, or nil when the server should read it.
    static func read(_ imageData: Data, prefersWeight: Bool, timeout: Duration = .seconds(20)) async -> Data? {
        guard #available(iOS 27.0, macOS 27.0, *), unavailableReason == nil else { return nil }
        // Text recognition can't be interrupted, so the wait ends without it instead of waiting for it to stop.
        let reading = Task { await OnDeviceReadingQueue.shared.run { await attempt(imageData, prefersWeight: prefersWeight).json } ?? nil }
        let (answers, answer) = AsyncStream.makeStream(of: Data?.self)
        Task { answer.yield(await reading.value) }
        let limit = Task {
            try? await Task.sleep(for: timeout)
            answer.yield(nil)
        }
        defer {
            reading.cancel()
            limit.cancel()
            answer.finish()
        }
        return await answers.first { _ in true } ?? nil
    }

    /// The food in a result, for the share extension, which doesn't have the app's own types.
    static func foodName(in result: Data) -> String? {
        let body = try? JSONSerialization.jsonObject(with: result) as? [String: Any]
        return (body?["items"] as? [[String: Any]])?.first?["name"] as? String
    }

    /// Whether the picture is a label big enough to read here. Doesn't ask the model.
    static func isLabel(_ imageData: Data) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil), let text = try? RecognizedNutritionText(image) else { return false }
            return NutritionImageSorter.sort(text, isScreenshot: ScreenshotMark.isScreenshot(source)) == .label
        }.value
    }

    struct Attempt {
        var kind: NutritionImageSorter.Kind
        var json: Data?
        /// Why the server has to read it, for testing.
        var note = ""
    }

    @available(iOS 27.0, macOS 27.0, *)
    /// - Parameter fromRecipes: Reads one serving's numbers from a recipe that states them. Otherwise recipes are for the server, which can import them.
    static func attempt(_ imageData: Data, prefersWeight: Bool, fromRecipes: Bool = false) async -> Attempt {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 1800,
              ] as CFDictionary),
              let text = try? RecognizedNutritionText(image) else {
            return Attempt(kind: .server("unreadable"))
        }
        return await attempt(image, text: text, isScreenshot: ScreenshotMark.isScreenshot(source), prefersWeight: prefersWeight, fromRecipes: fromRecipes)
    }

    @available(iOS 27.0, macOS 27.0, *)
    static func attempt(_ image: CGImage, text: RecognizedNutritionText, isScreenshot: Bool, prefersWeight: Bool, fromRecipes: Bool = false) async -> Attempt {
        var kind = NutritionImageSorter.sort(text, isScreenshot: isScreenshot)
        // A label held up to the camera is often small. It is only the food when no meal is in the picture.
        let isSmallLabel = kind == NutritionImageSorter.smallLabel
        if isSmallLabel, !MealCheck.showsMeal(image) { kind = .label }
        // A small label that can't be read counts as unread, so offline estimates still look at the food.
        func unread(_ note: String) -> Attempt { Attempt(kind: isSmallLabel ? NutritionImageSorter.smallLabel : kind, note: note) }
        var text = text, title = ""
        if fromRecipes, isScreenshot, kind != .label, let serving = StatedText.servingPart(of: text) {
            title = text.names.prefix(8).joined(separator: "\n").filter { !$0.isNumber }
            (kind, text) = (.statedNumbers, serving)
        }
        do {
            let reading: NutritionReading
            switch kind {
            case .server: return Attempt(kind: kind)
            case .label: reading = try await label(image, text: text, prefersWeight: prefersWeight)
            case .statedNumbers: reading = try await statedNumbers(image, text: text, title: title, prefersWeight: prefersWeight)
            }
            return Attempt(kind: kind, json: try reading.json())
        } catch let problem as Disagreement {
            return unread(problem.reason)
        } catch {
            return unread("model error: \(error.localizedDescription)")
        }
    }

    struct Disagreement: Error { let reason: String }

    // MARK: - Labels

    @available(iOS 27.0, macOS 27.0, *)
    @Generable
    struct LabelAnswer {
        @Guide(description: "Product name if it is written, otherwise empty") var productName: String
        @Guide(description: "Household serving amount as a decimal, such as 0.67 for 2/3 cup") var servingAmount: Double?
        @Guide(description: "Household serving unit, such as cup, bar, slices or tbsp") var servingUnit: String?
        @Guide(description: "Serving size in grams or milliliters") var servingWeight: Double?
        @Guide(description: "Calories in one serving") var calories: Double?
        @Guide(description: "Total fat in grams") var fat: Double?
        @Guide(description: "Total carbohydrate in grams") var carbs: Double?
        @Guide(description: "Protein in grams") var protein: Double?
    }

    @available(iOS 27.0, macOS 27.0, *)
    private static func label(_ image: CGImage, text: RecognizedNutritionText, prefersWeight: Bool) async throws -> NutritionReading {
        let answer = try await answer(LabelAnswer.self, from: closeUp(of: image, text: text), instructions: """
        Copy the numbers printed on a nutrition label, for one serving. Never estimate, and never use the percent daily values. \
        Leave out anything that is not printed.
        """, request: "Copy the nutrition facts from this label.")
        return try NutritionReading(label: .init(
            name: answer.productName, servingAmount: answer.servingAmount, servingUnit: answer.servingUnit,
            servingWeight: answer.servingWeight, calories: answer.calories, protein: answer.protein,
            carbs: answer.carbs, fat: answer.fat
        ), text: text, prefersWeight: prefersWeight)
    }

    /// Copying what a label says is a transformation, which the stricter safety check often stops by mistake.
    @available(iOS 27.0, macOS 27.0, *)
    private static var model: SystemLanguageModel { SystemLanguageModel(guardrails: .permissiveContentTransformations) }

    /// Asks about a picture. The model's safety check sometimes stops harmless labels, and a slightly
    /// smaller copy usually passes.
    @available(iOS 27.0, macOS 27.0, *)
    private static func answer<Answer: Generable>(
        _ type: Answer.Type, from image: CGImage, instructions: String, request: String
    ) async throws -> Answer {
        func ask(_ image: CGImage) async throws -> Answer {
            try await LanguageModelSession(model: model, instructions: instructions)
                .respond(generating: type, options: GenerationOptions(sampling: .greedy)) {
                    request
                    Attachment(image)
                }.content
        }
        do {
            return try await ask(image)
        } catch {
            guard !Task.isCancelled, let smaller = resized(image, by: 0.8) else { throw error }
            return try await ask(smaller)
        }
    }

    private static func resized(_ image: CGImage, by scale: Double) -> CGImage? {
        let width = Int(Double(image.width) * scale), height = Int(Double(image.height) * scale)
        guard width > 0, height > 0, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// Only the label, so its small print isn't lost when the model shrinks the picture.
    private static func closeUp(of image: CGImage, text: RecognizedNutritionText) -> CGImage {
        let printed = text.rows.indices.filter {
            LabelText.isNutrientRow(text.rows[$0]) || text.rows[$0].has(#"nutrition facts|supplement facts|serving|calories"#)
        }
        let label = printed.flatMap { text.pieceRows[$0].map(\.place) }.reduce(CGRect.null) { $0.union($1) }
        guard !label.isNull else { return image }
        let margin = max(label.width, label.height) * 0.04
        return image.cropping(to: label.insetBy(dx: -margin, dy: -margin).integral) ?? image
    }

    // MARK: - Screenshots

    @available(iOS 27.0, macOS 27.0, *)
    @Generable
    struct StatedAnswer {
        @Guide(description: "Short name of the food or whole meal, without numbers") var foodName: String
        @Guide(description: "Total calories") var calories: Double?
        @Guide(description: "Total protein in grams") var protein: Double?
        @Guide(description: "Total carbohydrate in grams") var carbs: Double?
        @Guide(description: "Total fat in grams") var fat: Double?
    }

    @available(iOS 27.0, macOS 27.0, *)
    private static func statedNumbers(_ image: CGImage, text: RecognizedNutritionText, title: String, prefersWeight: Bool) async throws -> NutritionReading {
        if let reason = StatedText.needsJudgment(text) { throw Disagreement(reason: reason) }
        let rules = """
        Copy the calories and macros written for a food. Never estimate. \
        If a total is given, use the total, not its parts. Leave out anything that is not written.
        """
        let answer: StatedAnswer
        if StatedText.isLaidOut(text), StatedText.totalPart(of: text) == nil {
            // Which number belongs to which name is only clear from where they are.
            answer = try await Self.answer(StatedAnswer.self, from: image, instructions: rules, request: "Copy the numbers from this screenshot.")
        } else {
            // Given everything, the model tends to copy the first food instead of the total.
            let request = StatedText.totalPart(of: text).map {
                "Foods, for the name only:\n\(text.names.joined(separator: "\n").filter { !$0.isNumber })\n\nTheir total:\n\($0)"
            } ?? (title.isEmpty ? "" : "The top of the page, for the name only:\n\(title)\n\n") + "Text in the screenshot:\n\(text.names.joined(separator: "\n"))"
            // The model can copy "~1,000" as 900.
            let plain = request.replacing(#/[~≈]\s?(\d)/#) { "\($0.1)" }.replacing(#/(\d),(\d{3})(?!\d)/#) { "\($0.1)\($0.2)" }
            answer = try await LanguageModelSession(model: model, instructions: rules)
                .respond(to: plain, generating: StatedAnswer.self, options: GenerationOptions(sampling: .greedy)).content
        }
        return try NutritionReading(stated: .init(
            name: answer.foodName, calories: answer.calories, protein: answer.protein, carbs: answer.carbs, fat: answer.fat
        ), text: text, prefersWeight: prefersWeight)
    }
}

/// The model fails when it is asked several things at once, so readings and estimates take turns.
actor OnDeviceReadingQueue {
    static let shared = OnDeviceReadingQueue()
    private var last: Task<Void, Never>?

    /// Nil when it was cancelled before its turn.
    func run<Answer: Sendable>(_ work: @escaping @Sendable () async -> Answer) async -> Answer? {
        let previous = last
        let task = Task { () -> Answer? in
            _ = await previous?.value
            return Task.isCancelled ? nil : await work()
        }
        last = Task { _ = await task.value }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }
}

// MARK: - Screenshot mark

/// iOS notes in a picture's details that it is a screenshot. Shrinking a picture drops the details, so
/// `AIJobImagePreparer` writes the note back.
nonisolated enum ScreenshotMark {
    static let properties = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "Screenshot"]] as [CFString: Any]

    static func isScreenshot(_ source: CGImageSource) -> Bool {
        let details = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let exif = details[kCGImagePropertyExifDictionary] as? [CFString: Any]
        if (exif?[kCGImagePropertyExifUserComment] as? String)?.contains("Screenshot") == true { return true }
        let tiff = details[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        if tiff?[kCGImagePropertyTIFFMake] != nil || exif?[kCGImagePropertyExifFNumber] != nil { return false }
        return CGImageSourceGetType(source) as String? == UTType.png.identifier
    }
}

// MARK: - Recognized text

/// The words in a picture, put back into rows even when the picture is tilted.
nonisolated struct RecognizedNutritionText {
    struct Piece {
        var text: String
        /// Straightened, in pixels, from the top left.
        var box: CGRect
        /// Where it is in the picture itself, in pixels from the top left.
        var place = CGRect.null
    }

    /// Pieces of each row from left to right, rows from top to bottom.
    let pieceRows: [[Piece]]
    /// Lowercased except for `names`, with common misreadings repaired.
    let rows: [String]
    let names: [String]
    let size: CGSize

    init(_ image: CGImage) throws {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        let width = Double(image.width), height = Double(image.height)
        let found = (request.results ?? []).compactMap { line in
            line.topCandidates(1).first.map { (text: $0.string, line: line) }
        }
        // Long lines show the tilt best.
        let slopes = found.map(\.line).filter { ($0.topRight.x - $0.topLeft.x) * width > 60 }.map {
            atan2(($0.topLeft.y - $0.topRight.y) * height, ($0.topRight.x - $0.topLeft.x) * width)
        }.sorted()
        let angle = slopes.isEmpty ? 0 : slopes[slopes.count / 2]
        let pieces = found.map { text, line -> Piece in
            let x = Double(line.boundingBox.midX) * width, y = (1 - Double(line.boundingBox.midY)) * height
            let length = hypot((line.topRight.x - line.topLeft.x) * width, (line.topRight.y - line.topLeft.y) * height)
            let tall = hypot((line.topLeft.x - line.bottomLeft.x) * width, (line.topLeft.y - line.bottomLeft.y) * height)
            let straightX = x * cos(angle) + y * sin(angle), straightY = y * cos(angle) - x * sin(angle)
            let place = CGRect(
                x: line.boundingBox.minX * width, y: (1 - line.boundingBox.maxY) * height,
                width: line.boundingBox.width * width, height: line.boundingBox.height * height
            )
            return Piece(
                text: text, box: CGRect(x: straightX - length / 2, y: straightY - tall / 2, width: length, height: tall), place: place
            )
        }
        self.init(pieces: pieces, size: CGSize(width: width, height: height))
    }

    init(pieces: [Piece], size: CGSize) {
        var grouped: [[Piece]] = []
        for piece in pieces.sorted(by: { $0.box.midY < $1.box.midY }) {
            if let near = grouped.last?.last,
               abs(near.box.midY - piece.box.midY) < min(near.box.height, piece.box.height) * 0.5 {
                grouped[grouped.count - 1].append(piece)
            } else {
                grouped.append([piece])
            }
        }
        pieceRows = grouped.map { $0.sorted { $0.box.minX < $1.box.minX } }
        names = pieceRows.map { $0.map(\.text).joined(separator: " ") }
        rows = names.map(Self.repaired)
        self.size = size
    }

    /// For tests: one piece per row.
    init(rows: [String]) {
        self.init(pieces: rows.enumerated().map {
            Piece(text: $1, box: CGRect(x: 0, y: Double($0) * 40, width: 400, height: 30))
        }, size: CGSize(width: 400, height: max(Double(rows.count) * 40, 1)))
    }

    static func repaired(_ text: String) -> String {
        text.lowercased()
            .replacing(#/(\d),(\d{3})(?!\d)/#) { "\($0.1)\($0.2)" }
            .replacing(#/(\d),(\d)/#) { "\($0.1).\($0.2)" }
            .replacing(#/(^|[\s(])o\s?(m?g)\b/#) { "\($0.1)0\($0.2)" }
            .replacing(#/\bcalories o\b/#, with: "calories 0")
            // Older labels print this on the calories row, where it reads like a second figure.
            .replacing(#/calories? from (?:sat\w* )?fat\s?\d*\s?g?\b/#, with: "")
    }

    var all: String { rows.joined(separator: "\n") }

    func contains(_ pattern: String) -> Bool { all.range(of: pattern, options: .regularExpression) != nil }

    /// Every number written, as text without trailing zeros.
    var numbers: Set<Double> {
        Set(all.matches(of: #/\d+(?:\.\d+)?/#).compactMap { Double($0.output) })
    }
}

nonisolated extension String {
    /// The first group of every match.
    func groups(_ pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else { return [] }
        return regex.matches(in: self, range: NSRange(startIndex..., in: self)).compactMap {
            $0.numberOfRanges > 1 ? Range($0.range(at: 1), in: self).map { String(self[$0]) } : nil
        }
    }

    func has(_ pattern: String) -> Bool { range(of: pattern, options: .regularExpression) != nil }
}

// MARK: - Sorting

nonisolated enum NutritionImageSorter {
    enum Kind: Equatable {
        case label
        /// A screenshot of an app, chat or page with one food's calories and macros written out.
        case statedNumbers
        /// Food, recipes and anything unclear, with the reason.
        case server(String)
    }

    static let smallLabel = Kind.server("small label")

    static func sort(_ text: RecognizedNutritionText, isScreenshot: Bool) -> Kind {
        guard text.rows.count >= 3 else { return .server("little text") }
        if looksLikeRecipe(text) { return .server("recipe") }

        let nutrientRows = text.pieceRows.indices.filter { LabelText.isNutrientRow(text.rows[$0]) }
        let headings = text.rows.filter { $0.has(#"(nutrition|supplement)(al)? (facts|information)|valeur nutritive"#) }.count
        let hasServing = text.contains(#"serving size|amount per serving|servings? per"#)
        if headings > 0 || hasServing, nutrientRows.count >= 3 {
            if headings > 1, text.rows.filter({ $0.has(#"serving size"#) }).count > 1 { return .server("several labels") }
            let boxes = nutrientRows.flatMap { text.pieceRows[$0].map(\.box) }
            let area = boxes.dropFirst().reduce(boxes[0]) { $0.union($1) }
            // A package standing behind a plate of food has a small label.
            let share = area.height * area.width / max(text.size.width * text.size.height, 1)
            guard isScreenshot || share >= 0.10 else { return smallLabel }
            return .label
        }

        guard isScreenshot else { return .server("no label") }
        guard text.contains(#"calorie|k?cals?\b"#), nutrientRows.count > 0 || StatedText.macroNames(in: text.all) >= 2 else {
            return .server("no numbers")
        }
        return .statedNumbers
    }

    static func looksLikeRecipe(_ text: RecognizedNutritionText) -> Bool {
        let amounts = text.all.matches(of: #/(?:[\d½¼¾⅓⅔⅛])\s?(?:cups?|tbsps?|tablespoons?|tsps?|teaspoons?|cloves?|lbs?|pounds?|cans?)\b/#).count
        if amounts >= 3 { return true }
        return amounts >= 1 && text.contains(#"(?m)^\W*(ingredients|instructions|directions|method)\s*(?:\(.*\))?\s*:?\s*$|prep time|cook time"#)
    }
}

// MARK: - Meals

/// Whether a picture shows a meal, so a package standing behind a plate isn't taken for the food.
nonisolated enum MealCheck {
    /// Measured on 306 scenes with a label beside a meal: 4 missed. Raising it misses more meals.
    /// Mistakes the other way only send the picture to the server.
    private static let limit: Float = 0.05

    static func showsMeal(_ image: CGImage) -> Bool {
        let request = VNClassifyImageRequest()
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil,
              let results = request.results, !results.isEmpty else { return true }
        return showsMeal(Dictionary(results.map { ($0.identifier, $0.confidence) }, uniquingKeysWith: max))
    }

    /// Plates and glasses are often recognized when the food on them isn't.
    static func showsMeal(_ confidences: [String: Float]) -> Bool {
        ["food", "tableware", "drink"].contains { confidences[$0, default: 0] >= limit }
    }
}

// MARK: - Label text

nonisolated enum LabelText {
    /// How each nutrient is printed. Units follow the key: `g_`, `mg_` or `mcg_`.
    static let names: [(key: String, pattern: String)] = [
        ("g_fat", #"(?:total fat|(?<!trans |saturated |sat |sat\. )\bfat)\b"#),
        ("g_saturated_fat", #"(?:saturated(?: fat)?|sat\.? fat)\b"#),
        ("g_trans_fat", #"\btrans(?: fat)?\b"#),
        ("mg_cholesterol", #"\bcholest(?:erol|\.)?"#),
        ("mg_sodium", #"\bsodium\b"#),
        ("g_carbs", #"(?:total carb(?:ohydrates?|s|\.)?|\bcarbohydrates?)"#),
        ("g_fiber", #"\bfib(?:er|re)\b"#),
        ("g_sugar", #"(?:total sugars?|(?<!added )\bsugars?)\b(?! alcohol)"#),
        ("g_protein", #"\bprotein\b"#),
        ("mcg_vitamin_d", #"\b(?:vitamin|vit\.?) d\b"#),
        ("mg_calcium", #"\bcalcium\b"#),
        ("mg_iron", #"\biron\b"#),
        ("mg_potassium", #"\bpotas(?:sium|\.)?"#),
        ("mg_vitamin_c", #"\b(?:vitamin|vit\.?) c\b"#),
        ("mcg_vitamin_a", #"\b(?:vitamin|vit\.?) a\b"#),
    ]

    static func isNutrientRow(_ row: String) -> Bool {
        row.has(#"\b(fat|sodium|cholesterol|carb\w*|fib(er|re)|sugars?|protein|calcium|iron|potassium)\b"#) && row.has(#"\d\s?m?c?g\b"#)
    }

    private static func unit(of key: String) -> String {
        key.hasPrefix("mcg") ? "(?:mcg|µg|ug)" : key.hasPrefix("mg") ? "mg" : "g"
    }

    /// The amounts printed after a nutrient's name on its own row. More than one means several columns.
    static func amounts(_ key: String, _ pattern: String, in rows: [String]) -> [Double] {
        for row in rows {
            let first = row.groups(pattern + #"[^\d%a-z]{0,8}(?:less than )?<?\s?(\d+(?:\.\d+)?)\s?"# + unit(of: key) + #"\b"#)
            guard let value = first.first.flatMap(Double.init) else { continue }
            return [value]
        }
        return []
    }

    /// The same, for labels printed as one paragraph, where a name and its amount can be on different rows.
    static func wrappedAmount(_ key: String, _ pattern: String, in rows: [String]) -> Double? {
        amounts(key, pattern, in: [rows.joined(separator: " ")]).first
    }

    static func addedSugar(in rows: [String]) -> Double? {
        rows.lazy.compactMap {
            ($0.groups(#"incl(?:udes|\.)?\s?(\d+(?:\.\d+)?)\s?g added"#) + $0.groups(#"added sugars?\s?(\d+(?:\.\d+)?)\s?g\b"#)).first
        }.first.flatMap(Double.init)
    }

    /// Labels print the calories bigger than everything else. On a curved package they can land on another row.
    static func biggestNumber(in text: RecognizedNutritionText) -> Double? {
        let pieces = text.pieceRows.flatMap { $0 }
        let heights = pieces.map(\.box.height).sorted()
        guard let biggest = pieces.filter({ $0.text.has(#"^\d{1,4}$"#) }).max(by: { $0.box.height < $1.box.height }),
              biggest.box.height > heights[heights.count / 2] * 1.5 else { return nil }
        return Double(biggest.text)
    }

    /// Numbers on the calories row, or beside it when a big figure sits a little higher or lower.
    static func calories(in text: RecognizedNutritionText) -> [Double] {
        guard let index = text.rows.firstIndex(where: { $0.has(#"\bcalories\b"#) && !$0.has(#"calories a day|calorie diet"#) }) else {
            return []
        }
        let same = text.rows[index].groups(#"\b(\d{1,4})\b(?!\s?(?:%|m?c?g\b))"#).compactMap(Double.init)
        if !same.isEmpty { return same }
        guard let word = text.pieceRows[index].first(where: { $0.text.lowercased().contains("calories") }) else { return [] }
        return text.pieceRows.flatMap { $0 }.filter { piece in
            let isBeside = abs(piece.box.midY - word.box.midY) < max(piece.box.height, word.box.height) * 0.9
            return isBeside && piece.box.minX > word.box.midX && piece.text.has(#"^\d{1,4}$"#)
        }.compactMap { Double($0.text) }
    }
}

// MARK: - Text that states numbers

nonisolated enum StatedText {
    static let macros: [(key: String, pattern: String)] = [
        ("g_protein", #"(?:protein|prot\b)"#),
        ("g_carbs", #"(?:net )?(?:total )?carb(?:ohydrate)?s?"#),
        ("g_fat", #"(?<!saturated )(?<!sat )(?<!trans )(?:total )?fats?(?![\s-]?free)"#),
    ]

    static func macroNames(in text: String) -> Int { macros.filter { text.has(#"\b"# + $0.pattern + #"\b"#) }.count }

    /// The rows with the total: those that say so, and everything under a "Total" heading.
    private static func totalRows(in text: RecognizedNutritionText) -> [Int] {
        let heading = text.rows.indices.last { index in
            let row = text.rows[index]
            if row.has(#"^\W*(?:(?:meal|grand|estimated|overall|updated|new) )?totals?(?: \(.*\)| estimate)?\W*$"#) { return true }
            // "Updated total - meatloaf, chicken and / dumplings only:" ends on its own row or the next.
            guard row.has(":\\s*$"), !row.has(#"\d"#) else { return false }
            return [row, index > 0 ? text.rows[index - 1] : ""].contains { $0.has(#"^\W*(?:(?:meal|grand|estimated|overall|updated|new) )?totals?\b"#) && !$0.has(#"\d"#) }
        }
        return text.rows.indices.filter { index in
            heading.map { index > $0 } ?? text.rows[index].has(#"\btotals?\b(?! fat| carb| protein)"#)
        }
    }

    /// Whether the screenshot is a table, or shows numbers above or below their names.
    static func isLaidOut(_ text: RecognizedNutritionText) -> Bool {
        text.rows.contains { macroNames(in: $0) >= 2 && !$0.has(#"\d"#) }
    }

    /// The rows with the total, and the next ones in case it wraps.
    static func totalPart(of text: RecognizedNutritionText) -> String? {
        guard let first = totalRows(in: text).first else { return nil }
        // A table's headings say which number is which.
        let headings = text.rows.indices.filter { $0 < first && macroNames(in: text.rows[$0]) >= 2 && !text.rows[$0].has(#"\d"#) }
        return (headings.map { text.names[$0] } + text.names[first..<min(first + 5, text.names.count)]).joined(separator: "\n")
    }

    /// In a table with a total row, the number under each heading.
    private static func tableTotal(_ name: String, in text: RecognizedNutritionText) -> Double? {
        let headings = text.pieceRows.indices.filter { macroNames(in: text.rows[$0]) == 3 && !text.rows[$0].has(#"\d"#) }
        guard headings.count == 1, let total = totalRows(in: text).filter({ $0 > headings[0] && text.rows[$0].has(#"\d"#) }).first,
              let heading = text.pieceRows[headings[0]].first(where: { $0.text.lowercased().has("^(?:" + name + ")\\b") }) else { return nil }
        let numbers = text.pieceRows[total].filter { $0.text.has(#"^[\d,.]+\s?(?:g|k?cal)?$"#) }
        // Numbers line up with the left, middle or right of their heading.
        func distance(_ piece: RecognizedNutritionText.Piece) -> Double {
            min(abs(piece.box.midX - heading.box.midX), abs(piece.box.minX - heading.box.minX), abs(piece.box.maxX - heading.box.maxX))
        }
        guard numbers.count == 4, let nearest = numbers.min(by: { distance($0) < distance($1) }) else { return nil }
        return RecognizedNutritionText.repaired(nearest.text).groups(#"^(\d+(?:\.\d+)?)"#).first.flatMap(Double.init)
    }

    /// Rows about something other than the food.
    private static let otherNumbers = #"a day|daily|per day|goal|target|budget"#

    private static let range = #"\d\s?(?:-|–|—|to)\s?\d+\s?(?:k?cal|calories|g\b)"#

    /// Under a heading such as "Macros per serving", what one serving of a recipe has.
    static func servingPart(of text: RecognizedNutritionText) -> RecognizedNutritionText? {
        guard let heading = text.rows.lastIndex(where: { $0.has(#"^\W*(?:macros|nutrition|calories|nutrition(?:al)? (?:facts|info(?:rmation)?))[^\d]{0,20}per serving\W*$"#) }) else { return nil }
        // What the serving is made of, in parentheses, isn't one of its numbers.
        let rows = text.pieceRows.indices.filter { $0 > heading && !text.rows[$0].has(#"^\(.*\)$"#) }
        return rows.isEmpty ? nil : RecognizedNutritionText(pieces: rows.flatMap { text.pieceRows[$0] }, size: text.size)
    }

    /// The calories stated for the food: the only figure written, or the only total.
    static func calories(in text: RecognizedNutritionText) -> Double? {
        if let total = tableTotal("cal(?:orie)?s?|kcal", in: text) { return total }
        let totalRows = Set(totalRows(in: text))
        var totals: Set<Double> = [], others: Set<Double> = []
        for (index, row) in text.rows.enumerated() where !row.has(otherNumbers) && !row.has(range) {
            let found = figures(in: row) + (hasOnlyTheWord(row, #"(?:total )?(?:calories|kcal|cals?)"#) ? neighbor(of: index, in: text) : [])
            if totalRows.contains(index) { totals.formUnion(found) } else { others.formUnion(found) }
        }
        if totals.count == 1 { return totals.first }
        return totals.isEmpty && others.count == 1 ? others.first : nil
    }

    private static func figures(in row: String) -> [Double] {
        let number = #"(\d{1,5}(?:\.\d+)?)"#
        return (row.groups(number + #"\s?\*{0,2}\s?(?:k?cals?\b|calories\b|kilocalories)"#)
            + row.groups(#"\b(?:calories|k?cals?)\b\s?(?:\(k?cal\))?\s?[:=\-–—~≈|]*\s?(?:about |around |approximately )?[~≈]?\s?"# + number + #"(?![\d.]|\s?m?g\b)"#))
            .compactMap(Double.init)
    }

    private static func hasOnlyTheWord(_ row: String, _ word: String) -> Bool { row.has("^\\s*" + word + "\\s*$") }

    /// A figure standing alone just above or below a word, as apps show them.
    private static func neighbor(of index: Int, in text: RecognizedNutritionText) -> [Double] {
        guard let word = text.pieceRows[index].first else { return [] }
        return value(beside: word, in: text, unit: #"(?:\s?k?cal)?"#).map { [$0] } ?? []
    }

    /// The nearest number lined up above or below a word. Both sides being equally likely gives nothing.
    private static func value(beside word: RecognizedNutritionText.Piece, in text: RecognizedNutritionText, unit: String) -> Double? {
        let candidates = text.pieceRows.flatMap { $0 }.compactMap { piece -> (Double, Double)? in
            guard let number = RecognizedNutritionText.repaired(piece.text).groups(#"^~?(\d+(?:\.\d+)?)"# + unit + #"$"#).first.flatMap(Double.init),
                  min(piece.box.maxX, word.box.maxX) > max(piece.box.minX, word.box.minX) else { return nil }
            let gap = piece.box.midY < word.box.midY ? word.box.minY - piece.box.maxY : piece.box.minY - word.box.maxY
            return gap < max(piece.box.height, word.box.height) * 1.6 ? (gap, number) : nil
        }.sorted { $0.0 < $1.0 }
        guard let nearest = candidates.first else { return nil }
        if candidates.count > 1, candidates[1].0 < max(nearest.0, 1) * 1.5, candidates[1].1 != nearest.1 { return nil }
        return nearest.1
    }

    /// Every amount written for a macro. Rows with a total win.
    static func amounts(_ macro: String, in text: RecognizedNutritionText) -> Set<Double> {
        let number = #"(\d+(?:\.\d+)?)"#
        func written(in row: String) -> [Double] {
            let after = row.groups(#"\b"# + macro + #"\b\s?(?:\(g\))?\s?[:=\-–—~≈|]*\s?[~≈]?\s?"# + number + #"\s?g\b"#)
            let before = row.groups(number + #"\s?g?(?:rams)?(?: of)?\s"# + macro + #"\b"#)
            // In "38g protein 52g carbs" the number after a name belongs to the next one, so the order decides.
            let name = row.range(of: #"\b(protein|carb|fat|total fat)"#, options: .regularExpression)?.lowerBound
            let amount = row.range(of: #"\d\s?g(rams)?\b"#, options: .regularExpression)?.lowerBound
            let numberFirst = amount.map { amount in name.map { amount < $0 } ?? false } ?? false
            return (numberFirst && !before.isEmpty || after.isEmpty ? before : after).compactMap(Double.init)
        }
        if let total = tableTotal(macro, in: text) { return [total] }
        func read(_ indices: [Int]) -> [Double] { indices.map { text.rows[$0] }.filter { !$0.has(otherNumbers) }.flatMap(written) }
        // A sentence can wrap between a number and its name.
        func readWrapped(_ indices: [Int]) -> [Double] {
            written(in: indices.map { text.rows[$0] }.filter { !$0.has(otherNumbers) }.joined(separator: " "))
        }
        let totalRows = totalRows(in: text)
        if let first = totalRows.first {
            let totals = read(totalRows)
            return Set(totals.isEmpty ? readWrapped(Array(first..<min(first + 3, text.rows.count))) : totals)
        }
        let found = read(Array(text.rows.indices))
        if !found.isEmpty { return Set(found) }
        // Apps put the figure above or below its name.
        let names = text.pieceRows.flatMap { $0 }.filter { $0.text.lowercased().has("^(?:" + macro + #")(?: \(g\))?$"#) }
        let beside = names.compactMap { value(beside: $0, in: text, unit: #"\s?g"#) }
        if !beside.isEmpty || isLaidOut(text) { return Set(beside) }
        return Set(readWrapped(Array(text.rows.indices)))
    }

    /// Numbers that may be for a different amount than was eaten.
    static func needsJudgment(_ text: RecognizedNutritionText) -> String? {
        if text.contains(#"\b(half|quarter|a third|each)\b|½|per (slice|piece|cookie|100|ounce|oz|cup|gram|bar)|/\s?100"#) { return "part of the food" }
        if text.contains(#"\b(remaining|left|burned|exercise|over budget|net calories)\b"#) { return "a day's numbers" }
        if text.contains(#"\b(had|ate|eat|eating|x)\s?(about )?(\d+(?!\d|\.|\s?(g|grams?|oz|ounces?|cal|calories|kcal)\b)|two|three|four|five|six|a couple|some|most)\b|\b\d\s?x\b"#) { return "how many" }
        if text.contains(#"\bone [a-z]+(?: [a-z]+)?(?: is| has|:)|\b(?:[2-9]|\d\d|\d\.\d) servings\b"#) { return "one of several" }
        // "680 calories" with "Range: 600-750 calories" under it still has one answer.
        let ranges = text.rows.filter { $0.has(range) }
        let isAnswered = ranges.allSatisfy { $0.has("cal") && !$0.has(#"\d\s?g\b"#) } && text.rows.contains { !$0.has(range) && !figures(in: $0).isEmpty }
        if !ranges.isEmpty, !isAnswered { return "a range" }
        return nil
    }

    /// The weight eaten, when exactly one is written with the food.
    static func weight(in text: RecognizedNutritionText) -> (amount: Double, unit: String)? {
        // Not the macros, which can stand in a row without their names or after them.
        let all = text.rows.filter { !$0.has(#"^[\d\s.,~g]+$"#) }.joined(separator: "\n")
            .replacingOccurrences(of: #"\b(?:protein|carb(?:ohydrate)?s?|fat|fiber|sugar)\b\s?[:=\-–—~≈|]*\s?[~≈]?\s?\d+(?:\.\d+)?\s?g\b"#, with: "", options: .regularExpression)
        let grams = Set(all.groups(#"\b(\d{2,4}(?:\.\d+)?)\s?(?:g|grams?)\b(?!\s?(?:of )?(?:net |total )?(?:protein|carb|fat|fiber|sugar|sat))"#))
        let ounces = Set(all.groups(#"\b(\d{1,2}(?:\.\d+)?)[\s-]?(?:oz|ounces?)\b"#))
        if ounces.count + grams.count != 1 { return nil }
        if let amount = grams.first.flatMap(Double.init) { return (amount, "g") }
        return ounces.first.flatMap(Double.init).map { ($0, "oz") }
    }
}

// MARK: - Checking the answer

/// Numbers both readings agree on.
nonisolated struct NutritionReading {
    struct Answer {
        var name: String
        var servingAmount: Double? = nil
        var servingUnit: String? = nil
        var servingWeight: Double? = nil
        var calories: Double?
        var protein: Double?
        var carbs: Double?
        var fat: Double?
    }

    var isLabel: Bool
    var name: String
    var amount: Double
    var unit: String
    var calories: Double
    var nutrients: [String: Double]

    private typealias Problem = OnDeviceNutritionReader.Disagreement

    init(label answer: Answer, text: RecognizedNutritionText, prefersWeight: Bool) throws {
        let columns = LabelText.calories(in: text)
        // One serving comes first when the whole package is listed beside it.
        let hasPackageColumn = text.contains(#"per serving\s+per (container|package)"#)
        let isServingFirst = columns.count == 2 && hasPackageColumn
        guard let calories = answer.calories,
              calories == columns.first && (columns.count == 1 || isServingFirst)
                || calories == LabelText.biggestNumber(in: text)
                // Text recognition often skips a lone 0. The macros confirm it below.
                || calories == 0 && columns.isEmpty && answer.protein == 0 && answer.carbs == 0 && answer.fat == 0 else {
            throw Problem(reason: "calories \(answer.calories ?? -1) but text has \(columns)")
        }
        var values: [String: Double] = [:]
        for (key, pattern) in LabelText.names {
            values[key] = LabelText.amounts(key, pattern, in: text.rows).first 
                // With a package column, an amount on another row could be the package's.
                ?? (hasPackageColumn ? nil : LabelText.wrappedAmount(key, pattern, in: text.rows))
        }
        for (key, value) in [("g_protein", answer.protein), ("g_carbs", answer.carbs), ("g_fat", answer.fat)] {
            switch (values[key], value) {
            case let (written?, value?):
                guard written == value else { throw Problem(reason: "\(key) \(value) but text has \(written)") }
            case let (nil, value?):
                // The name and the number were too far apart to pair up; the number must at least be there.
                guard text.numbers.contains(value) else { throw Problem(reason: "\(key) \(value) isn't in the text") }
                values[key] = value
            case (_, nil):
                throw Problem(reason: "no \(key)")
            }
        }
        if hasPackageColumn, text.rows.contains(where: { LabelText.isNutrientRow($0) && $0.groups(#"(\d+(?:\.\d+)?\s?m?c?g)\b"#).count == 1 }) {
            // The one amount left could be the whole package's.
            throw Problem(reason: "a column is partly unreadable")
        }
        // "Not a significant source of saturated fat" names nutrients without amounts, and often wraps.
        let leftOut = text.rows.firstIndex { $0.has("significant source") }
        let listed = text.rows.indices.filter { index in leftOut.map { !($0...$0 + 2).contains(index) } ?? true }
            .map { text.rows[$0] }.joined(separator: "\n")
        for (key, pattern) in LabelText.names.prefix(9) where values[key] == nil && listed.has(pattern) {
            throw Problem(reason: "\(key) is printed but unreadable")
        }
        // Labels must list these, or say which ones they leave out. One that is gone was hidden or misread.
        if leftOut == nil,
           let missing = ["g_saturated_fat", "mg_sodium", "g_fiber", "g_sugar"].first(where: { values[$0] == nil }) {
            throw Problem(reason: "\(missing) is missing")
        }
        if let added = LabelText.addedSugar(in: text.rows) { values["g_added_sugar"] = added }
        try Self.checkParts(values)
        try Self.checkEnergy(calories, values, sugarAlcohol: text.all.groups(#"(?:sugar alcohols?|erythritol|allulose)\s?(\d+)\s?g"#).compactMap(Double.init).reduce(0, +))

        let written = text.names.joined(separator: " ").lowercased()
        let name = answer.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = name.lowercased().split(separator: " ")
        let isWritten = !words.isEmpty && words.allSatisfy { written.contains($0) } && !name.lowercased().has("nutrition|supplement facts|serving")
        self.name = isWritten ? name : "Nutrition Facts Scan"

        // Paragraph-style labels run the serving size into the nutrients.
        let inParagraph = text.rows.joined(separator: " ")
            .groups(#"serv(?:ing|\.)? size[^()]{0,40}\((\d+(?:\.\d+)?)\s?(?:g|ml)\)"#).compactMap(Double.init)
        let weights = Set(!inParagraph.isEmpty ? inParagraph : text.rows.filter { $0.has(#"serv|\("#) && !LabelText.isNutrientRow($0) || $0.has("serving size") }
            .flatMap { $0.groups(#"(\d+(?:\.\d+)?)\s?(?:g|ml|grams?)\b"#) }.compactMap(Double.init))
        let unit = answer.servingUnit?.lowercased().trimmingCharacters(in: .whitespaces) ?? ""
        let hasHousehold = (answer.servingAmount ?? 0) > 0 && !unit.isEmpty && !["g", "gram", "grams", "ml"].contains(unit)
        // The serving size is small print, which text recognition reads better than the model does.
        // Restaurants often print only "Amount per cup".
        if prefersWeight && !(weights.isEmpty && hasHousehold) || !hasHousehold, let weight = weights.count == 1 ? weights.first : answer.servingWeight, weight > 0 {
            guard weights.contains(weight) else { throw Problem(reason: "serving \(weight) but text has \(weights)") }
            (amount, self.unit) = (weight, text.contains(#"\b\d+\s?ml\b"#) ? "ml" : "g")
            let macros = (values["g_protein"] ?? 0) + (values["g_carbs"] ?? 0) + (values["g_fat"] ?? 0)
            guard self.unit == "ml" || macros <= weight * 1.05 + 1 else { throw Problem(reason: "serving lighter than its macros") }
        } else if hasHousehold, let household = answer.servingAmount {
            guard weights.isEmpty || !prefersWeight else { throw Problem(reason: "serving weight missed") }
            guard Self.isWritten(household, unit: unit, in: text) else { throw Problem(reason: "serving \(household) \(unit) isn't in the text") }
            (amount, self.unit) = (household, unit)
        } else {
            throw Problem(reason: "no serving size")
        }
        isLabel = true
        self.calories = calories
        nutrients = values
    }

    init(stated answer: Answer, text: RecognizedNutritionText, prefersWeight: Bool) throws {
        if let reason = StatedText.needsJudgment(text) { throw Problem(reason: reason) }
        guard let written = StatedText.calories(in: text) else { throw Problem(reason: "no single calorie figure") }
        guard let calories = answer.calories, calories == written, calories > 0 else {
            throw Problem(reason: "calories \(answer.calories ?? -1) but text has \(written)")
        }
        var values: [String: Double] = [:]
        for ((key, pattern), value) in zip(StatedText.macros, [answer.protein, answer.carbs, answer.fat]) {
            let amounts = StatedText.amounts(pattern, in: text)
            guard amounts.count == 1, let value, amounts.contains(value) else {
                throw Problem(reason: "\(key) \(value ?? -1) but text has \(amounts)")
            }
            values[key] = value
        }
        try Self.checkEnergy(calories, values, sugarAlcohol: 0)
        let name = answer.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Problem(reason: "no name") }
        self.name = name
        if let weight = StatedText.weight(in: text), weight.amount * (weight.unit == "oz" ? 28.35 : 1) >= values.values.reduce(0, +) * 0.95 {
            (amount, unit) = weight
        } else {
            (amount, unit) = (1, "serving")
        }
        isLabel = false
        self.calories = calories
        nutrients = values
    }

    /// Whether "2/3 cup", "0.67 cup" or "⅔ cup" is printed.
    private static func isWritten(_ amount: Double, unit: String, in text: RecognizedNutritionText) -> Bool {
        let stem = unit.hasSuffix("s") ? String(unit.dropLast()) : unit
        guard text.all.contains(stem) else { return false }
        if amount == 1, text.contains("\\bper " + NSRegularExpression.escapedPattern(for: stem) + "\\b") { return true }
        let fractions = text.all.matches(of: #/(?:(\d+)\s)?(\d)\s?\/\s?(\d)/#).compactMap { match -> Double? in
            guard let top = Double(match.2), let bottom = Double(match.3), bottom > 0 else { return nil }
            return (match.1.flatMap { Double($0) } ?? 0) + top / bottom
        }
        let symbols: [(String, Double)] = [("½", 0.5), ("¼", 0.25), ("¾", 0.75), ("⅓", 1 / 3), ("⅔", 2 / 3), ("⅛", 0.125)]
        let written = Array(text.numbers) + fractions + symbols.filter { text.all.contains($0.0) }.map(\.1)
        return written.contains { abs($0 - amount) < 0.011 }
    }

    /// Parts can't be larger than what they are part of.
    private static func checkParts(_ values: [String: Double]) throws {
        for (part, whole) in [("g_saturated_fat", "g_fat"), ("g_trans_fat", "g_fat"), ("g_fiber", "g_carbs"), ("g_sugar", "g_carbs"), ("g_added_sugar", "g_sugar")] {
            if let part = values[part], let whole = values[whole], part > whole + 1 { throw Problem(reason: "\(part) of \(whole)") }
        }
    }

    /// Protein and carbs have about 4 calories a gram and fat 9. Fiber and sugar alcohols can count for less.
    private static func checkEnergy(_ calories: Double, _ values: [String: Double], sugarAlcohol: Double) throws {
        let most = 4 * (values["g_protein"] ?? 0) + 4 * (values["g_carbs"] ?? 0) + 9 * (values["g_fat"] ?? 0)
        let least = most - 4 * ((values["g_fiber"] ?? 0) + sugarAlcohol)
        guard calories >= least * 0.88 - 12, calories <= most * 1.12 + 12 else {
            throw Problem(reason: "\(calories) calories but the macros make \(least)-\(most)")
        }
    }

    /// The same shape the server sends.
    func json() throws -> Data {
        var rounded = nutrients.mapValues { Int($0.rounded()) }
        rounded["calories"] = Int(calories.rounded())
        return try JSONSerialization.data(withJSONObject: [
            "mode": isLabel ? "nutrition_label" : "food_photo",
            "macrosStated": !isLabel,
            "readHere": true,
            "items": [[
                "name": name,
                "servingAmount": amount,
                "servingUnit": unit,
                "estimatedServings": 1,
                "calories": Int(calories.rounded()),
                "protein": rounded["g_protein"] ?? 0,
                "sourceType": "real",
                "nutrients": rounded,
            ] as [String: Any]],
        ] as [String: Any])
    }
}
