import SwiftUI

/// Take a break: eat what you burn until a chosen day, then go back to the usual goal.
struct CanopyBreakPage: View {
    /// The break being taken, if there is one.
    let plan: BreakPlan?
    /// Today's goal on a break. Nil until Health has been read.
    let goal: Int?
    /// Whether that goal is exactly what is burned, with nothing saved up.
    let isBurn: Bool
    let today: String
    /// The usual goal on a day, such as "400 below burned".
    let usualGoal: (String) -> String
    let onSave: (BreakPlan?) -> Void

    @State private var lastDay: Date
    @Environment(\.dismiss) private var dismiss

    init(
        plan: BreakPlan?, goal: Int?, isBurn: Bool, today: String,
        usualGoal: @escaping (String) -> String, onSave: @escaping (BreakPlan?) -> Void
    ) {
        self.plan = plan
        self.goal = goal
        self.isBurn = isBurn
        self.today = today
        self.usualGoal = usualGoal
        self.onSave = onSave
        let start = CalorieModelEngine.date(fromDayIdentifier: today) ?? Date()
        let week = CalorieModelEngine.calendar.date(byAdding: .day, value: 6, to: start) ?? start
        _lastDay = State(initialValue: plan.flatMap { CalorieModelEngine.date(fromDayIdentifier: $0.lastDay) } ?? week)
    }

    private var chosen: String { CalorieModelEngine.dayIdentifier(for: lastDay) }
    private var hasChanges: Bool { plan?.lastDay != chosen }
    private var firstDate: Date { CalorieModelEngine.date(fromDayIdentifier: today) ?? Date() }

    var body: some View {
        CanopyScreen(title: "Take a break") {
            VStack(spacing: 2) {
                Text(goal?.formatted() ?? "--")
                    .canopyBigNumber(60)
                    .monospacedDigit()
                    .foregroundStyle(.white)
                Text(isBurn ? "calories today, what you burn" : "calories today")
                    .foregroundStyle(Canopy.headSecondary)
                    .multilineTextAlignment(.center)
            }
            .accessibilityElement(children: .combine)
        } rows: {
            CanopySectionTitle(title: "Last day")
            DatePicker("Last day", selection: $lastDay, in: firstDate..., displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(Canopy.accent)
                .environment(\.calendar, CalorieModelEngine.calendar)
                .environment(\.timeZone, CalorieModelEngine.calendar.timeZone)
                .sensoryFeedback(.selection, trigger: chosen)
                .listRowSeparator(.hidden)
            if let next = CalorieModelEngine.dayIdentifier(after: chosen) {
                CanopyRow(title: "From \(Self.day(next, weekday: true))", value: usualGoal(next))
                    .frame(minHeight: 30)
            }
            if let plan {
                Button("End break now", role: .destructive) {
                    onSave(plan.ended(on: today))
                    Haptics.removal()
                    dismiss()
                }
                .buttonStyle(.borderless)
                .tint(.red)
                .foregroundStyle(.red)
                .frame(minHeight: 30)
            }
        }
        .safeAreaBar(edge: .bottom) {
            if hasChanges {
                CanopyMainButton(title: "Take a break until \(Self.day(chosen))") {
                    onSave(BreakPlan(until: chosen, from: today, changing: plan))
                    Haptics.notification(.success)
                    dismiss()
                }
            }
        }
    }

    /// "Jan 2" or "Sat, Jan 2".
    static func day(_ identifier: String, weekday: Bool = false) -> String {
        guard let date = CalorieModelEngine.date(fromDayIdentifier: identifier) else { return "" }
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        if weekday { style = style.weekday(.abbreviated) }
        style.timeZone = CalorieModelEngine.calendar.timeZone
        return date.formatted(style)
    }
}
