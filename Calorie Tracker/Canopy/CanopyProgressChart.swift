import SwiftUI

/// How a day went, in the same colours as the arc on Today.
enum CanopyLevel: CaseIterable {
    case inGoal, overGoal, overBurned

    init(eaten: Int, goal: Int, burned: Int, goalType: ContentView.GoalType) {
        let split = CanopyArcSplit(eaten: eaten, goal: goal, burned: burned, goalType: goalType)
        self = split.isWellOver ? .overBurned : split.isOverGoal ? .overGoal : .inGoal
    }

    var color: Color {
        switch self {
        case .inGoal: Canopy.arc
        case .overGoal: Canopy.arcOverGoal
        case .overBurned: Canopy.arcWellOver
        }
    }

    var title: String {
        switch self {
        case .inGoal: "In goal"
        case .overGoal: "Over goal"
        case .overBurned: "Over burned"
        }
    }
}

/// One bar on Progress: a day, or the daily average of a week or month.
struct CanopyProgressBar: Identifiable, Equatable {
    enum Span { case day, week, month }

    let id: String
    let date: Date
    let calories: Int
    let goal: Int
    let burned: Int
    let level: CanopyLevel

    /// The days a range has to show, and what each bar stands for. Ranges over a month start at the first day with
    /// food logged instead of leaving room for the time before it, and use shorter bars until there is enough to fill them.
    static func shown(
        _ points: [ContentView.CalorieGraphPoint],
        in range: ContentView.NetHistoryRange
    ) -> (points: [ContentView.CalorieGraphPoint], span: Span) {
        guard range.barSpan != .day, let first = points.firstIndex(where: { $0.calories > 0 }) else { return (points, range.barSpan) }
        let days = Array(points[first...])
        let span: Span = days.count <= ContentView.NetHistoryRange.thirtyDays.dayCount ? .day
            : days.count <= ContentView.NetHistoryRange.sixMonths.dayCount ? .week : range.barSpan
        return (days, span)
    }

    /// The days behind each bar.
    static func groups(
        _ points: [ContentView.CalorieGraphPoint],
        by span: Span,
        calendar: Calendar
    ) -> [[ContentView.CalorieGraphPoint]] {
        switch span {
        case .day:
            return points.map { [$0] }
        case .week:
            // Counted back from the latest day, so the last bar is always a full week.
            let extra = points.count % 7
            return (extra > 0 ? [Array(points.prefix(extra))] : [])
                + stride(from: extra, to: points.count, by: 7).map { Array(points[$0..<$0 + 7]) }
        case .month:
            return points.reduce(into: []) { groups, point in
                if let last = groups.last?.last, calendar.isDate(last.date, equalTo: point.date, toGranularity: .month) {
                    groups[groups.count - 1].append(point)
                } else {
                    groups.append([point])
                }
            }
        }
    }

    /// Averages only the days with food logged, so a missed day doesn't look like eating less.
    static func bars(
        _ points: [ContentView.CalorieGraphPoint],
        by span: Span,
        calendar: Calendar,
        goalType: (String) -> ContentView.GoalType
    ) -> [CanopyProgressBar] {
        groups(points, by: span, calendar: calendar).compactMap { group in
            guard let first = group.first, let last = group.last else { return nil }
            let logged = group.filter { $0.calories > 0 }
            let counted = logged.isEmpty ? group : logged
            func average(_ value: (ContentView.CalorieGraphPoint) -> Int) -> Int {
                Int((Double(counted.reduce(0) { $0 + value($1) }) / Double(counted.count)).rounded())
            }
            let calories = average(\.calories), goal = average(\.goal), burned = average(\.burned)
            return CanopyProgressBar(
                id: first.dayIdentifier, date: first.date, calories: calories, goal: goal, burned: burned,
                level: CanopyLevel(eaten: calories, goal: goal, burned: burned, goalType: goalType(last.dayIdentifier))
            )
        }
    }
}

extension ContentView.NetHistoryRange {
    /// The ranges Progress offers. Sixty days sits too close to thirty to earn a place.
    static let onProgress: [Self] = [.sevenDays, .thirtyDays, .sixMonths, .oneYear, .twoYears]

    var shortTitle: String {
        switch self {
        case .sevenDays: "Week"
        case .thirtyDays: "30 D"
        case .sixtyDays: "60 D"
        case .sixMonths: "6 M"
        case .oneYear: "1 Y"
        case .twoYears: "2 Y"
        }
    }

    /// Ends a sentence such as "down 2 lb…".
    var phrase: String {
        switch self {
        case .sevenDays: "in 7 days"
        case .thirtyDays: "in 30 days"
        case .sixtyDays: "in 60 days"
        case .sixMonths: "in 6 months"
        case .oneYear: "in a year"
        case .twoYears: "in 2 years"
        }
    }

    var barSpan: CanopyProgressBar.Span {
        switch self {
        case .sevenDays, .thirtyDays, .sixtyDays: .day
        case .sixMonths: .week
        case .oneYear, .twoYears: .month
        }
    }
}

/// Calories over time, each bar with a mark at its own goal, or one line when the goal is the same throughout.
struct CanopyProgressChart: View {
    let bars: [CanopyProgressBar]
    let range: ContentView.NetHistoryRange
    var span = CanopyProgressBar.Span.day
    var hint = "Opens the day summary"
    /// The day whose bar stands out from the rest.
    var selected: String?
    /// Opens a day from its bar in a week. Longer ranges have bars too thin to tap.
    let onOpenDay: (String) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.canopyPad) private var pad

    static let usualHeight: CGFloat = 116
    private var height: CGFloat { pad?.chartHeight ?? Self.usualHeight }
    private var isWeek: Bool { range == .sevenDays }
    /// Every bar has the same goal, as a fixed goal does, so one line goes across them all.
    private var isLevel: Bool { bars.count > 1 && bars.allSatisfy { $0.goal == bars[0].goal } }
    private var spacing: CGFloat { isWeek ? (height > Self.usualHeight ? 18 : 12) : bars.count > 25 ? 3 : 5 }

    var body: some View {
        let top = Double(max(bars.map { max($0.calories, $0.goal) }.max() ?? 1, 1)) * 1.05
        VStack(spacing: 8) {
            if isWeek {
                HStack(alignment: .bottom, spacing: spacing) {
                    ForEach(bars) { bar in
                        Button { onOpenDay(bar.id) } label: { column(bar, top: top).contentShape(.rect) }
                            .canopyTap(.plain)
                            .accessibilityLabel(bar.date.formatted(.dateTime.weekday(.wide)))
                            .accessibilityValue("\(bar.calories) calories, goal \(bar.goal), \(bar.level.title.lowercased())")
                            .accessibilityHint(hint)
                            .accessibilityAddTraits(bar.id == selected ? .isSelected : [])
                            .opacity(selected == nil || bar.id == selected ? 1 : 0.4)
                    }
                }
                .overlay(alignment: .bottom) { levelGoal(top: top) }
                HStack(spacing: spacing) {
                    ForEach(bars) { bar in
                        Text(bar.date.formatted(.dateTime.weekday(typeSize.isAccessibilitySize ? .narrow : .abbreviated)))
                            .foregroundStyle(Canopy.headSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity)
                    }
                }
                .font(.footnote)
                .accessibilityHidden(true)
            } else {
                HStack(alignment: .bottom, spacing: spacing) {
                    ForEach(bars) { column($0, top: top) }
                }
                .overlay(alignment: .bottom) { levelGoal(top: top) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Calories over \(range.title.lowercased())")
                .accessibilityValue(summary)
                CanopyRangeEnds(span: span, first: bars.first?.date, last: bars.last?.date, note: note)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                    .font(.footnote)
                    .foregroundStyle(Canopy.headSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            key
        }
    }

    private func column(_ bar: CanopyProgressBar, top: Double) -> some View {
        let radius: CGFloat = isWeek ? 7 : 2
        return UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius / 2, bottomTrailingRadius: radius / 2, topTrailingRadius: radius)
            .fill(bar.calories > 0 ? bar.level.color : Canopy.headTrack)
            .frame(height: max(height * Double(bar.calories) / top, 4))
            .frame(maxWidth: .infinity, minHeight: height, alignment: .bottom)
            .overlay(alignment: .bottom) { if !isLevel { goalMark(bar.goal, top: top) } }
    }

    @ViewBuilder
    private func levelGoal(top: Double) -> some View {
        if isLevel { goalMark(bars[0].goal, top: top).allowsHitTesting(false).accessibilityHidden(true) }
    }

    private func goalMark(_ goal: Int, top: Double) -> some View {
        Capsule()
            .fill(.white)
            .frame(height: 2)
            .padding(.horizontal, isWeek ? -3 : 0)
            // An outline keeps the mark visible where it crosses a light bar.
            .background { Capsule().fill(Canopy.head).padding(isWeek ? -1.5 : -1) }
            .offset(y: -height * Double(goal) / top)
    }

    private var key: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { keyItems }
            VStack(alignment: .leading, spacing: 4) { keyItems }
        }
        .font(.caption)
        // It explains the colors, so it shouldn't push the page out of view.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .foregroundStyle(Canopy.headSecondary)
        .padding(.top, 8)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var keyItems: some View {
        ForEach(CanopyLevel.allCases, id: \.self) { level in
            HStack(spacing: 5) {
                Circle().fill(level.color).frame(width: 8, height: 8)
                Text(level.title).fixedSize()
            }
        }
        HStack(spacing: 5) {
            Capsule().fill(.white).frame(width: 14, height: 2)
            Text("Goal").fixedSize()
        }
    }

    private var note: String? {
        switch span {
        case .day: nil
        case .week: "Each bar is a week"
        case .month: "Each bar is a month"
        }
    }

    private var summary: String {
        let logged = bars.filter { $0.calories > 0 }
        guard !logged.isEmpty else { return "No food logged" }
        let unit = switch span { case .day: "days"; case .week: "weeks"; case .month: "months" }
        return "\(logged.count { $0.level == .inGoal }) of \(logged.count) \(unit) in goal"
    }
}
