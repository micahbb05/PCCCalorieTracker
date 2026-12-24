import SwiftUI

/// Save up for a day: a little less until then, and all of it on the day.
struct CanopySaveUpPage: View {
    /// The plan being followed, if there is one.
    let plan: SaveUpPlan?
    /// Today's goal without any saving. Nil until Health has been read.
    let plainGoal: Int?
    let today: String
    let onSave: (SaveUpPlan?) -> Void

    @State private var day: String
    @State private var amount: Int
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss

    init(plan: SaveUpPlan?, plainGoal: Int?, today: String, onSave: @escaping (SaveUpPlan?) -> Void) {
        self.plan = plan
        self.plainGoal = plainGoal
        self.today = today
        self.onSave = onSave
        let day = plan?.day ?? Self.choices(from: today).last ?? today
        _day = State(initialValue: day)
        _amount = State(initialValue: plan?.total ?? min(500, SaveUpPlan.range(for: day, from: today).upperBound))
    }

    private static func choices(from today: String) -> [String] {
        var days: [String] = []
        while days.count < SaveUpPlan.furthestDay, let next = CalorieModelEngine.dayIdentifier(after: days.last ?? today) {
            days.append(next)
        }
        return days
    }

    /// The day itself has come, so there is nothing left to choose.
    private var isTheDay: Bool { plan?.day == today }
    private var range: ClosedRange<Int> { SaveUpPlan.range(for: day, from: today, changing: plan) }
    private var hasChanges: Bool { plan.map { $0.day != day || $0.total != amount } ?? true }
    private var shown: SaveUpPlan {
        if let plan, !hasChanges { return plan }
        return SaveUpPlan(total: amount, for: day, from: today, changing: plan)
    }

    var body: some View {
        let shown = shown
        CanopyScreen(title: "Save up for a day") {
            header(shown)
        } rows: {
            if !isTheDay {
                CanopySectionTitle(title: "Day")
                dayChoices.listRowSeparator(.hidden)
                CanopySectionTitle(title: "Extra calories")
                stepper.listRowSeparator(.hidden)
            }
            goalRow(shown)
            if !isTheDay {
                CanopyRow(title: "\(name(day, .wide))'s goal", value: "+ \(amount.formatted())")
                    .frame(minHeight: 30)
            }
            if plan != nil {
                Button("Stop saving up", role: .destructive) {
                    onSave(nil)
                    Haptics.removal()
                    dismiss()
                }
                .buttonStyle(.borderless)
                .tint(.red)
                .foregroundStyle(.red)
                .frame(minHeight: 30)
            }
        }
        .animation(.snappy, value: shown)
        .safeAreaBar(edge: .bottom) {
            if hasChanges, !isTheDay {
                CanopyMainButton(title: "Save up \(amount.formatted()) for \(name(day, .wide))") {
                    onSave(shown)
                    Haptics.notification(.success)
                    dismiss()
                }
            }
        }
    }

    // MARK: - Header

    private func header(_ shown: SaveUpPlan) -> some View {
        let left = shown.saved.filter { $0.key >= today }
        let number = isTheDay ? shown.total : left.values.max() ?? 0
        return VStack(spacing: 20) {
            VStack(spacing: 2) {
                Text(number.formatted())
                    .canopyBigNumber(60)
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .contentTransition(.numericText(value: Double(number)))
                Text(caption(left))
                    .foregroundStyle(Canopy.headSecondary)
                    .multilineTextAlignment(.center)
            }
            .accessibilityElement(children: .combine)
            if !isTheDay {
                VStack(spacing: 8) {
                    bars(shown).frame(height: 100)
                    HStack {
                        Text("Today").fontWeight(.semibold).foregroundStyle(.white)
                        Spacer()
                        Text(name(shown.day, .abbreviated)).foregroundStyle(Canopy.headSecondary)
                    }
                    .font(.footnote)
                }
                .accessibilityHidden(true)
            }
        }
    }

    private func caption(_ left: [String: Int]) -> String {
        if isTheDay { return "more calories today, saved up" }
        guard let first = left.keys.min() else { return "nothing left to save" }
        if left.count == 1 { return first == today ? "fewer calories today" : "fewer calories on \(name(first, .wide))" }
        return "fewer calories a day for \(left.count) days" + (first == today ? "" : ", from \(name(first, .wide))")
    }

    /// A bar for each day until then. The day itself is the tall one.
    private func bars(_ shown: SaveUpPlan) -> some View {
        let days = SaveUpPlan.days(from: today, to: shown.day)
        return GeometryReader { proxy in
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(days, id: \.self) { day in
                    let share = Double(shown.saved[day] ?? 0) / Double(CalorieBalanceState.maximumDailyAdjustment)
                    bar.fill(share > 0 ? Canopy.arc.opacity(day == today ? 1 : 0.5) : Canopy.headTrack)
                        .frame(height: max(proxy.size.height * 0.5 * share, 4))
                }
                bar.fill(Canopy.arc)
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    private var bar: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 6, bottomLeadingRadius: 3, bottomTrailingRadius: 3, topTrailingRadius: 6, style: .continuous
        )
    }

    // MARK: - Rows

    @ViewBuilder
    private var dayChoices: some View {
        let choices = HStack(spacing: 6) { ForEach(Self.choices(from: today), id: \.self) { dayButton($0) } }
        if typeSize.isAccessibilitySize {
            ScrollView(.horizontal) { choices }.scrollIndicators(.hidden)
        } else {
            choices
        }
    }

    private func dayButton(_ choice: String) -> some View {
        let isOn = choice == day
        return Button {
            day = choice
            let range = SaveUpPlan.range(for: choice, from: today, changing: plan)
            amount = min(max(amount, range.lowerBound), range.upperBound)
        } label: {
            Text(name(choice, .abbreviated))
                .font(.subheadline.weight(isOn ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(isOn ? .white : Canopy.ink)
                .frame(minWidth: 40, maxWidth: .infinity, minHeight: 40)
                .background(isOn ? Canopy.button : Canopy.fill, in: .rect(cornerRadius: 12))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isOn)
        .accessibilityLabel(name(choice, .wide))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var stepper: some View {
        HStack(spacing: 12) {
            nudge("Less", "minus", to: amount - SaveUpPlan.step)
            Text(amount.formatted())
                .canopyBigNumber(42)
                .monospacedDigit()
                .foregroundStyle(Canopy.ink)
                .contentTransition(.numericText(value: Double(amount)))
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Extra calories")
                .accessibilityValue(amount.formatted())
            nudge("More", "plus", to: amount + SaveUpPlan.step)
        }
    }

    private func nudge(_ label: String, _ symbol: String, to new: Int) -> some View {
        Button {
            amount = min(max(new, range.lowerBound), range.upperBound)
            Haptics.selection()
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .buttonRepeatBehavior(.enabled)
        .disabled(label == "Less" ? amount <= range.lowerBound : amount >= range.upperBound)
        .accessibilityLabel("\(label), extra calories")
    }

    private func goalRow(_ shown: SaveUpPlan) -> some View {
        let change = shown.change(on: today)
        return CanopyStackingRow(spacing: 7) {
            Text("Today's goal").fontWeight(.medium).foregroundStyle(Canopy.ink)
            CanopyRowSpacer(minLength: 8)
            if let plainGoal, change != 0 {
                Text(plainGoal.formatted())
                    .strikethrough()
                    .foregroundStyle(Canopy.secondary)
                    .accessibilityLabel("Instead of \(plainGoal.formatted())")
            }
            Text(plainGoal.map { max($0 + change, 1).formatted() } ?? "--")
                .fontWeight(.semibold)
                .foregroundStyle(Canopy.ink)
                .contentTransition(.numericText())
        }
        .monospacedDigit()
        .frame(minHeight: 30)
        .accessibilityElement(children: .combine)
    }

    private func name(_ identifier: String, _ width: Date.FormatStyle.Symbol.Weekday) -> String {
        Self.weekday(identifier, width)
    }

    static func weekday(_ identifier: String, _ width: Date.FormatStyle.Symbol.Weekday) -> String {
        guard let date = CalorieModelEngine.date(fromDayIdentifier: identifier) else { return "" }
        var style = Date.FormatStyle.dateTime.weekday(width)
        style.timeZone = CalorieModelEngine.calendar.timeZone
        return date.formatted(style)
    }
}

/// The days of the week as circles to turn on and off.
struct CanopyWeekdayPicker: View {
    /// See `GoalDays`.
    @Binding var days: Int
    /// Called instead when the last day is turned off.
    let onNone: () -> Void

    private var calendar: Calendar { CalorieModelEngine.calendar }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(GoalDays.weekdays(calendar), id: \.self) { weekday in
                let isOn = GoalDays.contains(days, weekday)
                Button {
                    let new = GoalDays.toggled(days, weekday)
                    if new == 0 { onNone() } else { days = new }
                } label: {
                    Text(calendar.veryShortStandaloneWeekdaySymbols[weekday - 1])
                        .font(.subheadline.weight(.semibold))
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .foregroundStyle(isOn ? .white : Canopy.ink)
                        .frame(maxWidth: 40)
                        .frame(height: 40)
                        .background(isOn ? Canopy.button : Canopy.fill, in: .circle)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(calendar.standaloneWeekdaySymbols[weekday - 1])
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: days)
    }
}
