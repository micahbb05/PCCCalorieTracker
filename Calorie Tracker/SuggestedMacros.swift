import Foundation

/// Protein, fat and carbs to start with, from body details and the goal's calories.
///
/// - Protein: 2 g per kg, whichever way weight is going. That is the top of the usual range for people who exercise,
///   1.4 to 2 (ISSN 2017). Gains from strength training level off near 1.6 on average, with 2.2 still possible
///   (Morton 2018), and more protein keeps more muscle while losing weight (PubMed 39002131).
/// - Fat and carbs: the ranges in the Dietary Reference Intakes, 20–35% and 45–65% of calories, with 130 g of carbs
///   as the daily minimum. Fat starts at 25%, which leaves more for carbs.
nonisolated struct SuggestedMacros: Equatable {
    struct Body {
        let age: Int
        let heightInches: Int
        let pounds: Double

        /// Weight in kg, but no more than at a BMI of 25, so protein doesn't get too high for a larger body.
        fileprivate var proteinKilograms: Double {
            let meters = Double(heightInches) * 0.0254
            return min(pounds * 0.45359237, 25 * meters * meters)
        }
    }

    let protein: Int
    let fat: Int
    let carbs: Int

    /// `body` is nil when only calories burned at rest are known, which leaves a split by percentage.
    init(calories: Int, body: Body?) {
        let calories = Double(max(calories, 1))
        var protein = calories * 0.2 / 4
        var fat = calories * 0.25 / 9

        // The studies on protein by weight are of adults.
        if let body, body.age >= 18 {
            let most = calories * 0.35 / 4
            protein = min(body.proteinKilograms * 2, most)
            // Fat makes room for carbs first, then protein does.
            fat = min(fat, max(calories * 0.2, calories * 0.55 - protein * 4) / 9)
            if calories - protein * 4 - fat * 9 < Self.leastCarbs * 4 {
                let least = min(body.proteinKilograms * 1.2, most)
                protein = min(protein, max(least, (calories - fat * 9 - Self.leastCarbs * 4) / 4))
            }
        }

        self.protein = Self.rounded(protein, "g_protein")
        self.fat = Self.rounded(fat, "g_fat")
        // From the rounded ones, so the three still add up.
        carbs = Self.rounded((calories - Double(self.protein * 4 + self.fat * 9)) / 4, "g_carbs")
    }

    func goal(for key: String) -> Int? {
        switch key {
        case "g_protein": protein
        case "g_fat": fat
        case "g_carbs": carbs
        case NetCarbs.key: Self.rounded(Double(carbs - NutrientCatalog.definition(for: "g_fiber").defaultGoal), NetCarbs.key)
        default: nil
        }
    }

    private static let leastCarbs = 130.0

    private static func rounded(_ grams: Double, _ key: String) -> Int {
        let nutrient = NutrientCatalog.definition(for: key)
        return min(max(Int((grams / 5).rounded()) * 5, nutrient.minGoal), nutrient.maxGoal)
    }
}
