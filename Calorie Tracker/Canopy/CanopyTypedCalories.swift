import Foundation

/// Calories typed along with a food: "latte 190 cal", "muffin 410 calories 6g protein", or only "350".
struct CanopyTypedCalories: Equatable {
    let calories: Int
    let protein: Int?
    /// The text without the calories and protein. Empty when only a number was typed.
    let food: String

    /// Nil when no calories were typed.
    init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let number = trimmed.wholeMatch(of: /[0-9]{2,4}/), let calories = Int(number.output), calories > 0 {
            (self.calories, protein, food) = (calories, nil, "")
            return
        }
        let counted = /(?:^|[\s,(])([0-9]{1,2},[0-9]{3}|[0-9]{1,4})\s*(?:kcals?|cals?|calories|calorie)(?=$|[\s.,)])[.)]?/.ignoresCase()
        guard let found = trimmed.firstMatch(of: counted),
              let calories = Int(found.output.1.filter(\.isNumber)), calories > 0 else { return nil }
        var rest = trimmed.replacingCharacters(in: found.range, with: " ")
        // Only at the end, since "20g protein bar" is a food.
        let ending = /(?:^|[\s,])([0-9]{1,3})\s*(?:g|grams?)?\s*(?:of\s+)?protein[\s.,]*$/.ignoresCase()
        if let match = rest.firstMatch(of: ending) {
            protein = Int(match.output.1)
            rest.removeSubrange(match.range)
        } else {
            protein = nil
        }
        self.calories = calories
        var words = rest.split(whereSeparator: \.isWhitespace).map(String.init).filter { $0.contains { $0.isLetter || $0.isNumber } }
        while let last = words.last, ["with", "and", "at", "is", "for"].contains(last.lowercased()) { words.removeLast() }
        food = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:-–+"))
    }

    /// The text to look foods up by: without the calories, unless they are all there is.
    static func words(in query: String) -> String {
        guard let typed = CanopyTypedCalories(query), !typed.food.isEmpty else { return query }
        return typed.food
    }

    /// One serving, ready to log.
    var asFood: CanopyFood {
        var result = CanopyFood(
            // The same text is the same food, so it stays picked while the results refresh.
            id: "typed-\(food.lowercased())-\(calories)-\(protein ?? -1)",
            name: name,
            calories: calories,
            nutrients: protein.map { ["g_protein": $0] } ?? [:],
            servingAmount: 1,
            servingUnit: "serving",
            origin: .logged(nil)
        )
        result.hasTypedAmount = true
        return result
    }

    private var name: String {
        guard !food.isEmpty else { return "Quick calories" }
        // Someone who typed capitals meant them.
        guard food == food.lowercased() else { return food }
        return food.split(separator: " ").enumerated().map { index, word in
            index > 0 && ["with", "and", "of", "in", "on", "the", "a"].contains(word) ? String(word) : word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }
}
