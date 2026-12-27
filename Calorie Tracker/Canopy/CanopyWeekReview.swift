import SwiftUI

/// The last seven finished days, and what stood out in them.
struct CanopyWeek {
    struct Note: Identifiable, Equatable {
        enum Kind { case weekend, protein }
        let kind: Kind
        let title: String
        let detail: String
        var id: Kind { kind }
    }

    let days: [ContentView.CalorieGraphPoint]
    let goalType: ContentView.GoalType
    /// Daily averages over the days with food logged. Nil when there are none.
    let net: Int?
    let protein: Int?
    let notes: [Note]

    private var logged: [ContentView.CalorieGraphPoint] { days.filter { $0.calories > 0 } }
    var loggedCount: Int { logged.count }
    /// A surplus is a number to reach; the others are one to stay under.
    var reached: Int { logged.count { goalType == .surplus ? $0.calories >= $0.goal : $0.calories <= $0.goal } }

    var reachedText: String {
        "\(loggedCount < days.count ? "logged days" : "days") \(goalType == .surplus ? "you reached your goal" : "at or under your goal")"
    }

    /// - Parameter proteinGoal: Nil when protein isn't tracked.
    init(
        days: [ContentView.CalorieGraphPoint],
        goalType: ContentView.GoalType,
        proteinByDay: [String: Int],
        proteinGoal: Int?,
        calendar: Calendar
    ) {
        self.days = days
        self.goalType = goalType
        let logged = days.filter { $0.calories > 0 }
        func average(_ total: Int) -> Int { Int((Double(total) / Double(logged.count)).rounded()) }
        // Eaten and burned are averaged on their own, like on Progress, so both pages show the same number.
        net = logged.isEmpty ? nil
            : logged.reduce(0) { $0 + $1.calories } / logged.count - logged.reduce(0) { $0 + $1.burned } / logged.count
        protein = logged.isEmpty || proteinGoal == nil ? nil : average(logged.reduce(0) { $0 + (proteinByDay[$1.dayIdentifier] ?? 0) })

        var notes: [Note] = []
        let weekend = logged.filter { [1, 7].contains(calendar.component(.weekday, from: $0.date)) }
        let weekdayCount = logged.count - weekend.count
        let over = weekend.reduce(0) { $0 + $1.calories - $1.goal }
        let under = logged.reduce(0) { $0 + $1.goal - $1.calories } + over
        if goalType != .surplus, weekdayCount >= 3, over >= 200, under > 0 {
            notes.append(Note(
                kind: .weekend,
                title: over >= under ? "The weekend undid the weekdays" : "The weekend went over your goal",
                detail: "You were \(under.formatted()) under on weekdays and \(over.formatted()) over on the weekend."
            ))
        }
        // One light day says little about a week.
        if let protein, let proteinGoal, logged.count >= 3, proteinGoal - protein >= max(5, proteinGoal / 20) {
            notes.append(Note(
                kind: .protein,
                title: "Protein was \(proteinGoal - protein) g short a day",
                detail: "You averaged \(protein) g of your \(proteinGoal) g goal."
            ))
        }
        self.notes = notes
    }

    /// The foods that bring the most protein for their calories, in amounts that bring a real share of it.
    static func proteinFoods(_ foods: [CanopyFood], limit: Int = 20) -> [CanopyPortion] {
        var seen = Set<String>()
        return foods
            .filter { !CanopyFoodSuggestions.isPlaceholder($0.name.lowercased()) && seen.insert($0.name.lowercased()).inserted }
            .map { CanopyPortion($0) }
            .filter { ($0.nutrients["g_protein"] ?? 0) >= 10 && $0.calories > 0 && share($0) >= 0.2 }
            .enumerated()
            .sorted { (share($1.element), $0.offset) < (share($0.element), $1.offset) }
            .prefix(limit)
            .map(\.element)
    }

    /// The part of its calories that is protein.
    private static func share(_ portion: CanopyPortion) -> Double {
        Double(portion.nutrients["g_protein"] ?? 0) * 4 / Double(max(portion.calories, 1))
    }
}

struct CanopyWeekReview: View {
    let week: CanopyWeek
    let bars: [CanopyProgressBar]
    let weightChange: Double?
    /// False where weekends can't have their own goal, or already do.
    let canSetWeekendGoal: Bool
    let foods: () -> [CanopyFood]
    let weekendGoal: () -> AnyView
    let writeUp: (() -> AnyView)?

    private enum Sheet: Identifiable {
        case weekendGoal, proteinFoods
        var id: Self { self }
    }

    @State private var selected: String?
    @State private var sheet: Sheet?
    @State private var asking: CanopyAILock?

    private var headline: (number: String, words: String) {
        guard let bar = bars.first(where: { $0.id == selected }) else {
            return week.loggedCount == 0 ? ("--", "No food logged this week") : ("\(week.reached) of \(week.loggedCount)", week.reachedText)
        }
        let day = bar.date.formatted(.dateTime.weekday(.wide))
        guard bar.calories > 0 else { return ("--", "Nothing logged on \(day)") }
        let gap = bar.calories - bar.goal
        return gap == 0 ? (bar.calories.formatted(), "right at goal on \(day)") : (abs(gap).formatted(), "\(gap > 0 ? "over" : "under") goal on \(day)")
    }

    private var dates: String? {
        guard let first = week.days.first?.date, let last = week.days.last?.date, first < last else { return nil }
        return (first..<last).formatted(.interval.month(.abbreviated).day())
    }

    var body: some View {
        let headline = headline
        CanopyScreen(title: "Week in review", subtitle: dates) {
            VStack(spacing: 20) {
                VStack(spacing: 2) {
                    Text(headline.number)
                        .canopyBigNumber(46)
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                    Text(headline.words)
                        .canopyCentered()
                        .foregroundStyle(Canopy.headSecondary)
                }
                .accessibilityElement(children: .combine)
                CanopyProgressChart(bars: bars, range: .sevenDays, hint: "Shows how far it was from goal", selected: selected) { day in
                    withAnimation(.snappy) { selected = selected == day ? nil : day }
                }
            }
        } rows: {
            CanopyStackingRow(alignment: .top, stackedSpacing: 14) {
                figure((week.net ?? 0) > 0 ? "Surplus a day" : "Deficit a day", week.net.map { abs($0).formatted() })
                if let weightChange { figure("Weight", "\(CanopyWeightTrend.signed(weightChange)) lb") }
                if let protein = week.protein { figure("Protein a day", "\(protein) g") }
            }
            .canopyFirstRow()
            if !week.notes.isEmpty {
                CanopySectionTitle(title: "Worth noticing")
                ForEach(week.notes, content: note)
            }
            if let writeUp {
                Group {
                    if CanopyAIAccess.shared.isLocked {
                        Button { asking = .writeUp } label: {
                            HStack {
                                CanopyRow("Full write-up", symbol: "sparkles")
                                CanopyAIStatus()
                            }
                            .contentShape(.rect)
                        }
                        .canopyTap(.plain)
                    } else {
                        NavigationLink { writeUp() } label: {
                            HStack {
                                CanopyRow("Full write-up", symbol: "sparkles")
                                CanopyAIStatus()
                            }
                        }
                    }
                }
                .padding(.top, 8)
            }
        }
        .canopySubscribeSheet($asking)
        .canopySheet(item: $sheet) { sheet in
            switch sheet {
            case .weekendGoal: weekendGoal()
            case .proteinFoods: CanopyProteinFoods(portions: CanopyWeek.proteinFoods(foods()))
            }
        }
    }

    private func figure(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value ?? "--")
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Canopy.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.footnote)
                .foregroundStyle(Canopy.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func note(_ note: CanopyWeek.Note) -> some View {
        HStack(alignment: .top, spacing: 12) {
            CanopySymbol(name: note.kind == .weekend ? "calendar" : "bolt")
                .frame(width: 38, height: 38)
                .background(Canopy.fill, in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(note.title).font(.body.weight(.medium)).foregroundStyle(Canopy.ink)
                Text(note.detail).font(.subheadline).foregroundStyle(Canopy.secondary)
                switch note.kind {
                case .weekend: if canSetWeekendGoal { action("Set a weekend goal", opens: .weekendGoal) }
                case .protein: action("See your high-protein foods", opens: .proteinFoods)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func action(_ title: String, opens target: Sheet) -> some View {
        Button { sheet = target } label: {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Canopy.accent)
                .frame(minHeight: 36)
                .contentShape(.rect)
        }
        .canopyTap(.plain)
    }
}

/// The person's own foods with the most protein for their calories.
private struct CanopyProteinFoods: View {
    let portions: [CanopyPortion]

    var body: some View {
        CanopySheet(closesWithDone: true) {
            List {
                if portions.isEmpty {
                    Text("Foods you log with plenty of protein show up here.")
                        .font(.subheadline)
                        .foregroundStyle(Canopy.secondary)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                ForEach(portions) { portion in
                    CanopyRow(
                        title: portion.food.name,
                        subtitle: "\(CanopyUnit(portion.food.servingUnit).text(portion.amount)), \(portion.calories.formatted()) cal",
                        value: "\(portion.nutrients["g_protein"] ?? 0) g"
                    )
                    .accessibilityElement(children: .combine)
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(Canopy.line)
                    .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20))
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .navigationTitle("High in protein")
            .navigationBarTitleDisplayMode(.inline)
        }
        .canopyDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
