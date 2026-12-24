import SwiftUI

/// A recipe to look over before it's saved.
struct RecipeImportRequest: Identifiable {
    let id = UUID()
    /// Recipe text sent from Siri or Shortcuts, which still has to be worked out.
    var text = ""
    /// A recipe AI already read from a web page or picture.
    var recipe: Recipe?
    /// The finished AI request it came from, kept until the recipe is saved.
    var jobID: String?
}

/// A recipe read from a web page or picture.
struct ImportedRecipe: Decodable {
    struct Response: Decodable {
        let recipe: ImportedRecipe
    }

    /// The amount is all the recipe uses, and the calories and nutrients are for that amount.
    struct Ingredient: Decodable {
        let name: String
        let amount: Double
        let unit: String
        let calories: Int
        let nutrients: [String: Int]
    }

    let name: String
    /// Missing when the recipe doesn't say how many it serves.
    let servings: Double?
    let ingredients: [Ingredient]

    var recipe: Recipe {
        var recipe = Recipe(name: name, ingredients: ingredients.map {
            var nutrients = NutrientCatalog.acceptedImportedNutrientValues($0.nutrients)
            nutrients["calories"] = nil
            return RecipeIngredient(
                name: $0.name, baseCalories: $0.calories, baseNutrients: nutrients, baseServingAmount: $0.amount, servingUnit: $0.unit
            )
        })
        if let servings, servings > 0 {
            (recipe.servingAmount, recipe.servingUnit) = (servings, "serving")
        } else {
            recipe.useAutomaticServing()
        }
        return recipe
    }
}

/// Works out the ingredients, then opens them in the recipe editor. Nothing is saved until the user does.
struct RecipeImportView<Editor: View>: View {
    let request: RecipeImportRequest
    let load: (String) async throws -> Recipe
    @ViewBuilder let editor: (Recipe) -> Editor

    @State private var recipe: Recipe?
    @State private var failure: String?
    @State private var attempt = 0

    var body: some View {
        if let recipe = recipe ?? request.recipe {
            editor(recipe)
        } else {
            Group {
                if let failure {
                    ContentUnavailableView {
                        Label("Recipe not imported", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(failure)
                    } actions: {
                        Button("Try again") {
                            self.failure = nil
                            attempt += 1
                        }
                    }
                } else {
                    ProgressView("Working out the ingredients…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: attempt) {
                do {
                    recipe = try await load(request.text)
                } catch {
                    guard !Task.isCancelled else { return }
                    failure = (error as? AITextMealError)?.errorDescription
                        ?? "Check your connection and try again."
                }
            }
        }
    }
}

extension ContentView {
    func openRecipeImport(_ request: RecipeImportRequest) {
        if AppUI.isCanopy {
            canopy.sheet = .importRecipe(request)
        } else {
            recipeImport = request
        }
    }

    /// The recipe was saved, so what AI read isn't needed again.
    func finishRecipeImport(_ request: RecipeImportRequest) {
        if let id = request.jobID { aiJobs.discard([id]) }
    }

    func importedRecipe(from text: String) async throws -> Recipe {
        let portions = try await canopySources.estimateText(
            "List every ingredient of this whole recipe as its own item, with the full amount the recipe uses:\n\(text)"
        )
        guard !portions.isEmpty else { throw AITextMealError.apiError("No ingredients were found in that text.") }
        var recipe = Recipe(name: Self.recipeName(in: text), ingredients: portions.map { RecipeIngredient($0) })
        recipe.useAutomaticServing()
        return recipe
    }

    /// The first line, when it reads like a title.
    static func recipeName(in text: String) -> String {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard lines.count > 1, let first = lines.first, first.count <= 60, first.first?.isNumber == false else {
            return "Imported recipe"
        }
        return first
    }
}
