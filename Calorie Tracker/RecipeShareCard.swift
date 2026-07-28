// Calorie Tracker 2026

import SwiftUI

struct RecipeShareCard: View {
    let recipe: Recipe
    let trackedNutrientKeys: [String]

    private static let cardWidth: CGFloat = 380

    // Palette
    private let creme       = Color(red: 0.968, green: 0.945, blue: 0.895)
    private let cremeDark   = Color(red: 0.940, green: 0.910, blue: 0.855)
    private let inkDark     = Color(red: 0.130, green: 0.100, blue: 0.070)
    private let inkMid      = Color(red: 0.420, green: 0.340, blue: 0.255)
    private let warmBrown   = Color(red: 0.520, green: 0.340, blue: 0.175)

    private var protein: Int { recipe.totalNutrients["g_protein"] ?? 0 }
    private var carbs:   Int { recipe.totalNutrients["g_carbs"]   ?? 0 }
    private var fat:     Int { recipe.totalNutrients["g_fat"]     ?? 0 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Background
            creme

            // Subtle warm gradient overlay
            LinearGradient(
                colors: [warmBrown.opacity(0.07), Color.clear, cremeDark.opacity(0.60)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(alignment: .leading, spacing: 0) {
                headerSection
                thinLine(opacity: 0.20)
                calorieSection
                thinLine(opacity: 0.14)
                ingredientsSection
                thinLine(opacity: 0.14)
                macroSection
                thinLine(opacity: 0.12)
                footerSection
            }
        }
        .frame(width: Self.cardWidth)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(warmBrown.opacity(0.28), lineWidth: 1)
        )
    }

    // MARK: - Sections

    private var headerSection: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(recipe.name)
                    .font(.system(size: 27, weight: .bold, design: .serif))
                    .foregroundStyle(inkDark)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text("\(recipe.ingredients.count) ingredient\(recipe.ingredients.count == 1 ? "" : "s")")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(inkMid)
            }

            Spacer()

            Image(systemName: "fork.knife")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(warmBrown.opacity(0.45))
                .padding(.top, 4)
        }
        .padding(.horizontal, 26)
        .padding(.top, 26)
        .padding(.bottom, 18)
    }

    private var calorieSection: some View {
        HStack(alignment: .lastTextBaseline, spacing: 5) {
            Text("\(recipe.totalCalories)")
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .foregroundStyle(warmBrown)
                .monospacedDigit()
            Text("calories")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(inkMid)
                .padding(.bottom, 3)
            Spacer()
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 16)
    }

    private var ingredientsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Ingredients")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(inkMid.opacity(0.70))
                .kerning(0.8)
                .padding(.horizontal, 26)
                .padding(.top, 14)
                .padding(.bottom, 10)

            ForEach(Array(recipe.ingredients.enumerated()), id: \.element.id) { index, ing in
                HStack(alignment: .center, spacing: 10) {
                    Circle()
                        .fill(warmBrown.opacity(0.35))
                        .frame(width: 4, height: 4)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(ing.name)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(inkDark)
                            .lineLimit(1)
                        Text(formattedServing(ing))
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(inkMid.opacity(0.80))
                    }

                    Spacer(minLength: 8)

                    Text("\(ing.loggedCalories) cal")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(warmBrown)
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 9)

                if index < recipe.ingredients.count - 1 {
                    thinLine(opacity: 0.10)
                }
            }

            Color.clear.frame(height: 14)
        }
    }

    private var macroSection: some View {
        HStack(spacing: 0) {
            macroCell(value: protein, label: "Protein", unit: "g")
            macroDivider
            macroCell(value: carbs, label: "Carbs", unit: "g")
            macroDivider
            macroCell(value: fat, label: "Fat", unit: "g")
        }
        .padding(.vertical, 16)
    }

    private var footerSection: some View {
        HStack(spacing: 5) {
            Image(systemName: "flame.fill")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(warmBrown.opacity(0.55))
            Text("Calorie Tracker")
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(inkMid.opacity(0.55))
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 13)
    }

    // MARK: - Helpers

    private func thinLine(opacity: Double) -> some View {
        Rectangle()
            .fill(warmBrown.opacity(opacity))
            .frame(height: 1)
            .padding(.horizontal, 26)
    }

    private func macroCell(value: Int, label: String, unit: String) -> some View {
        VStack(spacing: 3) {
            Text("\(value)\(unit)")
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .foregroundStyle(inkDark)
                .monospacedDigit()
            Text(label)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(inkMid.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
    }

    private var macroDivider: some View {
        Rectangle()
            .fill(warmBrown.opacity(0.18))
            .frame(width: 1, height: 30)
    }

    private func formattedServing(_ ing: RecipeIngredient) -> String {
        let amt = ing.loggedServingAmount
        let unit = ing.servingUnit
        let displayUnit = ["g", "gram", "grams", "grms"].contains(unit.lowercased()) ? "g" : unit
        let inflected = inflectServingUnitToken(displayUnit, quantity: amt)
        return "\(formatServingSelectorAmount(amt)) \(inflected)"
    }
}
