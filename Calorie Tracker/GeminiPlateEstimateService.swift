import Foundation

/// Portions the backend estimated from a plate photo, keyed by menu item name.
struct PlateEstimateResponse: Decodable {
    let ozByFoodName: [String: Double]?
    /// For discrete items.
    let countByFoodName: [String: Double]?
    /// Inferred base serving in oz, for units like "1 each".
    let baseOzByFoodName: [String: Double]?
}

/// What a plate estimate needs to be reviewed later, wherever the user is by then.
struct PlateEstimateContext: Codable {
    let items: [MenuItem]
    let mealGroup: MealGroup
}

struct PlateEstimateReview {
    let items: [MenuItem]
    let mealGroup: MealGroup
    var ozByItemId: [String: Double]
    let baseOzByItemId: [String: Double]
}
