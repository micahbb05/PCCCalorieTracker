// Calorie Tracker 2026

import SwiftUI

struct RecipesSheetView: View {
    @Binding var recipes: [Recipe]
    let quickAddFoods: [QuickAddFood]
    let loggedEntries: [MealEntry]
    let trackedNutrientKeys: [String]
    let surfacePrimary: Color
    let surfaceSecondary: Color
    let textPrimary: Color
    let textSecondary: Color
    let accent: Color
    let onSearchFoods: (String) async throws -> [QuickAddFood]
    let onLookupBarcode: (String) async throws -> QuickAddFood
    let onLogRecipe: (Recipe) -> Void

    init(
        recipes: Binding<[Recipe]>,
        quickAddFoods: [QuickAddFood],
        loggedEntries: [MealEntry] = [],
        trackedNutrientKeys: [String],
        surfacePrimary: Color,
        surfaceSecondary: Color,
        textPrimary: Color,
        textSecondary: Color,
        accent: Color,
        onSearchFoods: @escaping (String) async throws -> [QuickAddFood] = { _ in [] },
        onLookupBarcode: @escaping (String) async throws -> QuickAddFood = { _ in throw URLError(.badURL) },
        onLogRecipe: @escaping (Recipe) -> Void
    ) {
        self._recipes = recipes
        self.quickAddFoods = quickAddFoods
        self.loggedEntries = loggedEntries
        self.trackedNutrientKeys = trackedNutrientKeys
        self.surfacePrimary = surfacePrimary
        self.surfaceSecondary = surfaceSecondary
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.accent = accent
        self.onSearchFoods = onSearchFoods
        self.onLookupBarcode = onLookupBarcode
        self.onLogRecipe = onLogRecipe
    }

    // Wraps a recipe (or nil for new) so .sheet(item:) always recreates the editor with fresh state.
    private struct EditorContext: Identifiable {
        let id = UUID()
        let recipe: Recipe?
    }

    @Environment(\.dismiss) private var dismiss
    @State private var editorContext: EditorContext?
    @State private var loggingRecipe: Recipe?
    @State private var pendingDeleteRecipe: Recipe?

    private var sortedRecipes: [Recipe] {
        recipes.sorted { $0.lastUsedAt > $1.lastUsedAt }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: AppTheme.sheetBackgroundGradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                Group {
                    if recipes.isEmpty {
                        emptyStateView
                    } else {
                        recipeListView
                    }
                }
            }
            .navigationTitle("Recipes")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editorContext = EditorContext(recipe: nil)
                        Haptics.selection()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(accent)
                }
            }
        }
        .sheet(item: $editorContext) { ctx in
            RecipeEditorSheet(
                recipe: ctx.recipe,
                quickAddFoods: quickAddFoods,
                loggedEntries: loggedEntries,
                trackedNutrientKeys: trackedNutrientKeys,
                surfacePrimary: surfacePrimary,
                surfaceSecondary: surfaceSecondary,
                textPrimary: textPrimary,
                textSecondary: textSecondary,
                accent: accent,
                onSearchFoods: onSearchFoods,
                onLookupBarcode: onLookupBarcode,
                onSave: saveOrUpdate
            )
        }
        .sheet(item: $loggingRecipe) { recipe in
            RecipeLogSheet(
                recipe: recipe,
                quickAddFoods: quickAddFoods,
                loggedEntries: loggedEntries,
                trackedNutrientKeys: trackedNutrientKeys,
                surfacePrimary: surfacePrimary,
                surfaceSecondary: surfaceSecondary,
                textPrimary: textPrimary,
                textSecondary: textSecondary,
                accent: accent,
                onSearchFoods: onSearchFoods,
                onLookupBarcode: onLookupBarcode,
                onLog: { logged in
                    onLogRecipe(logged)
                    updateLastUsed(logged)
                    loggingRecipe = nil
                },
                onEdit: { r in
                    loggingRecipe = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        editorContext = EditorContext(recipe: r)
                    }
                }
            )
            .id(recipe.id)
        }
        .interactiveDismissDisabled(
            editorContext != nil ||
            loggingRecipe != nil ||
            pendingDeleteRecipe != nil
        )
        .confirmationDialog(
            "Delete Recipe?",
            isPresented: Binding(
                get: { pendingDeleteRecipe != nil },
                set: { if !$0 { pendingDeleteRecipe = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let recipe = pendingDeleteRecipe {
                Button("Delete \"\(recipe.name)\"", role: .destructive) {
                    withAnimation {
                        recipes.removeAll { $0.id == recipe.id }
                    }
                    pendingDeleteRecipe = nil
                    Haptics.removal()
                }
            }
            Button("Cancel", role: .cancel) { pendingDeleteRecipe = nil }
        } message: {
            Text("This cannot be undone.")
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 20) {
            Spacer()

            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(accent.opacity(0.12))
                        .frame(width: 72, height: 72)
                    Image(systemName: "book.closed.fill")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(accent)
                }

                VStack(spacing: 8) {
                    Text("No recipes yet")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(textPrimary)
                    Text("Create a recipe to combine multiple foods into a single quick-add entry.")
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(textSecondary)
                        .padding(.horizontal, 24)
                }

                Button {
                    editorContext = EditorContext(recipe: nil)
                    Haptics.selection()
                } label: {
                    Label("Create First Recipe", systemImage: "plus")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(accent)
                        )
                }
                .buttonStyle(.plain)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var recipeListView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(sortedRecipes) { recipe in
                    recipeCard(recipe)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
    }

    private func recipeCard(_ recipe: Recipe) -> some View {
        Button {
            loggingRecipe = recipe
            Haptics.selection()
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(accent.opacity(0.13))
                        .frame(width: 46, height: 46)
                    Image(systemName: "fork.knife")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(accent)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(recipe.name)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(textPrimary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text("\(recipe.totalCalories) cal")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accent.opacity(0.85))
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(textSecondary.opacity(0.5))
                        Text("\(recipe.ingredients.count) ingredient\(recipe.ingredients.count == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundStyle(textSecondary)
                    }
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(textSecondary.opacity(0.5))
            }
            .padding(16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.14))
        .contextMenu {
            Button {
                editorContext = EditorContext(recipe: recipe)
            } label: {
                Label("Edit Recipe", systemImage: "pencil")
            }
            Button(role: .destructive) {
                pendingDeleteRecipe = recipe
            } label: {
                Label("Delete Recipe", systemImage: "trash")
            }
            .tint(.red)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                pendingDeleteRecipe = recipe
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .tint(.red)
            Button {
                editorContext = EditorContext(recipe: recipe)
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            .tint(accent)
        }
    }

    private func saveOrUpdate(_ recipe: Recipe) {
        if let idx = recipes.firstIndex(where: { $0.id == recipe.id }) {
            recipes[idx] = recipe
        } else {
            withAnimation {
                recipes.append(recipe)
            }
        }
    }

    private func updateLastUsed(_ recipe: Recipe) {
        if let idx = recipes.firstIndex(where: { $0.id == recipe.id }) {
            // Update only lastUsedAt on the stored recipe — do NOT use the adjusted
            // recipe from the log sheet, which may have temporary multiplier changes.
            recipes[idx] = recipes[idx].withLastUsedAt(Date())
        }
    }
}
