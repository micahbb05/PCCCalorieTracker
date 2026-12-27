import Foundation

struct FoodListResult: Identifiable, Hashable {
    let id: String
    let name: String
    let brand: String?
    let calories: Int
    let nutrientValues: [String: Int]
    let servingAmount: Double
    let servingUnit: String
    let servingDescription: String?
}

enum FoodListError: LocalizedError {
    case noResults

    var errorDescription: String? { "No foods matched that search." }
}

/// Searches the food list on this iPhone, for the screens that aren't Canopy's.
struct FoodListService {
    func searchFoods(query: String) async throws -> [FoodListResult] {
        let found = await CommonFoods.results(for: query)
        try Task.checkCancellation()
        let entries = found.foods + found.restaurantFoods.prefix(20).map { $0.entries[$0.usual] }
        guard !entries.isEmpty else { throw FoodListError.noResults }
        return entries.map { entry in
            FoodListResult(
                id: entry.id,
                name: entry.size.isEmpty ? entry.name : "\(entry.name), \(entry.size.lowercased())",
                brand: entry.brand.isEmpty ? nil : entry.brand,
                calories: Int(entry.calories.rounded()),
                nutrientValues: entry.nutrients.mapValues { Int($0.rounded()) },
                servingAmount: entry.amount,
                servingUnit: entry.unit,
                servingDescription: nil
            )
        }
    }
}
