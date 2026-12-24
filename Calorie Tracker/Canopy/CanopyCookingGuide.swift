import Foundation

/// A recipe's steps, with the ingredients and times each one names.
nonisolated struct CanopyCookingGuide {
    struct Mention: Equatable {
        /// Where the amount goes: right after the ingredient's name.
        let end: String.Index
        /// The ingredient's place in the recipe.
        let ingredient: Int
    }

    struct Step {
        let text: String
        let mentions: [Mention]
        /// Seconds, for "simmer for 20 minutes". The shorter end of "8 to 10 minutes", which is when to look.
        let times: [Int]
    }

    let steps: [Step]

    /// - Parameter ingredients: Their names, in the recipe's order.
    init(steps: [String], ingredients: [String]) {
        let names = ingredients.map(Name.init)
        var named = Set<Int>()
        self.steps = steps.map { text in
            var mentions: [Mention] = []
            for match in Self.matches(names, in: Self.words(in: text)) where named.insert(match.ingredient).inserted {
                // "Half the butter" isn't all of it, and "2 cups of rice" already says how much.
                guard !match.isPart else { continue }
                mentions.append(Mention(end: match.end, ingredient: match.ingredient))
            }
            return Step(text: text, mentions: mentions, times: Self.times(in: text))
        }
    }

    // MARK: - Ingredients

    private struct Word {
        let text: String
        let range: Range<String.Index>
        /// Only a space or hyphen separates it from the word before.
        let followsClosely: Bool
    }

    private struct Name {
        /// The words a step would use: "Chicken Thighs, raw" is "chicken thigh".
        let key: [String]
        let all: Set<String>

        init(_ name: String) {
            let words = CanopyCookingGuide.words(in: name).map(\.text)
            let main = name.prefix { $0 != "," && $0 != "(" }
            let short = CanopyCookingGuide.words(in: String(main)).map(\.text).filter { !CanopyCookingGuide.descriptions.contains($0) }
            key = short.isEmpty ? words : short
            all = Set(words)
        }

        /// How many of the words starting here are this ingredient. Part of a name counts: "chicken" or "oil".
        func length(at start: Int, in words: [Word]) -> Int {
            var longest = 0
            for first in key.indices {
                var count = 0
                while first + count < key.count, start + count < words.count, words[start + count].text == key[first + count],
                      count == 0 || words[start + count].followsClosely { count += 1 }
                guard first == 0 || first + count == key.count, count > longest else { continue }
                if count == 1, key.count > 1, CanopyCookingGuide.vague.contains(key[first]) { continue }
                longest = count
            }
            return longest
        }
    }

    private static func matches(_ names: [Name], in words: [Word]) -> [(ingredient: Int, end: String.Index, isPart: Bool)] {
        var found: [(ingredient: Int, end: String.Index, isPart: Bool)] = []
        var index = 0
        while index < words.count {
            let lengths = names.map { $0.length(at: index, in: words) }
            guard let longest = lengths.max(), longest > 0 else { index += 1; continue }
            defer { index += longest }
            var candidates = names.indices.filter { lengths[$0] == longest }
            // "Rice" is the rice when there is also rice vinegar.
            if candidates.count > 1 { candidates = candidates.filter { names[$0].key.count == longest } }
            guard candidates.count == 1, let ingredient = candidates.first else { continue }
            let next = index + longest
            // Chicken broth isn't the chicken, and peanut butter isn't the butter.
            if next < words.count, words[next].followsClosely, otherFoods.contains(words[next].text) { continue }
            if index > 0, words[index].followsClosely, kinds.contains(words[index - 1].text),
               !names[ingredient].all.contains(words[index - 1].text) { continue }
            found.append((ingredient, words[next - 1].range.upperBound, isPart(before: index, in: words)))
        }
        return found
    }

    private static func isPart(before index: Int, in words: [Word]) -> Bool {
        var isNearest = true
        var place = index
        for _ in 0..<4 {
            guard place > 0, words[place].followsClosely else { return false }
            place -= 1
            let word = words[place].text
            if ["of", "the", "your"].contains(word) { continue }
            // "Slice the chicken" is what to do, and "a slice of bread" is how much.
            if actions.contains(word), words[place + 1].text != "of" {
                let before = place > 0 && words[place].followsClosely ? words[place - 1].text : ""
                guard ["a", "an", "one", "two", "three", "four", "few"].contains(before) || before.first?.isNumber == true else { return false }
            }
            if joiners.contains(word) { return false }
            if parts.contains(word) || (isNearest && (measures.contains(word) || word.first?.isNumber == true)) { return true }
            isNearest = false
        }
        return false
    }

    private static func words(in text: String) -> [Word] {
        var words: [Word] = []
        var last = text.startIndex
        for match in text.matches(of: #/[\p{L}\p{N}]+/#) {
            let gap = text[last..<match.range.lowerBound]
            words.append(Word(
                text: singular(match.output.lowercased().folding(options: .diacriticInsensitive, locale: nil)),
                range: match.range, followsClosely: !words.isEmpty && gap.allSatisfy { $0.isWhitespace || $0 == "-" }
            ))
            last = match.range.upperBound
        }
        return words
    }

    private static func singular(_ word: String) -> String {
        guard word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss"), !word.hasSuffix("us") else { return word }
        if word.hasSuffix("ies"), word.count > 4 { return word.dropLast(3) + "y" }
        if ["oes", "shes", "ches", "sses", "xes"].contains(where: word.hasSuffix) { return String(word.dropLast(2)) }
        return String(word.dropLast())
    }

    /// In a food's name, but often not in the steps.
    private static let descriptions: Set = [
        "raw", "dry", "dried", "cooked", "uncooked", "fresh", "frozen", "canned", "organic", "large", "medium", "small", "boneless",
        "skinless", "extra", "virgin", "low", "reduced", "nonfat", "fat", "free", "lean", "unsalted", "salted", "whole", "ground",
        "chopped", "diced", "sliced", "minced", "shredded", "grated", "plain", "sodium",
    ]
    /// Says too little by itself: "the sauce" is usually what is being made.
    private static let vague: Set = [
        "sauce", "powder", "juice", "mix", "seasoning", "dressing", "paste", "seed", "leaf", "flake", "extract", "sweet", "hot", "red",
        "white", "green", "black", "brown", "yellow", "soy", "sour", "heavy", "baking", "all", "purpose", "half", "bell",
    ]
    /// After a food's name, these make it another one, or something that isn't an ingredient.
    private static let otherFoods: Set = [
        "broth", "stock", "bouillon", "sauce", "vinegar", "paste", "powder", "oil", "juice", "milk", "cream", "cheese", "butter", "flour",
        "flake", "seasoning", "seed", "soup", "noodle", "bread", "zest", "peel", "syrup", "extract", "mixture", "cooker", "pan", "pot",
        "dish", "bowl", "wine",
    ]
    /// Before a food's name, these make it another one unless they are part of the name.
    private static let kinds: Set = [
        "black", "white", "red", "green", "bell", "sour", "peanut", "almond", "coconut", "cocoa", "soy", "fish", "rice", "apple", "lemon",
        "lime", "orange", "sesame", "olive", "vegetable", "canola", "avocado", "cayenne", "chili", "ice", "oat", "sweet", "cream",
        "baking", "brown", "powdered",
    ]
    private static let parts: Set = [
        "half", "remaining", "rest", "some", "most", "third", "quarter", "little", "more", "leftover", "additional", "reserved", "another",
        "bit",
    ]
    private static let measures: Set = [
        "cup", "tbsp", "tablespoon", "tsp", "teaspoon", "g", "gram", "kg", "oz", "ounce", "lb", "pound", "ml", "liter", "pinch", "dash",
        "drizzle", "splash", "handful", "slice", "piece",
    ]
    private static let actions: Set = ["slice", "drizzle", "splash", "dash", "quarter", "pinch", "rest", "piece"]
    private static let joiners: Set = ["and", "with", "in", "to", "into", "over", "then", "plus", "or", "on"]

    // MARK: - Times

    /// How long each step says to wait, in seconds.
    static func times(in text: String) -> [Int] {
        let number = #"(?:\d+(?:\.\d+)?(?:\s+\d/\d|\s?[½¼¾⅓⅔])?|\d/\d|[½¼¾⅓⅔]|\b(?:half an|an?|one|two|three|four|five|six|seven|eight|nine|ten|fifteen|twenty|thirty)\b)"#
        let unit = #"(hours?|hrs?|minutes?|mins?|seconds?|secs?)\b"#
        let pattern = "(\(number.replacing("\\d/\\d|[½", with: "\\d+/\\d+|[½")))(?:\\s*(?:-|–|—|to|or)\\s*(\(number)))?[\\s-]*\(unit)"
            + "(?:(\\s+and\\s+a\\s+half)|(?:\\s*,)?(?:\\s+and)?\\s+(\(number))\\s*(minutes?|mins?)\\b)?"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        let text = text as NSString
        return regex.matches(in: text as String, range: NSRange(location: 0, length: text.length)).compactMap { match in
            func part(_ index: Int) -> String? {
                match.range(at: index).location == NSNotFound ? nil : text.substring(with: match.range(at: index))
            }
            // "Stirring every 5 minutes" and "for the last 5 minutes" aren't something to wait for.
            let before = text.substring(to: match.range.location).lowercased().split { !$0.isLetter }.last
            guard !["every", "last", "final"].contains(before.map(String.init) ?? ""),
                  var amount = part(1).flatMap(value), let unit = part(3)?.lowercased().first else { return nil }
            // "1-1/2 hours" is one and a half.
            if let second = part(2).flatMap(value), second < 1, second < amount { amount += second }
            if part(4) != nil { amount += 0.5 }
            var seconds = amount * (unit == "h" ? 3600 : unit == "m" ? 60 : 1)
            if unit == "h", let minutes = part(5).flatMap(value) { seconds += minutes * 60 }
            let whole = Int(seconds.rounded())
            return (10...86_400).contains(whole) ? whole : nil
        }
    }

    private static func value(_ text: String) -> Double? {
        let words = [
            "half an": 0.5, "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
            "nine": 9, "ten": 10, "fifteen": 15, "twenty": 20, "thirty": 30,
        ]
        if let word = words[text.lowercased()] { return word }
        let fractions: [Character: Double] = ["½": 0.5, "¼": 0.25, "¾": 0.75, "⅓": 1.0 / 3, "⅔": 2.0 / 3]
        var total = 0.0
        for part in text.split(separator: " ") {
            var part = String(part)
            if let last = part.last, let fraction = fractions[last] {
                total += fraction
                part.removeLast()
            }
            guard !part.isEmpty else { continue }
            let sides = part.split(separator: "/").compactMap { Double($0) }
            if sides.count == 2, sides[1] > 0 { total += sides[0] / sides[1] } else if let number = Double(part) { total += number }
        }
        return total > 0 ? total : nil
    }
}
