import SwiftUI

extension NutrientDefinition {
    private static let limits: Set<String> = [
        "g_fat", "g_saturated_fat", "g_trans_fat", "g_sugar", "g_added_sugar", "mg_sodium", "mg_cholesterol",
    ]

    /// The goal is a most, not something to reach. Going over any other nutrient is fine.
    var isLimit: Bool { Self.limits.contains(key) }

    func isOver(_ total: Int, goal: Int) -> Bool { isLimit && total > goal }
}

/// One nutrient over a range: its daily average, and a bar for each day, week or month.
struct CanopyNutrientTrend: Identifiable {
    struct Bar: Identifiable, Equatable {
        let id: String
        let date: Date
        /// The average of its days with food logged. Nil when there are none.
        let amount: Int?
        /// The goal at the time.
        let goal: Int
    }

    let nutrient: NutrientDefinition
    /// The latest goal in the range.
    let goal: Int
    let range: ContentView.NetHistoryRange
    let span: CanopyProgressBar.Span
    let average: Int
    let bars: [Bar]

    var id: String { nutrient.key }

    var isLimit: Bool { nutrient.isLimit }

    /// Such as "Reached on 4 of 7 days".
    var summary: String {
        let amounts = bars.filter { $0.amount != nil }
        let met = amounts.count { isLimit ? $0.amount ?? 0 <= $0.goal : $0.amount ?? 0 >= $0.goal }
        let unit = switch span { case .day: "day"; case .week: "week"; case .month: "month" }
        return "\(isLimit ? "Within goal" : "Reached") \(span == .day ? "on" : "in") \(met) of \(amounts.count) \(unit)\(amounts.count == 1 ? "" : "s")"
    }

    /// Empty when no food was logged in the range.
    static func trends(
        for nutrients: [NutrientDefinition],
        days: [ContentView.CalorieGraphPoint],
        range: ContentView.NetHistoryRange,
        calendar: Calendar,
        goal: (_ nutrient: String, _ day: String) -> Int,
        totals: (String) -> [String: Int]
    ) -> [CanopyNutrientTrend] {
        let logged = days.filter { $0.calories > 0 }
        guard !nutrients.isEmpty, !logged.isEmpty else { return [] }
        let eaten = Dictionary(logged.map { ($0.dayIdentifier, totals($0.dayIdentifier)) }) { first, _ in first }
        let shown = CanopyProgressBar.shown(days, in: range)
        let groups = CanopyProgressBar.groups(shown.points, by: shown.span, calendar: calendar)

        return nutrients.map { nutrient in
            func average(_ days: [ContentView.CalorieGraphPoint]) -> Int? {
                let amounts = days.compactMap { eaten[$0.dayIdentifier].map { $0[nutrient.key] ?? 0 } }
                return amounts.isEmpty ? nil : Int((Double(amounts.reduce(0, +)) / Double(amounts.count)).rounded())
            }
            func averageGoal(_ days: [ContentView.CalorieGraphPoint]) -> Int {
                // Compared with the same days the average is of.
                let logged = days.filter { eaten[$0.dayIdentifier] != nil }
                let goals = (logged.isEmpty ? days : logged).map { goal(nutrient.key, $0.dayIdentifier) }
                return Int((Double(goals.reduce(0, +)) / Double(max(goals.count, 1))).rounded())
            }
            return CanopyNutrientTrend(
                nutrient: nutrient,
                goal: goal(nutrient.key, days.map(\.dayIdentifier).max() ?? ""),
                range: range,
                span: shown.span,
                average: average(logged) ?? 0,
                bars: groups.compactMap { group in
                    group.first.map { Bar(id: $0.dayIdentifier, date: $0.date, amount: average(group), goal: averageGoal(group)) }
                }
            )
        }
    }
}

/// A nutrient on Progress. Tapping it opens a closer look.
struct CanopyNutrientTrendRow: View {
    let trend: CanopyNutrientTrend

    @State private var isOpen = false
    @State private var sheetHeight: CGFloat = 340
    @Environment(\.canopyFaint) private var faint
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button { isOpen = true } label: {
            HStack(spacing: 12) {
                CanopyStackingRow(spacing: 12, stackedSpacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(trend.nutrient.name)
                            .font(.body.weight(.medium))
                            .foregroundStyle(Canopy.ink)
                        Text("\(trend.average.formatted()) of \(trend.goal.formatted()) \(trend.nutrient.unit)")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(Canopy.secondary)
                    }
                    CanopyRowSpacer(minLength: 8)
                    CanopyNutrientBars(trend: trend, height: 36, spacing: isWeek ? 4 : trend.bars.count > 25 ? 1 : 2)
                        .frame(width: 112)
                }
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(faint)
            }
            .contentShape(.rect)
        }
        .canopyTap(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(trend.nutrient.name)
        .accessibilityValue("\(trend.average) of \(trend.goal) \(trend.nutrient.unit) a day")
        .accessibilityAction { isOpen = true }
        .sheet(isPresented: $isOpen) {
            Group {
                if typeSize.isAccessibilitySize {
                    ScrollView { detail }.presentationDetents([.large])
                } else {
                    detail
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { sheetHeight = $0 }
                        .presentationDetents([.height(sheetHeight)])
                }
            }
            .presentationDragIndicator(.visible)
            .canopyShortSheet()
        }
    }

    private var isWeek: Bool { trend.range == .sevenDays }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(trend.nutrient.name)
                .font(.headline)
                .foregroundStyle(Canopy.ink)
                .accessibilityAddTraits(.isHeader)
            CanopyStackingRow(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(trend.average.formatted()) \(trend.nutrient.unit)")
                    .canopyBigNumber(40)
                    .foregroundStyle(Canopy.ink)
                Text("a day, goal \(trend.goal.formatted()) \(trend.nutrient.unit)").foregroundStyle(Canopy.secondary)
            }
            .monospacedDigit()
            .padding(.top, 6)
            .padding(.bottom, 20)
            .accessibilityElement(children: .combine)
            CanopyNutrientBars(trend: trend, height: 130, spacing: spacing).accessibilityHidden(true)
            labels
                .font(.footnote)
                .foregroundStyle(Canopy.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .padding(.top, 8)
                .accessibilityHidden(true)
            Text(trend.summary)
                .fontWeight(.medium)
                .foregroundStyle(Canopy.ink)
                .padding(.top, 20)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 28)
        .padding(.bottom, 16)
    }

    private var spacing: CGFloat { isWeek ? 12 : trend.bars.count > 25 ? 3 : 5 }

    @ViewBuilder
    private var labels: some View {
        if isWeek {
            HStack(spacing: spacing) {
                ForEach(trend.bars) { bar in
                    Text(bar.date.formatted(.dateTime.weekday(typeSize.isAccessibilitySize ? .narrow : .abbreviated)))
                        .frame(maxWidth: .infinity)
                }
            }
        } else {
            CanopyRangeEnds(span: trend.span, first: trend.bars.first?.date, last: trend.bars.last?.date, note: note)
        }
    }

    private var note: String? {
        switch trend.span {
        case .day: nil
        case .week: "Each bar is a week"
        case .month: "Each bar is a month"
        }
    }
}

/// Bars with a line across at the goal, which steps where the goal changed.
private struct CanopyNutrientBars: View {
    let trend: CanopyNutrientTrend
    let height: CGFloat
    let spacing: CGFloat

    var body: some View {
        let top = Double(max(trend.bars.compactMap(\.amount).max() ?? 0, trend.bars.map(\.goal).max() ?? trend.goal, 1)) * 1.06
        let isLevel = trend.bars.allSatisfy { $0.goal == trend.goal }
        let radius = min(height / 20, 5)
        HStack(alignment: .bottom, spacing: spacing) {
            ForEach(trend.bars) { bar in
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(bar.amount == nil ? Canopy.fill : Canopy.nutrient(trend.nutrient.key))
                    .frame(height: max(height * Double(bar.amount ?? 0) / top, 2))
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: height, alignment: .bottom)
        .overlay(alignment: .bottom) {
            if isLevel {
                goalLine(trend.goal, top: top)
            } else {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(trend.bars) { goalLine($0.goal, top: top) }
                }
                // Each piece reaches halfway to the next bar.
                .padding(.horizontal, -spacing / 2)
            }
        }
    }
    private func goalLine(_ goal: Int, top: Double) -> some View {
        Rectangle()
            .fill(Canopy.secondary)
            .frame(height: 1)
            .offset(y: -height * Double(goal) / top)
    }
}
