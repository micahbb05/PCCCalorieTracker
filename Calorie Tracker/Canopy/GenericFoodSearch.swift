import Foundation

/// A few plain foods from the USDA database, with no brands and readable names.
struct GenericFoodSearch {
    struct Match: Equatable {
        let id: Int
        let name: String
        /// For 100 g.
        let calories: Int
        let nutrients: [String: Int]
    }

    static let limit = 2

    func search(_ text: String) async throws -> [Match] {
        let query = Query(text)
        guard !query.foods.isEmpty else { return [] }
        let service = USDAFoodService()
        // The server returns 15 at a time, so ask twice: as typed, and leaning toward the plainest entries.
        async let typed = Self.fetch(query.upstream(leaning: []), from: service)
        async let plain = Self.fetch(query.upstream(leaning: query.methods.isEmpty ? ["raw", "cooked", "NFS"] : ["roasted", "NS"]), from: service)
        return try await Self.best(typed + plain, for: query)
    }

    private static func fetch(_ query: String, from service: USDAFoodService) async throws -> [USDAFoodSearchResult] {
        do {
            return try await service.searchFoods(query: query)
        } catch USDAFoodError.noResults {
            return []
        }
    }

    // MARK: - Query

    struct Query {
        /// Words that must be in the name, like "chicken" and "thigh".
        var foods: [String] = []
        /// How it was cooked. These only affect the order, since the database words them differently.
        var methods: Set<String> = []
        /// Nil when skin wasn't mentioned.
        var withSkin: Bool?

        init(_ text: String) {
            var text = text.lowercased().replacingOccurrences(of: "-", with: " ")
            for (phrase, value) in [("skinless", false), ("without skin", false), ("no skin", false), ("with skin", true), ("skin on", true)] where text.contains(phrase) {
                withSkin = value
                text = text.replacingOccurrences(of: phrase, with: " ")
            }
            for word in GenericFoodSearch.words(text) where !GenericFoodSearch.filler.contains(word) {
                if GenericFoodSearch.methods.contains(word) { methods.insert(word) } else { foods.append(word) }
            }
        }

        func upstream(leaning extra: [String]) -> String {
            (foods.map { ["lowfat": "low fat lowfat", "nonfat": "nonfat fat free"][$0] ?? "+" + $0 } + methods.sorted() + extra + ["-brandOwner:*"]).joined(separator: " ")
        }
    }

    private static let filler: Set<String> = [
        "a", "an", "the", "of", "with", "and", "some", "my", "in", "on", "for", "or", "plain", "fresh", "oz", "ounce", "gram", "g", "cup", "homemade", "boneless",
    ]
    private static let methods: Set<String> = [
        "cooked", "raw", "uncooked", "roasted", "roast", "baked", "grilled", "broiled", "fried", "stewed", "braised", "steamed", "boiled",
        "poached", "scrambled", "sauteed", "smoked", "microwaved", "rotisserie",
    ]

    /// Lowercase words, without plural endings.
    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "low[ -]fat", with: "lowfat", options: .regularExpression)
            .replacingOccurrences(of: "non[ -]?fat|fat[ -]free", with: "nonfat", options: .regularExpression)
            .components(separatedBy: .alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .map { word in
                if word.count > 4, word.hasSuffix("ies") { return word.dropLast(3) + "y" }
                if word.count > 4, word.hasSuffix("oes") { return String(word.dropLast(2)) }
                if word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss"), !word.hasSuffix("us") { return String(word.dropLast()) }
                return word
            }
    }

    // MARK: - Ranking

    /// Only the closest entries: the ones with the fewest words that weren't typed.
    static func best(_ results: [USDAFoodSearchResult], for query: Query) -> [Match] {
        let ranked = results.enumerated().compactMap { offset, food -> (match: Match, fit: Fit, offset: Int)? in
            guard food.brand == nil, food.calories > 0, !isSpecial(food.name) else { return nil }
            let name = readable(food.name)
            guard let fit = fit(name: name, original: food.name, query: query) else { return nil }
            return (Match(id: food.fdcId, name: name, calories: food.calories, nutrients: food.nutrientValues), fit, offset)
        }
        .sorted { ($0.fit.extras.count, $0.fit.order, $0.offset) < ($1.fit.extras.count, $1.fit.order, $1.offset) }
        // Anything further off is a different food, which AI answers better. One word alone says too little to guess.
        guard let closest = ranked.first?.fit.extras.count, closest <= (query.foods.count > 1 ? 1 : 0) else { return [] }
        var seen: Set<String> = []
        var kept: [Match] = []
        for (match, fit, _) in ranked where fit.extras.count == closest && seen.insert(fit.kind).inserted {
            // Raw and cooked avocado are the same choice twice.
            if kept.contains(where: { abs($0.calories - match.calories) * 20 <= $0.calories }) { continue }
            kept.append(match)
            if kept.count == limit { break }
        }
        return kept
    }

    /// Brands written into the name, baby food, and entries that aren't a food people log.
    private static func isSpecial(_ name: String) -> Bool {
        let lower = name.lowercased()
        let skipped = ["babyfood", "baby food", "infant", "alaska native", "navajo", "as ingredient", "with added solution", "skin (", "meatless", "giblets"]
        if skipped.contains(where: lower.contains) { return true }
        return name.components(separatedBy: .letters.inverted)
            .contains { $0.count > 3 && $0 == $0.uppercased() && $0 != "USDA" }
    }

    private struct Fit {
        /// Words that weren't typed and make it a more particular food.
        let extras: Set<String>
        /// Breaks ties; lower first.
        let order: Int
        /// Entries of the same kind are the same food to someone logging it.
        let kind: String
    }

    /// Nil when it's another food, or cooked another way.
    private static func fit(name: String, original: String, query: Query) -> Fit? {
        let nameWords = words(name)
        let known = Set(nameWords + words(original))
        guard query.foods.allSatisfy(known.contains) else { return nil }

        let isRaw = nameWords.contains("raw") || nameWords.contains("uncooked")
        let wantsRaw = !query.methods.isDisjoint(with: ["raw", "uncooked"])
        if !query.methods.isEmpty, isRaw != wantsRaw { return nil }
        let withSkin: Bool? = nameWords.contains("skin") ? !nameWords.contains("without") : nil
        if let wanted = query.withSkin, let withSkin, wanted != withSkin { return nil }

        var expected = Set(query.foods).union(query.methods)
            .union(["cooked", "raw", "uncooked", "with", "without", "whole", "plain"])
        for food in query.foods { expected.formUnion(implied[food] ?? []) }
        if query.foods.contains(where: { Int($0) != nil }) { expected.formUnion(["lean", "meat", "fat"]) }
        var extras = Set(nameWords).subtracting(expected)
        // "With skin" is a choice, while "chicken skin" is another food.
        if nameWords.contains("with") || nameWords.contains("without") { extras.remove("skin") }
        let first = words(name.components(separatedBy: ",")[0])
        // "Tofu yogurt" is a yogurt.
        if let last = first.last, !expected.contains(last) { extras.insert("other") }
        // Asked for grilled, but the entry doesn't say.
        let specific = query.methods.subtracting(["cooked", "raw", "uncooked"])
        if !specific.isEmpty, specific.isDisjoint(with: nameWords) { extras.insert("method") }
        if nameWords.contains("with"), !nameWords.contains("skin") { extras.insert("with") }

        var order = query.foods.filter { !first.contains($0) }.count * 4 + (nameWords.count - Set(nameWords).count) * 3
        if isRaw { order += 2 }
        if withSkin == true { order += 2 }
        if original.contains("NFS") || original.contains("NS as to") { order -= 1 }
        let kind = extras.sorted() + [isRaw ? "raw" : "", withSkin.map { $0 ? "skin" : "skinless" } ?? ""]
        return Fit(extras: extras, order: order, kind: kind.joined(separator: " "))
    }

    /// Words the database adds to the ordinary version of a food.
    private static let implied: [String: Set<String>] = [
        "steak": ["beef"], "burger": ["beef"], "hamburger": ["beef"], "ribeye": ["beef", "steak"], "sirloin": ["beef", "steak"],
        "bacon": ["pork"], "ham": ["pork"], "potato": ["white"], "egg": ["chicken"], "fry": ["potato"], "ribs": ["pork", "beef"],
        "cheddar": ["cheese"], "mozzarella": ["cheese"], "parmesan": ["cheese"], "feta": ["cheese"], "swiss": ["cheese"],
    ]

    // MARK: - Names

    /// Turns "Chicken, broilers or fryers, thigh, meat only, cooked, roasted" into "Chicken thigh, without skin, roasted".
    static func readable(_ name: String) -> String {
        var text = name.replacingOccurrences(of: "\\s*\\([^)]*\\)", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: " without sauce", with: "")
        text = text.replacingOccurrences(of: "baked, broiled, or roasted", with: "roasted", options: .caseInsensitive)
        var parts = text.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let isPoultry = !Set(words(name)).isDisjoint(with: ["chicken", "turkey", "duck"])

        parts = parts.enumerated().compactMap { index, part in
            let lower = part.lowercased()
            if index > 0 {
                if part.hasPrefix("NS as to") || dropped.contains(lower) { return nil }
                if lower.hasPrefix("separable") || lower.hasPrefix("trimmed") { return nil }
            }
            switch lower {
            case "skin eaten", "meat and skin": return "with skin"
            case "skin not eaten", "skinless": return "without skin"
            case "meat only": return isPoultry ? "without skin" : nil
            default: return part
            }
        }
        // "Fish, salmon" is just salmon.
        if parts.count > 1, categories.contains(parts[0].lowercased()) { parts.removeFirst() }
        if parts.count > 1 {
            let second = parts[1].lowercased()
            if before.contains(second) {
                parts.replaceSubrange(0...1, with: ["\(second) \(parts[0].lowercased())"])
            } else if after.contains(second) {
                parts.replaceSubrange(0...1, with: ["\(parts[0]) \(second)"])
            }
        }
        // "Cooked" adds nothing once the method is named.
        if parts.dropFirst().contains(where: { part in words(part).contains { methods.contains($0) && $0 != "cooked" } }) {
            parts = [parts[0]] + parts.dropFirst().filter { $0.lowercased() != "cooked" }
        }
        var seen: Set<String> = []
        parts = parts.filter { seen.insert($0.lowercased()).inserted }
        let result = ([parts.first ?? name] + parts.dropFirst().map { $0.lowercased() }).joined(separator: ", ")
        return result.prefix(1).uppercased() + result.dropFirst()
    }

    private static let dropped: Set<String> = [
        "nfs", "no added fat", "for use on a sandwich", "broilers or fryers", "broiler or fryers", "all commercial varieties", "grade a", "large", "from raw", "retail parts", "all grades", "choice", "select",
        "unenriched", "enriched", "fresh", "dry heat", "commercial", "usda", "year round average", "regular", "prepared", "boneless", "all classes", "dark meat",
        "light meat",
    ]
    private static let categories: Set<String> = [
        "fish", "nuts", "seeds", "beverages", "crustaceans", "mollusks", "cereals", "snacks", "spices", "alcoholic beverage",
    ]
    private static let before: Set<String> = [
        "white", "brown", "wild", "greek", "black", "red", "green", "sweet", "ground", "whole wheat", "cheddar", "mozzarella", "feta", "parmesan", "swiss",
        "cottage", "cream", "goat", "peanut", "almond",
    ]
    private static let after: Set<String> = [
        "breast", "thigh", "wing", "leg", "drumstick", "steak", "chop", "loin", "tenderloin", "ribs", "patty", "butter",
    ]
}
