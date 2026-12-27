// Calorie Tracker 2026

import Foundation

struct RecipeIngredient: Identifiable, Codable, Equatable {
    let id: UUID
    let sourceQuickAddID: UUID?
    var name: String
    let baseCalories: Int
    let baseNutrients: [String: Int]
    let baseServingAmount: Double
    let servingUnit: String
    var logMultiplier: Double
    /// Nutrients AI worked out because the food didn't list them.
    var estimatedNutrients: [String]?
    var describeIDs: [String]?

    var loggedCalories: Int {
        Int((Double(baseCalories) * logMultiplier).rounded())
    }

    var loggedNutrients: [String: Int] {
        baseNutrients.mapValues { Int((Double($0) * logMultiplier).rounded()) }
    }

    var loggedServingAmount: Double {
        baseServingAmount * logMultiplier
    }

    init(
        id: UUID = UUID(),
        sourceQuickAddID: UUID? = nil,
        name: String,
        baseCalories: Int,
        baseNutrients: [String: Int],
        baseServingAmount: Double,
        servingUnit: String,
        logMultiplier: Double = 1.0,
        estimatedNutrients: [String]? = nil
    ) {
        self.id = id
        self.sourceQuickAddID = sourceQuickAddID
        self.name = name
        self.baseCalories = max(0, baseCalories)
        self.baseNutrients = baseNutrients.mapValues { max(0, $0) }
        self.baseServingAmount = max(0.01, baseServingAmount)
        self.servingUnit = servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().isEmpty
            ? "serving" : servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.logMultiplier = max(0, logMultiplier)
        self.estimatedNutrients = estimatedNutrients
    }
}

struct Recipe: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var ingredients: [RecipeIngredient]
    var servingAmount: Double
    var servingUnit: String
    let createdAt: Date
    var lastUsedAt: Date
    /// How to make it, when it came from a page that says.
    var steps: [String]?
    /// The page it came from.
    var link: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case ingredients
        case servingAmount
        case servingUnit
        case createdAt
        case lastUsedAt
        case steps
        case link
    }

    var totalCalories: Int {
        ingredients.reduce(0) { $0 + $1.loggedCalories }
    }

    var totalNutrients: [String: Int] {
        var result: [String: Int] = [:]
        for ing in ingredients {
            for (k, v) in ing.loggedNutrients {
                result[k, default: 0] += v
            }
        }
        return result
    }

    init(
        id: UUID = UUID(),
        name: String,
        ingredients: [RecipeIngredient] = [],
        servingAmount: Double = 1.0,
        servingUnit: String = "serving",
        createdAt: Date = Date(),
        lastUsedAt: Date? = nil,
        steps: [String]? = nil,
        link: String? = nil
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Unnamed Recipe" : name
        self.ingredients = ingredients
        self.servingAmount = max(0.01, servingAmount)
        let normalizedServingUnit = servingUnit.trimmingCharacters(in: .whitespacesAndNewlines)
        self.servingUnit = normalizedServingUnit.isEmpty ? "serving" : normalizedServingUnit
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt ?? createdAt
        self.steps = steps
        self.link = link
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        let decodedName = try container.decode(String.self, forKey: .name)
        name = decodedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Unnamed Recipe" : decodedName
        ingredients = try container.decode([RecipeIngredient].self, forKey: .ingredients)
        servingAmount = max(0.01, try container.decodeIfPresent(Double.self, forKey: .servingAmount) ?? 1.0)
        let decodedServingUnit = try container.decodeIfPresent(String.self, forKey: .servingUnit) ?? "serving"
        let normalizedServingUnit = decodedServingUnit.trimmingCharacters(in: .whitespacesAndNewlines)
        servingUnit = normalizedServingUnit.isEmpty ? "serving" : normalizedServingUnit
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        lastUsedAt = try container.decode(Date.self, forKey: .lastUsedAt)
        // Never a reason to lose the recipe.
        steps = (try? container.decodeIfPresent([String].self, forKey: .steps)) ?? nil
        link = (try? container.decodeIfPresent(String.self, forKey: .link)) ?? nil
    }

    func withLastUsedAt(_ date: Date) -> Recipe {
        Recipe(
            id: id,
            name: name,
            ingredients: ingredients,
            servingAmount: servingAmount,
            servingUnit: servingUnit,
            createdAt: createdAt,
            lastUsedAt: date,
            steps: steps,
            link: link
        )
    }

    /// What a logged entry keeps. The steps stay with the saved recipe, so the food log doesn't repeat them.
    var withoutSteps: Recipe {
        var copy = self
        (copy.steps, copy.link) = (nil, nil)
        return copy
    }

    /// The page it came from, if it can be opened.
    var page: URL? { link.flatMap(URL.init(string:)).flatMap { RecipePage.isWebLink($0) ? $0 : nil } }
}

extension Array where Element == RecipeIngredient {
    // Returns (grams, isWeight:true) when weight units dominate,
    // (ml, isWeight:false) when volume units dominate, nil otherwise.
    var measurementTotal: (value: Double, isWeight: Bool)? {
        let wt = filter {
            normalizedRecipeMeasurement(amount: $0.loggedServingAmount, unit: $0.servingUnit)?.isWeight == true
        }
        let vl = filter {
            normalizedRecipeMeasurement(amount: $0.loggedServingAmount, unit: $0.servingUnit)?.isWeight == false
        }

        if !wt.isEmpty, wt.count * 2 >= count {
            let g = wt.reduce(0.0) {
                $0 + (normalizedRecipeMeasurement(amount: $1.loggedServingAmount, unit: $1.servingUnit)?.value ?? 0)
            }
            return (g, true)
        }
        if !vl.isEmpty, vl.count * 2 >= count {
            let ml = vl.reduce(0.0) {
                $0 + (normalizedRecipeMeasurement(amount: $1.loggedServingAmount, unit: $1.servingUnit)?.value ?? 0)
            }
            return (ml, false)
        }
        return nil
    }
}

func normalizedRecipeMeasurement(amount: Double, unit: String) -> (value: Double, isWeight: Bool)? {
    let safeAmount = max(amount, 0.01)
    let normalizedUnit = unit
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
        .replacingOccurrences(of: ".", with: "")
        .replacingOccurrences(of: "-", with: " ")
        .replacingOccurrences(of: "_", with: " ")
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)

    switch normalizedUnit {
    case "mg", "milligram", "milligrams":
        return (safeAmount / 1000, true)
    case "g", "gram", "grams", "grms":
        return (safeAmount, true)
    case "kg", "kilogram", "kilograms":
        return (safeAmount * 1000, true)
    case "oz", "ounce", "ounces":
        return (safeAmount * 28.3495, true)
    case "lb", "lbs", "pound", "pounds":
        return (safeAmount * 453.59237, true)
    case "ml", "milliliter", "milliliters", "millilitre", "millilitres":
        return (safeAmount, false)
    case "l", "liter", "liters", "litre", "litres":
        return (safeAmount * 1000, false)
    case "cup", "cups":
        return (safeAmount * 236.588, false)
    case "tbsp", "tablespoon", "tablespoons":
        return (safeAmount * 14.787, false)
    case "tsp", "teaspoon", "teaspoons":
        return (safeAmount * 4.929, false)
    case "fl oz", "floz", "fluid ounce", "fluid ounces":
        return (safeAmount * 29.5735, false)
    default:
        return nil
    }
}
