import Foundation

/// How much was typed along with a food: "chicken 200 g", "8 oz salmon", "3 eggs", "2 slices of bread".
struct CanopyTypedAmount: Equatable {
    let amount: Double
    /// "g", "slice" or "large", or nil for a plain number.
    let unit: String?
    /// The text without the amount.
    let food: String

    /// Nil when there is no amount, or nothing but one.
    init?(_ text: String) {
        let tokens = Self.tokens(of: text)
        guard let found = Self.measured(in: tokens) ?? Self.bare(in: tokens) else { return nil }
        var rest = tokens
        rest.removeSubrange(found.range)
        if found.range.lowerBound < rest.count, rest[found.range.lowerBound] == "of" { rest.remove(at: found.range.lowerBound) }
        guard rest.contains(where: { $0.contains(where: \.isLetter) }) else { return nil }
        amount = found.amount
        unit = found.unit
        food = rest.joined(separator: " ")
    }

    // MARK: Reading

    private typealias Found = (amount: Double, unit: String?, range: Range<Int>)

    private static let measures: [String: String] = {
        let spellings: [String: [String]] = [
            "g": ["g", "gr", "gram", "grams", "grms"], "kg": ["kg", "kgs", "kilogram", "kilograms"],
            "oz": ["oz", "ounce", "ounces"], "lb": ["lb", "lbs", "pound", "pounds"],
            "ml": ["ml", "milliliter", "milliliters", "millilitre", "millilitres"], "l": ["l", "liter", "liters", "litre", "litres"],
            "cup": ["cup", "cups"], "tbsp": ["tbsp", "tbsps", "tablespoon", "tablespoons"], "tsp": ["tsp", "tsps", "teaspoon", "teaspoons"],
        ]
        return Dictionary(uniqueKeysWithValues: spellings.flatMap { unit, words in words.map { ($0, unit) } })
    }()

    /// Words that count a food rather than name it.
    private static let counters: Set = [
        "slice", "piece", "serving", "scoop", "can", "bottle", "bowl", "plate", "handful", "stick", "packet", "pack",
        "bag", "container", "link", "strip", "patty", "wedge",
    ]
    private static let sizes: Set = ["small", "medium", "large", "whole"]

    private static func tokens(of text: String) -> [String] {
        var spaced = ""
        for character in text.lowercased() {
            if let fraction = fractions[character] {
                spaced += " " + fraction + " "
            } else {
                if character.isLetter, spaced.last?.isASCIIDigit == true { spaced += " " }
                spaced.append(character)
            }
        }
        return spaced.split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",.;:()")) }
            .filter { !$0.isEmpty }
    }

    private static let fractions: [Character: String] = ["½": "1/2", "¼": "1/4", "¾": "3/4", "⅓": "1/3", "⅔": "2/3"]

    /// The number at this place, and where it ends. "1 1/2" is one number.
    private static func number(at index: Int, in tokens: [String]) -> (value: Double, end: Int)? {
        guard index < tokens.count, let first = value(of: tokens[index]) else { return nil }
        var (total, end) = (first, index + 1)
        if !tokens[index].contains("/"), end < tokens.count, tokens[end].contains("/"), let part = value(of: tokens[end]), part < 1 {
            total += part
            end += 1
        }
        return total > 0 && total < 100_000 ? (total, end) : nil
    }

    private static func value(of token: String) -> Double? {
        guard token.first?.isASCIIDigit == true, token.allSatisfy({ $0.isASCIIDigit || ".,/".contains($0) }) else { return nil }
        let parts = token.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 2, let top = Double(parts[0]), let bottom = Double(parts[1]), bottom > 0 {
            // "80/20" is how lean ground beef is.
            return top + bottom == 100 ? nil : top / bottom
        }
        guard parts.count == 1 else { return nil }
        // "1,000" is a thousand and "1,5" is one and a half.
        let groups = token.split(separator: ",", omittingEmptySubsequences: false)
        let isThousands = groups.count > 1 && groups.dropFirst().allSatisfy { $0.prefix { $0 != "." }.count == 3 }
        return Double(token.replacingOccurrences(of: ",", with: isThousands ? "" : "."))
    }

    /// A number followed by what it counts, anywhere in the text.
    private static func measured(in tokens: [String]) -> Found? {
        for start in tokens.indices {
            guard let (amount, end) = number(at: start, in: tokens), end < tokens.count else { continue }
            let word = tokens[end].replacingOccurrences(of: ".", with: "")
            if word == "floz" { return (amount, "fl oz", start..<end + 1) }
            if word == "fl" || word == "fluid", end + 1 < tokens.count, measures[tokens[end + 1]] == "oz" {
                return (amount, "fl oz", start..<end + 2)
            }
            if let unit = measures[word] { return (amount, unit, start..<end + 1) }
            let single = singular(word)
            if counters.contains(single) || sizes.contains(single) { return (amount, single, start..<end + 1) }
        }
        return nil
    }

    /// A number on its own, first or last.
    private static func bare(in tokens: [String]) -> Found? {
        if let (amount, end) = number(at: 0, in: tokens) {
            // Catalog searches accept fat and lean percentages without a percent sign.
            let food = tokens[end...].joined(separator: " ")
            if end == 1, tokens[0].allSatisfy(\.isASCIIDigit) {
                if (amount == 1 || amount == 2), food == "milk" { return nil }
                if (70.0...99.0).contains(amount), food == "ground beef" || food == "lean ground beef" { return nil }
            }
            return (amount, nil, 0..<(end < tokens.count && tokens[end] == "x" ? end + 1 : end))
        }
        for start in tokens.indices.dropFirst() {
            guard let (amount, end) = number(at: start, in: tokens) else { continue }
            if end == tokens.count { return (amount, nil, (tokens[start - 1] == "x" && start > 1 ? start - 1 : start)..<end) }
            // The unit is still being typed.
            if end == tokens.count - 1, isStartOfUnit(tokens[end]) { return (amount, nil, start..<tokens.count) }
        }
        return nil
    }

    private static func isStartOfUnit(_ word: String) -> Bool {
        word == "fl" || measures.keys.contains { $0.hasPrefix(word) } || counters.contains { $0.hasPrefix(word) }
            || sizes.contains { $0.hasPrefix(word) }
    }

    nonisolated static func singular(_ word: String) -> String {
        if ["cookies", "brownies", "smoothies", "hoagies", "veggies", "pierogies", "calories"].contains(word) { return String(word.dropLast()) }
        if word.hasSuffix("ies"), word.count > 4 { return word.dropLast(3) + "y" }
        if word.hasSuffix("ss") || !word.hasSuffix("s") || word.count < 4 { return word }
        // "sandwiches", but "slices".
        if ["ches", "shes", "xes", "oes", "sses"].contains(where: word.hasSuffix) { return String(word.dropLast(2)) }
        return String(word.dropLast())
    }

    // MARK: Using it

    /// This food in the amount typed, or nil when its serving can't be measured that way.
    func applied(to food: CanopyFood) -> CanopyFood? {
        if let known = known(for: food) { return known }
        var food = food
        if let unit, Self.measures[unit] != nil || unit == "fl oz" {
            // A cup of rice or a medium banana, whose weight is known.
            if let metric = food.metricServing, let typed = normalizedRecipeMeasurement(amount: 1, unit: unit),
               normalizedRecipeMeasurement(amount: 1, unit: food.servingUnit)?.isWeight != typed.isWeight,
               normalizedRecipeMeasurement(amount: 1, unit: metric.unit)?.isWeight == typed.isWeight {
                food.servingAmount = metric.amount
                food.servingUnit = metric.unit
            }
            guard let own = normalizedRecipeMeasurement(amount: 1, unit: food.servingUnit) else { return nil }
            // "8 oz milk" means fluid ounces.
            let typedUnit = unit == "oz" && !own.isWeight ? "fl oz" : unit
            guard let typed = normalizedRecipeMeasurement(amount: 1, unit: typedUnit), typed.isWeight == own.isWeight else { return nil }
            let ratio = typed.value / own.value
            // A recipe keeps the unit its page is in. Everything else is shown the way it was typed.
            if abs(ratio - 1) < 0.0001 || food.recipe != nil {
                food.usualAmount = max(amount * ratio, 0.01)
            } else {
                food.servingAmount = max(food.servingAmount / ratio, 0.0001)
                food.servingUnit = typedUnit
                food.usualAmount = max(amount, 0.01)
            }
        } else {
            guard countsServings(of: food) else { return nil }
            food.usualAmount = max(amount, 0.01)
        }
        food.hasTypedAmount = true
        return food
    }

    /// In a unit the food list has for this food: 2 bananas, 1 cup of rice or 200 g of a sandwich.
    private func known(for food: CanopyFood) -> CanopyFood? {
        guard let units = food.units else { return nil }
        // "3 large eggs" when only one size is known.
        var name = unit.flatMap { Self.sizes.contains($0) && units.size(of: $0) == nil ? nil : $0 }
        if name == nil, let count = units.count {
            let typed = CanopyFoodLibrary.normalized(self.food).split(separator: " ").map { Self.singular(String($0)) }
            let words = count.split(separator: " ").map(String.init)
            // "3 eggs" of large eggs, but not of an egg sandwich.
            if words.allSatisfy(typed.contains) || CanopyFoodLibrary.normalized(food.menuName ?? food.name).split(separator: " ").map({ Self.singular(String($0)) }) == typed {
                name = count
            }
        }
        // "8 oz milk" means fluid ounces.
        if name == "oz", units.base == "ml" { name = "fl oz" }
        guard let name, var result = food.measured(in: name) else { return nil }
        result.usualAmount = max(amount, 0.01)
        result.hasTypedAmount = true
        return result
    }

    private func countsServings(of food: CanopyFood) -> Bool {
        guard normalizedRecipeMeasurement(amount: 1, unit: food.servingUnit) == nil else { return false }
        let own = CanopyFoodLibrary.normalized(food.servingUnit).split(separator: " ").map { Self.singular(String($0)) }
        if let unit, own.contains(unit) { return true }
        let isSize = unit.map(Self.sizes.contains) ?? true
        guard isSize else { return false }
        let typed = CanopyFoodLibrary.normalized(self.food).split(separator: " ").map { Self.singular(String($0)) }
        // "3 eggs" of a food counted in eggs.
        if own.contains(where: typed.contains) { return true }
        // "2 bananas" of "Banana", which only says one serving. "3 eggs" isn't three servings of an egg sandwich.
        let isPlain = own.allSatisfy { ["serving", "each", "ea", "item", "piece", "unit"].contains($0) || Self.sizes.contains($0) }
        // "2 big macs" are two burgers.
        return (isPlain || food.menuName != nil) && CanopyFoodLibrary.normalized(food.menuName ?? food.name).split(separator: " ").map { Self.singular(String($0)) } == typed
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}

extension CanopyFoodLibrary {
    /// Foods for the text typed so far, set to the amount typed with them.
    /// Names that contain the number, such as "7 Up", come first and stay as they are.
    static func matches(_ foods: [CanopyFood], query: String, typed: CanopyTypedAmount?) -> [CanopyFood] {
        let whole = matches(foods, query: query)
        guard let typed else { return whole }
        let known = Set(whole.map(\.id))
        return whole + setting(typed, on: matches(foods, query: typed.food).filter { !known.contains($0.id) })
    }

    /// The matches apart by whether they were saved, each with those that only match by allowing for a typo last.
    static func ownMatches(_ foods: [CanopyFood], query: String, typed: CanopyTypedAmount?) -> CanopyOwnMatches {
        let queries = [query, typed?.food].compactMap { $0 }.compactMap { CanopyFoodQuery($0) }
        var saved: (exact: [CanopyFood], typos: [CanopyFood]) = ([], [])
        var recent = saved
        for food in matches(foods, query: query, typed: typed) {
            let isExact = queries.contains { $0.matchesExactly(food) }
            if case .logged = food.origin {
                if isExact { recent.exact.append(food) } else { recent.typos.append(food) }
            } else {
                if isExact { saved.exact.append(food) } else { saved.typos.append(food) }
            }
        }
        return CanopyOwnMatches(
            saved: saved.exact + saved.typos,
            recent: recent.exact + recent.typos,
            exactSaved: saved.exact.count,
            hasExactRecent: !recent.exact.isEmpty
        )
    }

    /// Whether one of these foods is what was typed, by its whole name and in any amount. AI is then only asked by its button.
    static func hasFood(named text: String, in foods: [CanopyFood]) -> Bool {
        let words = CanopyTypedCalories.words(in: text)
        let queries = [words, CanopyTypedAmount(words)?.food].compactMap { $0 }.compactMap { CanopyFoodQuery($0) }
        return foods.contains { food in queries.contains { $0.isWholeName(of: food) } }
    }

    /// Foods that can't be measured the way it was typed keep their usual amount, and come last.
    static func setting(_ typed: CanopyTypedAmount?, on foods: [CanopyFood]) -> [CanopyFood] {
        guard let typed else { return foods }
        let set = foods.map { typed.applied(to: $0) ?? $0 }
        return set.filter(\.hasTypedAmount) + set.filter { !$0.hasTypedAmount }
    }
}

/// Your own foods found by search.
struct CanopyOwnMatches {
    /// Saved foods and recipes.
    let saved: [CanopyFood]
    /// Foods that were logged but never saved.
    let recent: [CanopyFood]
    let exactSaved: Int
    let hasExactRecent: Bool

    /// How many to show before "Show more". Guesses at a typo wait there when a recent food is spelled as typed.
    var savedLimit: Int { hasExactRecent && exactSaved > 0 ? min(5, exactSaved) : 5 }

    var recentLimit: Int { 3 }
}
