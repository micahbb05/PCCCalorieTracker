import Foundation
import Synchronization

/// Everyday, prepared and restaurant foods that come with the app, so search needs no connection.
/// The file is made by `scripts/common_foods/publish.sh`, which also puts it on the server for `CommonFoodsUpdate`.
nonisolated final class CommonFoods: Sendable {
    /// Read once, away from the main thread.
    static var shared: Task<CommonFoods?, Never> { current.withLock { $0 } }

    private static let current = Mutex(Task.detached(priority: .userInitiated) { newest() })

    /// The list that came with the app, or a newer one from the server.
    private static func newest() -> CommonFoods? {
        let builtIn = Bundle.main.url(forResource: "CommonFoods", withExtension: "tsv")
        let saved = CommonFoodsUpdate.savedFile
        if version(of: saved) > (builtIn.map(version) ?? 0) {
            if let foods = (try? Data(contentsOf: saved)).flatMap(checked) { return foods }
            // Damaged, so it's downloaded again.
            try? FileManager.default.removeItem(at: saved)
        }
        return builtIn.flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map(CommonFoods.init)
    }

    /// Searches from now on use this list.
    static func use(_ foods: CommonFoods) {
        current.withLock { $0 = Task { foods } }
    }

    /// The file behind this version, which the server's changes are applied to. Nil when neither file is that version.
    static func file(version wanted: Int) -> Data? {
        let files = [CommonFoodsUpdate.savedFile, Bundle.main.url(forResource: "CommonFoods", withExtension: "tsv")].compactMap(\.self)
        return files.first { version(of: $0) == wanted }.flatMap { try? Data(contentsOf: $0) }
    }

    /// Without reading the whole file.
    private static func version(of file: URL) -> Int {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return 0 }
        defer { try? handle.close() }
        let start = (try? handle.read(upToCount: 40)).flatMap { $0 } ?? Data()
        return version(in: String(decoding: start, as: UTF8.self))
    }

    /// The first line is "#v 2026122601".
    private static func version(in text: String) -> Int {
        guard text.hasPrefix("#v "), let line = text.split(separator: "\n", maxSplits: 1).first else { return 0 }
        return Int(line.dropFirst(3)) ?? 0
    }

    /// Nil unless every line can be read and nothing seems to be missing.
    static func checked(_ data: Data) -> CommonFoods? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let foods = CommonFoods(text)
        let lines = text.split(separator: "\n").count { !"#!@".contains($0.first!) }
        guard foods.version > 0, foods.entries.count == lines, lines >= 10_000, !foods.restaurants.isEmpty, !foods.picks.isEmpty else { return nil }
        return foods
    }

    static let website = URL(string: "https://www.opennutrition.app")!

    /// Searches away from the main thread, so typing stays smooth.
    static func results(for text: String) async -> Results {
        let foods = await shared.value
        return await Task.detached(priority: .userInitiated) { foods?.search(text) ?? Results() }.value
    }

    /// A scoped search never falls back to another restaurant or the full menu on a miss.
    static func menu(_ brand: String, matching text: String) async -> [Sizes] {
        guard let foods = await shared.value else { return [] }
        return await Task.detached(priority: .userInitiated) {
            let own = { (i: Int) in foods.entries[i].brand == brand }
            // A pasted full query may still include the selected restaurant.
            let prefix = foods.restaurantNames.filter(in: text, submitted: true)
            let terms = words(prefix.flatMap { $0.brand == brand ? $0.rest : nil } ?? text)
            if terms.isEmpty { return foods.sizes(foods.entries.indices.filter(own), for: []) }
            let found = foods.restaurantFoods(terms, where: own)
            if !found.isEmpty { return found }
            // During typing even a single letter can narrow the small, selected menu.
            let matches = foods.entries.indices.filter { i in
                own(i) && terms.allSatisfy { term in foods.entries[i].words.contains { $0.hasPrefix(term) } }
            }
            return foods.sizes(matches, for: Set(terms))
        }.value
    }

    struct Entry: Sendable {
        enum Kind: Substring, Sendable { case everyday = "e", prepared = "p", restaurant = "r", usda = "u" }

        let id: String
        let name: String
        /// The restaurant.
        let brand: String
        /// "Medium", when the food comes in several.
        let size: String
        let kind: Kind
        /// How many public databases it was checked against.
        let sources: Int
        let amount: Double
        let unit: String
        /// What `amount` weighs, or its volume.
        let metricAmount: Double
        let metricUnit: String
        let calories: Double
        fileprivate let nutrientText: Substring
        let words: [String]
        let aliases: [Substring]
        /// Other ways to measure it. Nil when what it weighs is known to be wrong.
        let units: FoodUnits?

        /// For `amount`. Those the source doesn't list are left out.
        var nutrients: [String: Double] {
            var found: [String: Double] = [:]
            for (key, value) in zip(CommonFoods.nutrientKeys, nutrientText.split(separator: " ")) {
                if let number = Double(value) { found[key] = number }
            }
            return found
        }
    }

    /// A restaurant food in every size it comes in, smallest first.
    struct Sizes: Sendable {
        let entries: [Entry]
        /// The one offered first.
        let usual: Int
    }

    struct Results: Sendable {
        /// Best first. Only a few are meant to be shown at once.
        var foods: [Entry] = []
        var restaurantFoods: [Sizes] = []
        /// The restaurant that was typed.
        var restaurant: String?
        /// `restaurantFoods` is the restaurant's whole menu.
        var isMenu = false
        var browsingRestaurant = false
        var restaurantNames = RestaurantNames()
        /// Only complete matches can answer a submitted query. Prefixes are suggestions.
        var confidence: [String: Int] = [:]

        var isEmpty: Bool { foods.isEmpty && restaurantFoods.isEmpty }
    }

    private static let nutrientKeys = [
        "g_protein", "g_carbs", "g_fat", "g_saturated_fat", "g_trans_fat", "g_fiber", "g_sugar", "g_added_sugar", "mg_sodium", "mg_cholesterol",
        "mg_potassium", "mg_calcium", "mg_iron", "mg_vitamin_c", "mcg_vitamin_a", "mcg_vitamin_d",
    ]

    private struct Restaurant {
        let name: String
        let aliases: [[String]]
    }

    private struct Pick {
        let key: String
        let foods: [Int]
    }

    /// Higher is newer.
    let version: Int
    private let entries: [Entry]
    private let restaurants: [Restaurant]
    let restaurantNames: RestaurantNames
    /// The foods chosen by hand for common words.
    private let picks: [Pick]
    private let pickIndex: [String: Int]
    private let picked: Set<Int>
    /// Which foods have each word in their name.
    private let index: [String: [Int]]
    private let vocabulary: [(word: String, letters: CanopySearchWord)]
    private let aliasIndex: [String: [Int]]
    /// Words that only restaurants use, such as "frappuccino".
    private let restaurantWords: Set<String>

    init(_ text: String) {
        version = Self.version(in: String(text.prefix(40)))
        var entries: [Entry] = [], restaurants: [Restaurant] = [], lines: [(key: String, ids: [Substring])] = []
        for line in text.split(separator: "\n") {
            switch line.first {
            case "#": continue
            case "!":
                let parts = line.dropFirst().split(separator: "\t")
                restaurants.append(Restaurant(name: String(parts[0]), aliases: parts[1].split(separator: "|").map { $0.split(separator: " ").map(String.init) }))
            case "@":
                let parts = line.dropFirst().split(separator: "\t")
                lines.append((String(parts[0]), parts[1].split(separator: " ")))
            default:
                let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
                // Later lists may add columns.
                guard parts.count >= 17, let kind = Entry.Kind(rawValue: parts[4]), let amount = Double(parts[6]), let metric = Double(parts[8]),
                      let calories = Double(parts[10]) else { continue }
                entries.append(Entry(
                    id: String(parts[0]), name: String(parts[1]), brand: String(parts[2]), size: String(parts[3]), kind: kind, sources: Int(parts[5]) ?? 0,
                    amount: amount, unit: String(parts[7]), metricAmount: metric, metricUnit: String(parts[9]), calories: calories,
                    nutrientText: parts[11], words: parts[12].split(separator: " ").map(String.init), aliases: parts[13].split(separator: "|"),
                    units: parts[16] == "bad weight" ? nil : FoodUnits(base: String(parts[9]), count: parts[14], text: parts[15])
                ))
            }
        }
        var index: [String: [Int]] = [:], aliasIndex: [String: [Int]] = [:], generic: Set<String> = [], brands: [String: Set<String>] = [:]
        for (offset, entry) in entries.enumerated() {
            for word in Set(entry.words) {
                index[word, default: []].append(offset)
                if entry.kind == .restaurant { brands[word, default: []].insert(entry.brand) } else { generic.insert(word) }
            }
            for alias in entry.aliases {
                aliasIndex[String(alias), default: []].append(offset)
                generic.formUnion(alias.split(separator: " ").map(String.init))
            }
        }
        let byID = Dictionary(entries.enumerated().map { ($1.id[...], $0) }, uniquingKeysWith: { first, _ in first })
        self.entries = entries
        self.restaurants = restaurants
        var names = RestaurantNames()
        for restaurant in restaurants {
            names.add(restaurant.name, aliases: restaurant.aliases)
        }
        for entry in entries where entry.kind == .restaurant {
            names.record(entry.name, at: entry.brand)
        }
        restaurantNames = names
        picks = lines.map { Pick(key: $0.key, foods: $0.ids.compactMap { byID[$0] }) }
        pickIndex = Dictionary(lines.enumerated().map { (Self.key($1.key.split(separator: " ").map(String.init)), $0) }, uniquingKeysWith: { first, _ in first })
        picked = Set(picks.flatMap(\.foods))
        self.index = index
        self.aliasIndex = aliasIndex
        vocabulary = index.keys.sorted().map { ($0, CanopySearchWord($0)) }
        restaurantWords = Set(brands.filter { $1.count <= 2 && $0.count > 3 && !generic.contains($0) }.keys)
    }

    // MARK: - Searching

    func search(_ text: String) -> Results {
        let typed = Self.words(text)
        guard !typed.isEmpty else { return Results() }
        var results = Results()
        results.restaurantNames = restaurantNames
        var rest = typed
        if let (restaurant, left) = restaurant(in: typed) {
            results.restaurant = restaurant.name
            results.browsingRestaurant = left.isEmpty
            let isOwn = { (offset: Int) in self.entries[offset].brand == restaurant.name }
            if !left.isEmpty { results.restaurantFoods = restaurantFoods(left, where: isOwn) }
            if results.restaurantFoods.isEmpty {
                // Its menu is there to look through when what was typed isn't on it.
                results.isMenu = true
                results.restaurantFoods = sizes(entries.indices.filter(isOwn), for: [])
            } else {
                results.rateMenu(left)
                rest = []
            }
        }
        if !rest.isEmpty {
            let original = rest
            // Typos are fixed first, so "bananna" gets the foods chosen for "banana".
            rest = rest.enumerated().map { position, word in
                index[word] != nil || (position == rest.count - 1 && !known(startingWith: word).isEmpty) ? word : corrected(word) ?? word
            }
            results.foods = foods(rest).map { entries[$0] }
            if results.restaurant == nil {
                results.restaurantFoods = unnamedRestaurantFoods(rest, hasOthers: !results.foods.isEmpty)
                let preferred = pickIndex[Self.key(rest)].flatMap { picks[$0].foods.first }.map { entries[$0].id }
                let words = Set(rest)
                for food in results.foods {
                    let exact = Set(food.words) == words
                    let alias = food.aliases.contains { $0 == rest.joined(separator: " ") }
                    let variant = Self.isVariation(Set(food.words), of: words)
                    if exact || alias || variant || preferred == food.id {
                        results.confidence[food.id] = original != rest ? 1 : (exact || preferred == food.id) ? 4 : alias ? 3 : 2
                    }
                }
                results.rateMenu(rest)
            }
        }
        return results
    }

    /// The restaurant typed, and the words besides it. "chipo" is already Chipotle.
    private func restaurant(in typed: [String]) -> (Restaurant, rest: [String])? {
        var best: (restaurant: Restaurant, range: Range<Int>)?
        for restaurant in restaurants {
            for alias in restaurant.aliases where alias.count <= typed.count && alias.count > best?.range.count ?? 0 {
                for start in 0...(typed.count - alias.count) where Array(typed[start..<start + alias.count]) == alias {
                    best = (restaurant, start..<start + alias.count)
                }
            }
        }
        if best == nil, typed.joined(separator: " ").count >= 5, index[typed.last!] == nil {
            let text = typed.joined(separator: " ")
            best = restaurants.first { $0.aliases.contains { $0.joined(separator: " ").hasPrefix(text) } }.map { ($0, typed.indices) }
        }
        guard let best else { return nil }
        var rest = typed
        rest.removeSubrange(best.range)
        return (best.restaurant, rest)
    }

    /// Every food whose name has all of the words, where the last may be unfinished and others misspelled. Nil when a word is unknown.
    private func matches(_ typed: [String], where isAllowed: (Int) -> Bool) -> [Int]? {
        var found: Set<Int>?
        for (position, word) in typed.enumerated() {
            var foods = (index[word] ?? []).filter(isAllowed)
            if foods.isEmpty, position == typed.count - 1, word.count >= 2 {
                foods = known(startingWith: word).flatMap { index[$0] ?? [] }.filter(isAllowed)
            }
            if foods.isEmpty { foods = (corrected(word).flatMap { index[$0] } ?? []).filter(isAllowed) }
            guard !foods.isEmpty else { return nil }
            found = found?.intersection(foods) ?? Set(foods)
        }
        return found.map(Array.init)
    }

    private func known(startingWith start: String) -> [String] {
        var low = 0, high = vocabulary.count
        while low < high {
            let middle = (low + high) / 2
            if vocabulary[middle].word < start { low = middle + 1 } else { high = middle }
        }
        return vocabulary[low...].prefix { $0.word.hasPrefix(start) }.map(\.word)
    }

    /// The likeliest word for a misspelled one.
    private func corrected(_ word: String) -> String? {
        guard word.count >= 5, index[word] == nil, !word.contains(where: \.isNumber) else { return nil }
        let letters = CanopySearchWord(word)
        var best: (word: String, typos: Int, foods: Int)?
        for known in vocabulary {
            guard let typos = CanopyFoodQuery.typos(letters, in: known.letters, atMost: min(word.count < 7 ? 1 : 2, best?.typos ?? .max)) else { continue }
            let foods = index[known.word]?.count ?? 0
            if let best, (best.typos, -best.foods) <= (typos, -foods) { continue }
            best = (known.word, typos, foods)
        }
        return best?.word
    }

    private static let longest = 20

    private func foods(_ typed: [String]) -> [Int] {
        var found = chosen(for: typed)
        let query = Set(typed)
        let isFood = { (offset: Int) in self.entries[offset].kind != .restaurant }
        // An unfinished word counts as typed, whatever it turns out to be.
        let last = typed.last!
        func extras(_ entry: Entry) -> [String] {
            entry.words.filter { word in !query.contains(word) && !Self.expected.contains(word) && !(index[last] == nil && word.hasPrefix(last)) }
        }
        var ranked = (matches(typed, where: isFood) ?? []).map { (offset: $0, extras: Set(extras(entries[$0])).count) }
        // Close ones are enough. Further off is a different food, worth showing only when it's all there is.
        let closest = ranked.map(\.extras).min() ?? 0
        let limit = found.isEmpty ? max(closest, 1) : 1
        ranked.removeAll { $0.extras > limit }
        if found.isEmpty, ranked.isEmpty || closest > 0 {
            // "frijoles negros" is another name for black beans.
            let known = Set(ranked.map(\.offset))
            ranked += (aliasIndex[typed.joined(separator: " ")] ?? []).filter { !known.contains($0) }.map { ($0, 0) }
        }
        ranked.sort { a, b in
            let (x, y) = (entries[a.offset], entries[b.offset])
            func order(_ entry: Entry, _ offset: Int, _ extras: Int) -> (Int, Int, Int, Int, Int, Int) {
                (extras, picked.contains(offset) ? 0 : 1, entry.kind == .prepared ? 1 : 0, -entry.sources, entry.words.count, offset)
            }
            return order(x, a.offset, a.extras) < order(y, b.offset, b.extras)
        }
        var shown = Set(found)
        for (offset, _) in ranked where found.count < Self.longest && shown.insert(offset).inserted {
            if !found.contains(where: { isSame(offset, as: $0) }) { found.append(offset) }
        }
        return found
    }

    private func chosen(for typed: [String]) -> [Int] {
        if let pick = pickIndex[Self.key(typed)] { return picks[pick].foods }
        let text = typed.joined(separator: " ")
        guard text.count >= 3, index[typed.last!] == nil || typed.count == 1 && index[text]!.count < 3 else { return [] }
        return picks.first { $0.key.hasPrefix(text) }?.foods ?? []
    }

    /// A more particular name for what is already listed, with the same calories: Fuji apples after apples.
    private func isSame(_ offset: Int, as other: Int) -> Bool {
        let (a, b) = (entries[offset], entries[other])
        let (mine, theirs) = (a.calories / max(a.metricAmount, 1), b.calories / max(b.metricAmount, 1))
        return Self.state(a) == Self.state(b) && abs(mine - theirs) <= theirs * 0.08 && Set(b.words).subtracting(Self.expected).isSubset(of: a.words)
    }

    private static func state(_ entry: Entry) -> Int {
        let words = Set(entry.words)
        if words.contains("raw") { return 1 }
        if words.contains("dry") { return 2 }
        return words.isDisjoint(with: ["cooked", "baked", "grilled", "roasted", "fried"]) ? 0 : 3
    }

    /// Without a restaurant's name, only foods that belong to one: "big mac" or "frappuccino", not "black beans".
    private func unnamedRestaurantFoods(_ typed: [String], hasOthers: Bool) -> [Sizes] {
        let last = typed.last!
        let isNamed = typed.contains(where: restaurantWords.contains)
            || (last.count >= 4 && index[last] == nil && known(startingWith: last).allSatisfy(restaurantWords.contains))
        guard isNamed || !hasOthers else { return [] }
        return Array(restaurantFoods(typed) { self.entries[$0].kind == .restaurant }.prefix(Self.longest))
    }

    /// "large" in "large fries" is the size to offer first.
    private func restaurantFoods(_ typed: [String], where isAllowed: (Int) -> Bool) -> [Sizes] {
        if let found = matches(typed, where: isAllowed), !found.isEmpty { return sizes(found, for: Set(typed)) }
        let names = typed.filter { !Self.sizeWords.contains($0) }
        guard !names.isEmpty, names.count < typed.count, let found = matches(names, where: isAllowed) else { return [] }
        return sizes(found, for: Set(names), preferring: typed.first(where: Self.sizeWords.contains))
    }

    private static let sizeWords: Set<String> = ["small", "medium", "large", "tall", "grande", "venti", "trenta", "short", "mini", "footlong", "regular", "kid"]

    /// Puts the sizes of one food together, closest names first.
    private func sizes(_ found: [Int], for typed: Set<String>, preferring preferred: String? = nil) -> [Sizes] {
        Dictionary(grouping: found) { entries[$0].brand + "\t" + entries[$0].name }.values
            .map { offsets -> (sizes: Sizes, extras: Int, name: String) in
                let foods = offsets.map { entries[$0] }.sorted { ($0.calories, $0.metricAmount, $0.size) < ($1.calories, $1.metricAmount, $1.size) }
                let usual = ((preferred.map { [$0] } ?? []) + Self.usualSizes).lazy.compactMap { size in foods.firstIndex { $0.size.lowercased().hasPrefix(size) } }.first
                return (Sizes(entries: foods, usual: usual ?? (foods.count - 1) / 2), Set(foods[0].words).subtracting(typed).count, foods[0].name)
            }
            .sorted { typed.isEmpty ? $0.name < $1.name : ($0.extras, $0.name) < ($1.extras, $1.name) }
            .map(\.sizes)
    }

    private static let usualSizes = ["medium", "grande", "regular", "6 inch", "full", "whole"]

    // MARK: - Words

    /// Words that don't make it another food.
    private static let expected: Set<String> = ["raw", "cooked", "whole", "boneless", "skinless", "lean", "extra", "reduced", "fat", "large", "without", "skin"]
    // Keep prepared fruit behind Show more unless the preparation was requested.
    private static let fruits: Set<String> = [
        "banana", "apple", "pear", "peach", "pineapple", "mango", "orange", "grape",
        "strawberry", "blueberry", "raspberry", "berry", "cherry", "plum", "apricot"
    ]
    static func isVariation(_ food: Set<String>, of query: Set<String>) -> Bool {
        guard !query.isEmpty, query.isSubset(of: food) else { return false }
        let extra = food.subtracting(query)
        if !query.isDisjoint(with: fruits) {
            return extra.isSubset(of: ["raw", "whole", "small", "medium", "large"])
        }
        return extra.isSubset(of: variations)
    }

    private static let variations = expected.union([
        "white", "brown", "dry", "steamed", "baked", "grilled", "roasted", "boiled",
        "fried", "scrambled", "hard", "medium", "small", "nonfat", "lowfat", "unsweetened"
    ])
    private static let skipped: Set<String> = ["a", "an", "the", "of", "with", "and", "some", "my", "in", "on", "for", "or", "plain", "fresh", "n"]

    private static func key(_ words: [String]) -> String { words.sorted().joined(separator: " ") }

    /// Lowercase words without plural endings, the same as `words` in the script that makes the file.
    static func words(_ text: String) -> [String] {
        let plain = text.filter { !"'\u{2019}\u{2018}`®™".contains($0) }
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
            .lowercased()
            .replacingOccurrences(of: "\\bin[ -]n[ -]out\\b", with: "innout", options: .regularExpression)
            .replacingOccurrences(of: "low[ -]fat", with: "lowfat", options: .regularExpression)
            .replacingOccurrences(of: "non[ -]?fat|fat[ -]free", with: "nonfat", options: .regularExpression)
        var found: [String] = []
        for part in plain.split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }) {
            var word = String(part)
            if skipped.contains(word) { continue }
            // "80/20" is 80% lean.
            if let number = Int(word), let before = found.last.flatMap({ Int($0) }), number < 100, before < 100, number + before == 100 { continue }
            if word == "chilis" {
                // The restaurant. Chili is a food.
            } else if word.count > 4, word.hasSuffix("ies") {
                word = word.dropLast(3) + "y"
            } else if word.count > 4, word.hasSuffix("oes") {
                word.removeLast(2)
            } else if word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss"), !word.hasSuffix("us") {
                word.removeLast()
            }
            found.append(word)
        }
        return found
    }
}

private extension CommonFoods.Results {
    nonisolated mutating func rateMenu(_ words: [String]) {
        guard !isMenu else { return }
        for item in restaurantFoods {
            let entry = item.entries[item.usual]
            let name = Set(entry.words)
            let requested = Set(words)
            let extra = name.subtracting(requested)
            let size = requested.subtracting(name)
            guard size.isEmpty || (size.count == 1 && size.first == entry.size.lowercased().split(separator: " ").first.map(String.init)),
                  extra.isEmpty || extra == ["world", "famous"] || extra == ["french"] else { continue }
            confidence[entry.id] = extra.isEmpty ? 4 : 3
        }
    }
}


extension CommonFoods {
    /// A presentation-only index. Never rewrite a saved name or a historical log.
    nonisolated struct RestaurantNames: Sendable {
        private var brands: [String: String] = [:]
        private var dishes: [String: Set<String>] = [:]
        private var longest = 0

        private static func key(_ text: String) -> String {
            text.lowercased().filter { $0.isLetter || $0.isNumber }
        }

        fileprivate mutating func add(_ name: String, aliases: [[String]]) {
            for spelling in [name] + aliases.map({ $0.joined(separator: " ") }) {
                let key = Self.key(spelling)
                guard !key.isEmpty else { continue }
                brands[key] = name
                longest = max(longest, key.count)
                // Aliases are listed without plural endings, but "Dunkin Donuts" is typed with one.
                if spelling.contains(" "), !key.hasSuffix("s"), brands[key + "s"] == nil {
                    brands[key + "s"] = name
                    longest = max(longest, key.count + 1)
                }
            }
        }

        /// What is left after a word that completes a longer name: "donuts" once "dunkin" is already the filter.
        func rest(of text: String, completing typed: String, submitted: Bool) -> String? {
            guard let word = text.split(whereSeparator: \.isWhitespace).first, word.endIndex != text.endIndex || submitted,
                  let brand = brands[Self.key(typed)], brands[Self.key(typed + word)] == brand else { return nil }
            return String(text[word.endIndex...].drop(while: \.isWhitespace))
        }

        fileprivate mutating func record(_ name: String, at brand: String) {
            dishes[brand, default: []].insert(Self.key(name))
        }

        /// Only complete names at word boundaries can turn into a filter.
        func filter(in text: String, submitted: Bool) -> (brand: String, rest: String)? {
            var prefix = ""
            var result: (String, String)?
            for word in text.split(whereSeparator: \.isWhitespace) {
                prefix += Self.key(String(word))
                if prefix.count > longest { break }
                guard let brand = brands[prefix], word.endIndex != text.endIndex || submitted else { continue }
                let rest = text[word.endIndex...].drop(while: \.isWhitespace)
                // "Chipotle chicken" can be a food. Require an explicit restaurant selection.
                if ["chipotle", "cava", "chilis", "chickfil"].contains(prefix),
                   !(submitted && rest.isEmpty) { continue }
                result = (brand, String(rest))
            }
            return result
        }

        func contains(_ brand: String) -> Bool { brands[Self.key(brand)] == brand }

        /// `loosely` also takes "Chipotle Chicken Bowl", which isn't on the menu by that name.
        func split(_ name: String, loosely: Bool = false) -> (dish: String, brand: String)? {
            var prefix = ""
            var result: (String, String)?
            let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":–—-,|"))
            for word in name.split(whereSeparator: { $0.isWhitespace || ":–—|".contains($0) }) {
                prefix += Self.key(String(word))
                if prefix.count > longest { break }
                guard let brand = brands[prefix] else { continue }
                let dish = String(name[word.endIndex...]).trimmingCharacters(in: separators)
                guard dish.contains(where: { $0.isLetter }) else { return nil }
                // Ingredient names and short aliases can also be ordinary words.
                if prefix.count <= 2 || !loosely && ["chipotle", "cava", "chilis", "chickfil"].contains(prefix) {
                    guard dishes[brand]?.contains(Self.key(dish)) == true else { continue }
                }
                result = (dish, brand)
            }
            return result
        }
    }
}
