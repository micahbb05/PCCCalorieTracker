import SwiftUI

/// How fast to lose or gain, in pounds a week or calories a day. The other one sits under the ruler, and tapping it
/// trades places.
struct CanopyPaceControl: View {
    let isLosing: Bool
    /// Calories a day above or below what is burned, never negative.
    @Binding var calories: Double
    /// The most calories a day this kind of goal allows.
    let most: Double
    @Binding var unit: WeightPace.Unit
    /// The unsaved calories while they change, then nil.
    var onPreview: (Double?) -> Void = { _ in }

    @State private var preview: Double?

    var body: some View {
        VStack(spacing: 14) {
            Group {
                switch unit {
                case .pounds:
                    CanopyGoalAmount(
                        title: "Pounds a week", unit: "lb a week",
                        value: Binding(
                            get: { Self.pounds(calories) },
                            set: { calories = WeightPace.calories(forPounds: $0) }
                        ),
                        // A bigger number set in calories stays what it is.
                        range: 0.05...max(AdaptiveWeightGoalEngine.maximumWeeklyChangePounds, Self.pounds(calories)), step: 0.25,
                        allowsDecimals: true, spacing: 30,
                        onPreview: { show($0.map(WeightPace.calories(forPounds:))) }
                    )
                case .calories:
                    CanopyGoalAmount(
                        title: isLosing ? "Daily deficit" : "Daily surplus",
                        unit: isLosing ? "calorie deficit" : "calorie surplus",
                        value: Binding(get: { calories.rounded() }, set: { calories = $0 }),
                        range: 1...max(most.rounded(), 1), step: 50, onPreview: show
                    )
                }
            }
            .id(unit)
            swap
        }
    }

    private var swap: some View {
        let shown = preview ?? calories
        let text = unit == .pounds
            ? "\(Int(shown.rounded()).formatted()) cal daily \(isLosing ? "deficit" : "surplus")"
            : "\(WeightPace.pounds(forCalories: shown).formatted(.number.precision(.fractionLength(0...1)))) lb a week"
        return Button {
            CanopyKeyboard.hide()
            Haptics.selection()
            withAnimation(.snappy) { unit = unit == .pounds ? .calories : .pounds }
        } label: {
            HStack(spacing: 8) {
                Text(text)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: shown))
                Image(systemName: "arrow.up.arrow.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Canopy.accent)
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Canopy.ink)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .accessibilityHint(unit == .pounds ? "Sets calories a day instead" : "Sets pounds a week instead")
    }

    private func show(_ calories: Double?) {
        preview = calories
        onPreview(calories)
    }

    /// Whole calories aren't exact pounds, so 464 would read as 0.9994.
    private static func pounds(_ calories: Double) -> Double { (WeightPace.pounds(forCalories: calories) * 100).rounded() / 100 }
}

/// A choice with a check, and room for a picture under its words.
struct CanopyChoiceCard<Picture: View>: View {
    let title: String
    var detail: String?
    var symbol: String?
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder var picture: Picture

    var body: some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: detail == nil ? .center : .top, spacing: 12) {
                    if let symbol {
                        Image(systemName: symbol)
                            .foregroundStyle(Canopy.accent)
                            .frame(width: 24)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.body.weight(.semibold)).foregroundStyle(Canopy.ink)
                        if let detail {
                            Text(detail).font(.subheadline).foregroundStyle(Canopy.secondary)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? AnyShapeStyle(Canopy.accent) : AnyShapeStyle(.tertiary))
                        .accessibilityHidden(true)
                }
                picture
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? AnyShapeStyle(Canopy.accent.opacity(0.14)) : AnyShapeStyle(Canopy.fill), in: .rect(cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(Canopy.accent, lineWidth: 2)
                    .opacity(isSelected ? 1 : 0)
            }
            .contentShape(.rect(cornerRadius: 20))
        }
        .canopyTap(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Steps from Apple Health, which a goal that follows activity needs.
struct CanopyStepAccess {
    static let howToTurnOn = "Turn on steps in the Health app to use this."

    /// Nil until looked for. Health never says that reading was declined, only whether anything comes through.
    var hasSteps: Bool?
    var isAsking = false
    /// Asked for, and none came through.
    var isMissing = false
}

extension CanopyChoiceCard where Picture == EmptyView {
    init(title: String, detail: String? = nil, symbol: String? = nil, isSelected: Bool, action: @escaping () -> Void) {
        self.init(title: title, detail: detail, symbol: symbol, isSelected: isSelected, action: action) { EmptyView() }
    }
}

/// A week of goals: taller on active days, or level.
struct CanopyWeekOfGoals: View {
    let followsActivity: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let active: [CGFloat] = [0.40, 0.48, 0.92, 0.43, 0.76, 0.48, 1]
    private static let days = ["M", "T", "W", "T", "F", "S", "S"]

    var body: some View {
        // The words say the same, and need the room when they are large.
        if !typeSize.isAccessibilitySize {
            HStack(alignment: .bottom, spacing: 12) {
                ForEach(0..<7, id: \.self) { day in
                    let height = followsActivity ? Self.active[day] : 0.62
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 7)
                            .fill(Canopy.accent.opacity(followsActivity && height < 0.6 ? 0.4 : 0.8))
                            .frame(height: 42 * height)
                        Text(Self.days[day]).font(.caption2).foregroundStyle(Canopy.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// How active someone usually is, which a goal that stays the same starts from.
struct CanopyUsualActivityRow: View {
    @Binding var level: TDEEActivityLevel
    var isFromHealth = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        CanopyStackingRow {
            VStack(alignment: .leading, spacing: 2) {
                Text("Usual activity").foregroundStyle(Canopy.ink)
                if isFromHealth { Text("From Apple Health").font(.footnote).foregroundStyle(Canopy.secondary) }
            }
            .accessibilityHidden(true)
            CanopyRowSpacer()
            Picker("Usual activity", selection: $level) {
                ForEach(TDEEActivityLevel.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            // The menu otherwise takes less width than its longest choices need, and wraps them.
            .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .background(Canopy.fill, in: .rect(cornerRadius: 16))
    }
}

struct CanopyWeighInNote: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "scalemass").foregroundStyle(Canopy.accent).accessibilityHidden(true)
            Text("Log your food and weigh in 3 times a week to make this more accurate.")
                .foregroundStyle(Canopy.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}
