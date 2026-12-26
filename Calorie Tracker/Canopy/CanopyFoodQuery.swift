import Foundation

/// A word prepared for comparing letter by letter.
nonisolated struct CanopySearchWord {
    let letters: [UInt8]
    /// One bit per letter used, to rule out most words without comparing them.
    let used: UInt64

    init(_ word: some StringProtocol) {
        letters = Array(word.utf8)
        used = letters.reduce(0) { $0 | 1 << UInt64($1 & 63) }
    }
}

/// Finds your own foods from what is typed, allowing for typos, plurals and missing spaces.
struct CanopyFoodQuery {
    private struct Word {
        let text: String
        let letters: CanopySearchWord
        /// "eggs" also finds "egg".
        let singulars: Set<String>
        /// How many letters may be wrong.
        let typos: Int
        /// Words like "and" don't have to be in the name.
        let isOptional: Bool
    }

    private static let fillers: Set = ["and", "with", "of", "the", "in", "n"]

    private let text: String
    private let joined: String
    private let words: [Word]

    /// Nil when there is nothing to look for.
    init?(_ query: String) {
        text = CanopyFoodLibrary.normalized(query)
        let parts = text.split(separator: " ").map(String.init)
        guard !parts.isEmpty else { return nil }
        joined = parts.joined()
        let hasFood = parts.contains { !Self.fillers.contains($0) }
        words = parts.map {
            Word(
                text: $0,
                letters: CanopySearchWord($0),
                singulars: Self.singulars(of: $0),
                // Short words are one letter from too many others.
                typos: $0.contains(where: \.isNumber) ? 0 : $0.count < 4 ? 0 : $0.count < 7 ? 1 : 2,
                isOptional: hasFood && Self.fillers.contains($0)
            )
        }
    }

    func matches(in foods: [CanopyFood]) -> [CanopyFood] {
        var found: [(food: CanopyFood, typos: Int, rank: Int, offset: Int)] = []
        var hasExact = false
        for (offset, food) in foods.enumerated() where matchesExactly(food) {
            let rank = food.searchName == text ? 0 : food.searchName.hasPrefix(text) ? 1 : 2
            found.append((food, 0, rank, offset))
            hasExact = true
        }
        // Once something is spelled this way, only a longer word is worth second-guessing.
        if !hasExact || words.contains(where: { $0.text.count >= 6 }) {
            let exact = Set(found.map(\.offset))
            for (offset, food) in foods.enumerated() where !exact.contains(offset) {
                if let typos = typos(in: food) { found.append((food, typos, 0, offset)) }
            }
        }
        return found
            .sorted { ($0.typos, $0.rank, $0.offset) < ($1.typos, $1.rank, $1.offset) }
            .map(\.food)
    }

    /// Whether it matches without allowing for a typo.
    func matchesExactly(_ food: CanopyFood) -> Bool {
        words.allSatisfy { $0.isOptional || Self.isExact($0, in: food) } || matchesWithoutSpaces(food)
    }

    /// Whether the food's whole name was typed, not only part of it. "chicken" isn't "Chicken sandwich".
    func isWholeName(of food: CanopyFood) -> Bool {
        if joined == food.searchName.filter({ $0 != " " }) { return true }
        let typed = words.filter { !$0.isOptional }.map { $0.singulars.union([$0.text]) }
        func isTyped(_ word: String) -> Bool {
            let forms = Self.singulars(of: word).union([word])
            return typed.contains { !$0.isDisjoint(with: forms) }
        }
        // The brand may be typed too, but nothing else may be left over.
        let known = food.searchWords.map { Self.singulars(of: String($0)).union([String($0)]) }
        return typed.allSatisfy { word in known.contains { !$0.isDisjoint(with: word) } }
            && food.searchName.split(separator: " ").map(String.init).allSatisfy { Self.fillers.contains($0) || isTyped($0) }
    }

    private static func isExact(_ word: Word, in food: CanopyFood) -> Bool {
        food.searchWords.contains { $0.hasPrefix(word.text) || (!word.singulars.isEmpty && word.singulars.contains(String($0))) }
    }

    /// "proteinbar" finds "Protein bar", and "pea nut" finds "Peanut".
    private func matchesWithoutSpaces(_ food: CanopyFood) -> Bool {
        guard joined.count >= 5, words.count > 1 || food.nameWords.count > 1 else { return false }
        var rest = food.searchName[...]
        while !rest.isEmpty {
            if Self.starts(rest, with: joined) { return true }
            guard let space = rest.firstIndex(of: " ") else { return false }
            rest = rest[rest.index(after: space)...]
        }
        return false
    }

    /// Whether the text starts with these letters, skipping its spaces.
    private static func starts(_ text: Substring, with letters: String) -> Bool {
        var left = letters.utf8[...]
        for letter in text.utf8 where letter != UInt8(ascii: " ") {
            guard let next = left.first else { return true }
            guard next == letter else { return false }
            left.removeFirst()
        }
        return left.isEmpty
    }

    /// How many letters are wrong in all, or nil when this isn't the food.
    private func typos(in food: CanopyFood) -> Int? {
        var total = 0
        for word in words where !word.isOptional && !Self.isExact(word, in: food) {
            guard word.typos > 0 else { return nil }
            var fewest: Int?
            for other in food.nameWords {
                guard let count = Self.typos(word.letters, in: other, atMost: min(word.typos, fewest ?? .max)) else { continue }
                fewest = count
                if count == 1 { break }
            }
            guard let fewest else { return nil }
            total += fewest
        }
        return total
    }

    /// Letters missing, added, wrong or swapped between what was typed and this word, or the start of it.
    nonisolated static func typos(_ typed: CanopySearchWord, in word: CanopySearchWord, atMost limit: Int) -> Int? {
        let a = typed.letters, b = word.letters
        guard limit > 0, a.count >= 4, b.count >= 3, a.count <= b.count + limit,
              // Every letter typed that isn't in the word at all is a typo of its own.
              (typed.used & ~word.used).nonzeroBitCount <= limit else { return nil }
        // People rarely get the first letter wrong, and short words need it to stay apart.
        let sameStart = a[0] == b[0] || (a[0] == b[1] && a[1] == b[0])
        guard sameStart || a.count >= 6 else { return nil }

        // Each row holds the changes needed to turn the letters typed so far into each start of the word.
        let width = min(b.count, a.count + limit)
        var beforeLast = [Int](repeating: 0, count: width + 1)
        var last = Array(0...width)
        var row = last
        for i in 1...a.count {
            row[0] = i
            var lowest = i
            for j in 1...width {
                // Between four-letter words a wrong letter is usually another food: "corn" and "cork".
                var best = last[j - 1] + (a[i - 1] == b[j - 1] ? 0 : a.count == 4 ? 2 : 1)
                best = min(best, last[j] + 1, row[j - 1] + 1)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { best = min(best, beforeLast[j - 2] + 1) }
                row[j] = best
                lowest = min(lowest, best)
            }
            guard lowest <= limit || i == 1 else { return nil }
            (beforeLast, last, row) = (last, row, beforeLast)
        }

        var fewest = width == b.count ? last[width] : Int.max
        // A word still being typed has to end on the right letter, or "steak" would find "steamed".
        for j in stride(from: 3, to: width + 1, by: 1) where b[j - 1] == a[a.count - 1] { fewest = min(fewest, last[j]) }
        if !sameStart, fewest > 1 { return nil }
        return fewest > 0 && fewest <= limit ? fewest : nil
    }

    private static func singulars(of word: String) -> Set<String> {
        guard word.count >= 4, word.hasSuffix("s"), !word.hasSuffix("ss") else { return [] }
        var found: Set = [String(word.dropLast())]
        if word.hasSuffix("es") { found.insert(String(word.dropLast(2))) }
        if word.hasSuffix("ies") { found.insert(word.dropLast(3) + "y") }
        return found
    }
}
