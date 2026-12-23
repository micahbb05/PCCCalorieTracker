import SwiftUI

extension ContentView {

    // MARK: - Progress

    var canopyProgress: some View {
        let points = calorieGraphPoints
        let logged = points.filter { $0.calories > 0 }
        let average = logged.isEmpty ? nil : logged.reduce(0) { $0 + $1.calories } / logged.count
        let picked = points.first { $0.dayIdentifier == canopy.pickedDay } ?? points.last
        return CanopyScreen(
            title: "Progress",
            subtitle: "Last 7 days",
            collapsedSubtitle: average.map { "\($0.formatted()) a day" }
        ) {
            VStack(spacing: 22) {
                VStack(spacing: 2) {
                    Text(average?.formatted() ?? "--")
                        .font(.system(size: 46, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Text("calories a day on average")
                        .foregroundStyle(Canopy.headSecondary)
                }
                .accessibilityElement(children: .combine)
                CanopyWeekBars(
                    points: points,
                    picked: Binding(
                        get: { picked?.dayIdentifier },
                        set: { canopy.pickedDay = $0 }
                    )
                )
            }
        } rows: {
            if let picked { canopyPickedDay(picked) }
            canopyTrends
            canopyWeight
            canopyAverageSplit
            canopyCalendar
            canopyQuestions
        }
        .sensoryFeedback(.selection, trigger: canopy.pickedDay)
    }

    private func canopyPickedDay(_ point: CalorieGraphPoint) -> some View {
        Button { presentedHistoryDaySummary = historySummary(for: point.dayIdentifier) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(point.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                        .font(.headline)
                    Spacer()
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                HStack(alignment: .top) {
                    canopyFigure("Eaten", point.calories.formatted())
                    canopyFigure("Goal", point.goal.formatted())
                    canopyFigure("Burned", point.burned.formatted())
                }
            }
            .foregroundStyle(Canopy.ink)
            .contentShape(.rect)
        }
        .canopyTap(.plain)
        .accessibilityHint("Opens the day summary")
    }

    func canopyFigure(_ title: String, _ value: String, color: Color = Canopy.ink) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.footnote)
                .foregroundStyle(Canopy.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Trends

    private func canopyRangePicker(_ title: String, _ range: Binding<NetHistoryRange>) -> some View {
        Picker(title, selection: range) {
            ForEach(NetHistoryRange.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private var canopyTrends: some View {
        let net = netCalorieSummary
        CanopySectionTitle(title: "Calories")
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(net.hasData ? "\(netSign(net.net))\(abs(net.net).formatted()) cal a day" : "No logged days")
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                Text("Eaten compared with burned")
                    .font(.subheadline)
                    .foregroundStyle(Canopy.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            canopyRangePicker("Net intake range", $netHistoryRange)
        }
        Button {
            expandedHistoryChartRange = .thirtyDays
            isExpandedHistoryChartPresented = true
        } label: {
            CanopyRow("Calorie trends", subtitle: "Eaten and burned, up to two years", symbol: "chart.xyaxis.line", showsChevron: true)
        }
        .canopyTap(.plain)
    }

    @ViewBuilder
    private var canopyWeight: some View {
        let latest = healthWeighIns.max { $0.dayIdentifier < $1.dayIdentifier }
        let change = actualWeightChangeSummary(for: .thirtyDays)
        CanopySectionTitle(title: "Weight")
        Button {
            weightChangeComparisonRange = .thirtyDays
            isWeightChangeComparisonPresented = true
        } label: {
            CanopyRow(
                latest.map { "\($0.representativePounds.formatted(.number.precision(.fractionLength(1)))) lb" } ?? "Weight change",
                subtitle: change.map { "\(formattedWeightChange($0)) in 30 days" } ?? "Expected compared with actual",
                symbol: "scalemass",
                showsChevron: true
            )
        }
        .canopyTap(.plain)
    }

    @ViewBuilder
    private var canopyAverageSplit: some View {
        let split = historyAverageMealDistribution
        HStack {
            Text("Where calories come from").font(.headline)
            Spacer()
            canopyRangePicker("Meal split range", $historyDistributionRange)
        }
        .listRowSeparator(.hidden)
        if split.isEmpty {
            Text("Log food to see how your day splits by meal.")
                .font(.subheadline)
                .foregroundStyle(Canopy.secondary)
        } else {
            CanopyMealSplit(split: split)
        }
    }

    // MARK: - Calendar

    @ViewBuilder
    private var canopyCalendar: some View {
        HStack(spacing: 20) {
            Text(currentHistoryMonthTitle)
                .font(.headline)
                .contentTransition(.numericText())
            Spacer()
            Button("Previous month", systemImage: "chevron.backward") { moveCanopyMonth(by: -1) }
            Button("Next month", systemImage: "chevron.forward") { moveCanopyMonth(by: 1) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .fontWeight(.semibold)
        .padding(.top, 10)
        .listRowSeparator(.hidden)

        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
            ForEach(Array(centralCalendar.veryShortStandaloneWeekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.footnote)
                    .foregroundStyle(Canopy.secondary)
            }
            ForEach(Array(historyMonthDays.enumerated()), id: \.offset) { _, date in
                // The month's day list can end with the first of the next month.
                historyCalendarDay(date.flatMap { centralCalendar.isDate($0, equalTo: displayedHistoryMonth, toGranularity: .month) ? $0 : nil })
            }
        }
    }

    private func moveCanopyMonth(by months: Int) {
        guard let month = centralCalendar.date(byAdding: .month, value: months, to: displayedHistoryMonth) else { return }
        displayedHistoryMonth = monthStart(for: month)
        Haptics.selection()
    }

    // MARK: - Questions

    @ViewBuilder
    private var canopyQuestions: some View {
        CanopySectionTitle(title: "Insights")
        Button {
            Task { await generateWeeklyInsight() }
        } label: {
            CanopyRow(
                "This week in review",
                subtitle: isWeeklyInsightLoading ? "Reading your week…" : "A short summary of your calendar week",
                symbol: "sparkles",
                showsChevron: !isWeeklyInsightLoading
            )
            .overlay(alignment: .trailing) { if isWeeklyInsightLoading { ProgressView() } }
        }
        .canopyTap(.plain)
        .disabled(isWeeklyInsightLoading)
        if isCalorieChatAvailable {
            Button {
                if calorieChatMessages.isEmpty {
                    calorieChatMessages = [CalorieChatMessage(
                        role: .assistant,
                        text: "Ask about protein, over-goal days, weight, exercise, or your weekly pattern."
                    )]
                }
                isCalorieChatPresented = true
            } label: {
                CanopyRow("Ask about your log", subtitle: "Answered privately on this iPhone", symbol: "text.bubble", showsChevron: true)
            }
            .canopyTap(.plain)
        }
    }
}

/// Seven days of calories with a dashed line at the goal.
struct CanopyWeekBars: View {
    let points: [ContentView.CalorieGraphPoint]
    @Binding var picked: String?

    private let height: CGFloat = 116

    var body: some View {
        let top = Double(max(points.map { max($0.calories, $0.goal) }.max() ?? 1, 1)) * 1.05
        let goal = points.last?.goal ?? 0
        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: 12) {
                ForEach(points) { point in
                    Button { picked = point.dayIdentifier } label: {
                        UnevenRoundedRectangle(topLeadingRadius: 7, bottomLeadingRadius: 3, bottomTrailingRadius: 3, topTrailingRadius: 7)
                            .fill(point.dayIdentifier == picked ? .white : Canopy.arc.opacity(0.55))
                            .frame(height: max(height * Double(point.calories) / top, 4))
                            .frame(maxWidth: .infinity, minHeight: height, alignment: .bottom)
                            .contentShape(.rect)
                    }
                    .canopyTap(.plain)
                    .accessibilityLabel(point.date.formatted(.dateTime.weekday(.wide)))
                    .accessibilityValue("\(point.calories) calories, goal \(point.goal)")
                    .accessibilityAddTraits(point.dayIdentifier == picked ? .isSelected : [])
                }
            }
            .overlay(alignment: .bottom) {
                Line()
                    .stroke(.white.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .frame(height: 1)
                    .padding(.bottom, height * Double(goal) / top)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 12) {
                ForEach(points) { point in
                    Text(point.date.formatted(.dateTime.weekday(.abbreviated)))
                        .font(.footnote)
                        .fontWeight(point.dayIdentifier == picked ? .semibold : .regular)
                        .foregroundStyle(point.dayIdentifier == picked ? .white : Canopy.headSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
        }
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }
}
