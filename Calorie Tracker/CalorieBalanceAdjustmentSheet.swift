import SwiftUI

extension CalorieBalanceState {
    /// Shrinks the balance to `magnitude` calories, keeping its direction. Never grows it.
    mutating func reduceBalance(toMagnitude magnitude: Int) {
        let kept = min(max(magnitude, 0), abs(remainingBalanceCalories))
        remainingBalanceCalories = remainingBalanceCalories < 0 ? -kept : kept
    }
}

/// Lets the user balance out only part of their current calorie balance.
struct CalorieBalanceAdjustmentSheet: View {
    let balance: Int
    let isBalancingEnabled: Bool
    let onSave: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var kept: Int

    init(balance: Int, isBalancingEnabled: Bool, onSave: @escaping (Int) -> Void) {
        self.balance = balance
        self.isBalancingEnabled = isBalancingEnabled
        self.onSave = onSave
        _kept = State(initialValue: abs(balance))
    }

    private var total: Int { abs(balance) }

    /// Rounds to 10s while still letting the slider land on the exact full balance.
    private var sliderValue: Binding<Double> {
        Binding(
            get: { Double(kept) },
            set: { newValue in
                kept = newValue >= Double(total)
                    ? total
                    : min(Int((newValue / 10).rounded()) * 10, total)
            }
        )
    }

    private var previewText: String {
        let daily = CalorieBalanceState.dailyAdjustment(for: balance < 0 ? -kept : kept)
        let days = CalorieBalanceState.estimatedDays(for: kept)
        guard daily != 0 else { return "Your daily goal won't be adjusted." }
        let verb = daily > 0 ? "Subtracts" : "Adds"
        let suffix = isBalancingEnabled ? "" : " once balancing is on"
        return "\(verb) \(abs(daily)) cal/day to start, for about \(days) \(days == 1 ? "day" : "days")\(suffix)."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Adjust balance")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("Choose how much of your \(total) cal to balance out. The rest is let go.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Balance \(kept) cal")
                        .font(.headline)
                    Spacer()
                    Text("Let go \(total - kept) cal")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .monospacedDigit()

                Slider(value: sliderValue, in: 0...Double(max(total, 1)))
                    .tint(AppTheme.accent)
                    .accessibilityLabel("Calories to balance")
                    .accessibilityValue("\(kept) of \(total) calories")

                HStack(alignment: .firstTextBaseline) {
                    Text(previewText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Half") {
                        kept = total / 2
                        Haptics.selection()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                }
            }

            VStack(spacing: 12) {
                Button {
                    onSave(kept)
                    Haptics.impact(.light)
                    dismiss()
                } label: {
                    Text("Save")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(AppTheme.accent)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(kept == total)
                .opacity(kept == total ? 0.45 : 1)

                Button("Cancel") { dismiss() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 28)
        .padding(.bottom, 20)
        .presentationDetents([.height(370)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
    }
}
