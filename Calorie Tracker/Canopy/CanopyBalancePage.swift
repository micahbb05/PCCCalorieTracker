import SwiftUI

/// Balance out over days: a bar for each day left, and how much of the balance to keep.
struct CanopyBalancePage: View {
    let balance: Int
    @Binding var isOn: Bool
    /// While losing weight, whether calories count from the goal instead of from what was burned.
    @Binding var countsOverGoal: Bool
    /// Today's goal without any balancing. Nil until Health has been read.
    let plainGoal: Int?
    let isCutting: Bool
    let dropped: Int
    let today: Date
    /// Shrinks the balance to this size, and returns what puts it back.
    let onLetGo: (Int) -> (() -> Void)

    @State private var kept: Double
    @State private var undo: (text: String, restore: () -> Void)?

    init(
        balance: Int, isOn: Binding<Bool>, countsOverGoal: Binding<Bool>, plainGoal: Int?, isCutting: Bool,
        dropped: Int, today: Date, onLetGo: @escaping (Int) -> (() -> Void)
    ) {
        self.balance = balance
        _isOn = isOn
        _countsOverGoal = countsOverGoal
        self.plainGoal = plainGoal
        self.isCutting = isCutting
        self.dropped = dropped
        self.today = today
        self.onLetGo = onLetGo
        _kept = State(initialValue: Double(abs(balance)))
    }

    private var total: Int { abs(balance) }
    private var isOver: Bool { balance > 0 }
    /// Tens, while the end of the slider is still the exact balance.
    private var amount: Int { kept >= Double(total) ? total : min(Int((kept / 10).rounded()) * 10, total) }
    /// Calories a day until the balance is paid off, without a sign.
    private var days: [Int] { CalorieBalanceState.plannedAdjustments(for: amount) }

    var body: some View {
        let days = days
        CanopyScreen(title: "Balance out over days") {
            header(days)
        } rows: {
            Toggle(isOn: $isOn) {
                Text("Balance out over days").font(.body.weight(.medium)).foregroundStyle(Canopy.ink)
            }
            .sensoryFeedback(.selection, trigger: isOn)
            goalRow(days)
            if isCutting {
                CanopySectionTitle(title: "Count calories over")
                choiceRow("What you burn", detail: "Eating up to your burn is fine", overGoal: false)
                choiceRow("Your goal", detail: "Every calorie past your goal counts", overGoal: true)
            }
            if dropped != 0, balance != 0 {
                CanopyRow(
                    title: "Over the \(CalorieBalanceState.maximumBalance.formatted()) limit",
                    subtitle: "Not counted",
                    value: abs(dropped).formatted()
                )
            }
            if total >= CalorieBalanceState.minimumDailyAdjustment {
                CanopySectionTitle(
                    title: isOver ? "Calories over" : "Calories under",
                    detail: "\(total.formatted()) in all"
                )
                keepSlider.listRowSeparator(.hidden)
            }
        }
        .animation(.snappy, value: amount)
        .animation(.snappy, value: isOn)
        .safeAreaBar(edge: .bottom) { bottomBar }
        .onChange(of: balance) { kept = Double(total) }
    }

    // MARK: - Header

    private func header(_ days: [Int]) -> some View {
        VStack(spacing: 20) {
            VStack(spacing: 2) {
                if amount == 0 {
                    Text(total == 0 ? "Nothing to balance" : "Letting it all go")
                        .font(.title.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .frame(minHeight: 60)
                } else {
                    let number = isOn ? days.first ?? amount : amount
                    Text(number.formatted())
                        .canopyBigNumber(60)
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .contentTransition(.numericText(value: Double(number)))
                }
                Text(caption(days))
                    .foregroundStyle(Canopy.headSecondary)
                    .multilineTextAlignment(.center)
            }
            .accessibilityElement(children: .combine)
            VStack(spacing: 8) {
                CanopyDayBars(amounts: days, isOn: isOn)
                    .frame(height: 100)
                CanopyStackingRow {
                    if isOn, !days.isEmpty { Text("Today").fontWeight(.semibold).foregroundStyle(.white) }
                    CanopyRowSpacer()
                    Text(ending(days)).foregroundStyle(Canopy.headSecondary)
                }
                .font(.footnote)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func caption(_ days: [Int]) -> String {
        if amount == 0 {
            if total != 0 { return "Your goal goes back to normal" }
            guard isCutting else { return "Days over or under your goal show up here" }
            return "Days you eat over your \(countsOverGoal ? "goal" : "burn") show up here"
        }
        let side = isOver ? "over" : "under"
        if days.isEmpty { return "calories \(side), too few to change your goal" }
        return isOn ? "\(isOver ? "fewer" : "more") calories today" : "calories \(side), not being spread out"
    }

    private func ending(_ days: [Int]) -> String {
        // Keeps the line's height when there is nothing to say.
        guard !days.isEmpty else { return " " }
        guard isOn else { return "About \(days.count) \(days.count == 1 ? "day" : "days") once it's on" }
        let calendar = CalorieModelEngine.calendar
        let date = calendar.date(byAdding: .day, value: days.count, to: today) ?? today
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        style.timeZone = calendar.timeZone
        return "Back to normal about \(date.formatted(style))"
    }

    // MARK: - Rows

    private func goalRow(_ days: [Int]) -> some View {
        let change = isOn ? (days.first ?? 0) * (isOver ? -1 : 1) : 0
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

    private func choiceRow(_ title: String, detail: String, overGoal: Bool) -> some View {
        let isSelected = countsOverGoal == overGoal
        return Button {
            guard !isSelected else { return }
            Haptics.impact(.light)
            countsOverGoal = overGoal
        } label: {
            HStack(spacing: 12) {
                CanopyRow(title: title, subtitle: detail)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? AnyShapeStyle(Canopy.accent) : AnyShapeStyle(.tertiary))
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .canopyTap(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var keepSlider: some View {
        VStack(spacing: 6) {
            Slider(value: $kept, in: 0...Double(max(total, 1)))
                .tint(Canopy.accent)
                .accessibilityLabel("Calories to balance out")
                .accessibilityValue("\(amount) of \(total) calories")
            CanopyStackingRow {
                Text("Balance \(amount.formatted())")
                CanopyRowSpacer()
                Text(amount < total ? "Let go \((total - amount).formatted())" : "Slide to let some go")
            }
            .font(.subheadline)
            .monospacedDigit()
            .foregroundStyle(Canopy.secondary)
            .accessibilityHidden(true)
        }
    }

    // MARK: - Letting go

    @ViewBuilder
    private var bottomBar: some View {
        if amount < total {
            CanopyMainButton(title: "Let go of \((total - amount).formatted())") {
                let text = "Let go of \((total - amount).formatted())"
                undo = (text, onLetGo(amount))
                AccessibilityNotification.Announcement("\(text). Undo is available.").post()
            }
        } else if let undo {
            HStack(spacing: 14) {
                Text(undo.text).foregroundStyle(Canopy.ink)
                Button("Undo") {
                    undo.restore()
                    self.undo = nil
                }
                .canopyTap(.plain)
                .foregroundStyle(Canopy.accent)
                .padding(.vertical, 12)
                .contentShape(.rect)
            }
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .padding(.horizontal, 18)
            .glassEffect(.regular, in: .capsule)
            .padding(.bottom, 8)
        }
    }
}

/// One bar for each day left, as tall as what that day takes off or adds. Today is the bright one.
private struct CanopyDayBars: View {
    let amounts: [Int]
    let isOn: Bool

    var body: some View {
        GeometryReader { proxy in
            HStack(alignment: .bottom, spacing: amounts.count > 14 ? 3 : 6) {
                if amounts.isEmpty {
                    ForEach(0..<7, id: \.self) { _ in
                        Capsule().fill(Canopy.headTrack).frame(height: 4)
                    }
                } else {
                    ForEach(amounts.indices, id: \.self) { index in
                        UnevenRoundedRectangle(
                            topLeadingRadius: 6, bottomLeadingRadius: 3, bottomTrailingRadius: 3, topTrailingRadius: 6,
                            style: .continuous
                        )
                        .fill(Canopy.arc.opacity(!isOn ? 0.24 : (index == 0 ? 1 : 0.5)))
                        .frame(height: proxy.size.height * height(amounts[index]))
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }

    private func height(_ amount: Int) -> CGFloat {
        CGFloat(amount) / CGFloat(CalorieBalanceState.maximumDailyAdjustment)
    }
}
