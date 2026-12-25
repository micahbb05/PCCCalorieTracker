import SwiftUI

/// Save up: a little less on the days around the ones picked, and all of it on those.
struct CanopySaveUpPage: View {
    /// The plan being followed, if there is one.
    let plan: SaveUpPlan?
    /// Today's goal without any saving. Nil until Health has been read.
    let plainGoal: Int?
    let today: String
    let onSave: (SaveUpPlan?) -> Void

    /// In order. Empty when every day has been turned off.
    @State private var days: [String]
    /// What each of them gets.
    @State private var amount: Int
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss

    init(plan: SaveUpPlan?, plainGoal: Int?, today: String, onSave: @escaping (SaveUpPlan?) -> Void) {
        self.plan = plan
        self.plainGoal = plainGoal
        self.today = today
        self.onSave = onSave
        let days = plan?.days ?? Self.choices(from: today).suffix(1)
        _days = State(initialValue: days)
        _amount = State(initialValue: plan?.each ?? min(500, SaveUpPlan.range(for: days, from: today).upperBound))
    }

    private static func choices(from today: String) -> [String] {
        Array(SaveUpPlan.identifiers(from: today, count: SaveUpPlan.furthestDay + 1).dropFirst())
    }

    /// The first day has come, so there is nothing left to choose.
    private var hasBegun: Bool { plan?.hasBegun(on: today) ?? false }
    private var range: ClosedRange<Int> { SaveUpPlan.range(for: days, from: today, changing: plan) }
    private var hasChanges: Bool { plan.map { $0.days != days || $0.each != amount } ?? true }
    private var shown: SaveUpPlan {
        if let plan, !hasChanges { return plan }
        return SaveUpPlan(each: amount, for: days, from: today, changing: plan)
    }

    var body: some View {
        let shown = shown
        CanopyScreen(title: "Save up") {
            header(shown)
        } rows: {
            if !hasBegun {
                CanopySectionTitle(title: "Days", detail: days.count > 1 ? "\(days.count) picked" : nil, isFirst: true)
                dayChoices.listRowSeparator(.hidden)
                CanopySectionTitle(title: "Extra calories", detail: days.count > 1 ? "each day, \((amount * days.count).formatted()) in all" : nil)
                stepper.listRowSeparator(.hidden)
            }
            goalRow(shown)
            let coming = days.filter { $0 > today }
            if !coming.isEmpty {
                CanopyRow(title: title(of: coming), value: "+ \(shown.each.formatted())" + (coming.count > 1 ? " each" : ""))
                    .frame(minHeight: 30)
            }
            afterRow(shown)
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
            if hasChanges, !hasBegun, !days.isEmpty {
                CanopyMainButton(title: "Save up \((amount * days.count).formatted()) for \(days.count == 1 ? name(days[0], .wide) : "\(days.count) days")") {
                    onSave(shown)
                    Haptics.notification(.success)
                    dismiss()
                }
            }
        }
    }

    // MARK: - Header

    private func header(_ shown: SaveUpPlan) -> some View {
        let isTheDay = shown.days.contains(today)
        let left = shown.saved.filter { $0.key >= today }
        let number = isTheDay ? shown.each : left.values.max() ?? 0
        return VStack(spacing: 20) {
            VStack(spacing: 2) {
                Text(number.formatted())
                    .canopyBigNumber(60)
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .contentTransition(.numericText(value: Double(number)))
                Text(isTheDay ? "more calories today, saved up" : caption(left, shown))
                    .foregroundStyle(Canopy.headSecondary)
                    .multilineTextAlignment(.center)
            }
            .accessibilityElement(children: .combine)
            bars(shown).accessibilityHidden(true)
        }
    }

    private func caption(_ left: [String: Int], _ shown: SaveUpPlan) -> String {
        guard let last = shown.days.last else { return "pick the days you want more on" }
        guard let first = left.keys.min() else { return "nothing left to save" }
        if left.count == 1 { return first == today ? "fewer calories today" : "fewer calories on \(name(first, .wide))" }
        let after = left.keys.count { $0 > last }, before = left.count - after
        if after > 0, before > 0 { return "fewer calories a day, \(before) \(before == 1 ? "day" : "days") before and \(after) after" }
        return "fewer calories a day for \(left.count) days" + (first == today ? "" : ", from \(name(first, .wide))")
    }

    /// A bar for each day of the plan still to come. The days it's for are the tall ones.
    private func bars(_ shown: SaveUpPlan) -> some View {
        let last = max(shown.days.last ?? "", shown.saved.keys.max() ?? "")
        let columns = SaveUpPlan.identifiers(from: today, count: 31).prefix { $0 <= last }
        let all = columns.isEmpty ? SaveUpPlan.identifiers(from: today, count: SaveUpPlan.furthestDay + 1) : Array(columns)
        return HStack(alignment: .bottom, spacing: all.count > 10 ? 4 : 6) {
            ForEach(all, id: \.self) { day in
                let isPicked = shown.days.contains(day)
                let share = Double(shown.saved[day] ?? 0) / Double(CalorieBalanceState.maximumDailyAdjustment)
                VStack(spacing: 8) {
                    UnevenRoundedRectangle(
                        topLeadingRadius: 6, bottomLeadingRadius: 3, bottomTrailingRadius: 3, topTrailingRadius: 6, style: .continuous
                    )
                    .fill(isPicked ? Canopy.arc : share > 0 ? Canopy.arc.opacity(day == today ? 1 : 0.5) : Canopy.headTrack)
                    .frame(height: isPicked ? 100 : max(50 * share, 4))
                    .frame(height: 100, alignment: .bottom)
                    Text(all.count > SaveUpPlan.furthestDay + 1 ? name(day, .narrow) : day == today ? "Today" : name(day, .abbreviated))
                        .font(.footnote.weight(isPicked || day == today ? .semibold : .regular))
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .foregroundStyle(isPicked || day == today ? .white : Canopy.headSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity)
            }
        }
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
        let isOn = days.contains(choice)
        return Button {
            days = isOn ? days.filter { $0 != choice } : (days + [choice]).sorted()
            // With no days left, the amount waits for the next one picked.
            if !days.isEmpty { amount = min(max(amount, range.lowerBound), range.upperBound) }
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
                .foregroundStyle(days.isEmpty ? Canopy.secondary : Canopy.ink)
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
        .disabled(days.isEmpty || (label == "Less" ? amount <= range.lowerBound : amount >= range.upperBound))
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

    private func title(of days: [String]) -> String {
        switch days.count {
        case 1: "\(name(days[0], .wide))'s goal"
        case 2, 3: days.map { name($0, .abbreviated) }.formatted(.list(type: .and))
        default: "Those days"
        }
    }

    /// What is still to be paid for once the last day is over.
    @ViewBuilder
    private func afterRow(_ shown: SaveUpPlan) -> some View {
        let after = shown.saved.keys.filter { $0 > (shown.days.last ?? "") && $0 > today }.sorted()
        if let first = after.first, let last = after.last, !shown.days.isEmpty {
            CanopyRow(
                title: after.count == 1 ? "\(name(first, .wide)) after" : "\(name(first, .abbreviated)) to \(name(last, .abbreviated)) after",
                value: "− \(shown.saved[first] ?? 0)" + (after.count > 1 ? " a day" : "")
            )
            .frame(minHeight: 30)
        }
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
