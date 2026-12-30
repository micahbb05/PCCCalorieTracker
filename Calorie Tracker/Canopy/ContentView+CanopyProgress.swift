import Charts
import SwiftUI

extension ContentView {

    // MARK: - Progress

    /// One range at the top covers everything below it, except the calendar.
    var canopyProgress: some View {
        let range = canopy.progressRange
        let shown = CanopyProgressBar.shown(graphPoints(dayCount: range.dayCount), in: range)
        let points = shown.points
        // Food logging began after the range did.
        let start = points.count < range.dayCount ? points.first?.date : nil
        let logged = points.filter { $0.calories > 0 }
        let average = logged.isEmpty ? nil : logged.reduce(0) { $0 + $1.calories } / logged.count
        let burned = logged.isEmpty ? nil : logged.reduce(0) { $0 + $1.burned } / logged.count
        return CanopyScreen(
            title: "Progress",
            subtitle: start.map { "Since \($0.formatted(.dateTime.month(.wide).day().year()))" } ?? "Last \(range.title.lowercased())",
            collapsedSubtitle: average.map { "\($0.formatted()) a day" },
            isStill: true,
            fillsUprightPad: true
        ) {
            VStack(spacing: 20) {
                Picker("Range", selection: $canopy.progressRange) {
                    ForEach(NetHistoryRange.onProgress) { Text($0.shortTitle).tag($0) }
                }
                .canopySegmented()
                .labelsHidden()
                .frame(maxWidth: CanopyPad.columnWidth - 40)
                VStack(spacing: 2) {
                    Text(average?.formatted() ?? "--")
                        .canopyBigNumber(46)
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Text("calories a day on average")
                        .canopyCentered()
                        .foregroundStyle(Canopy.headSecondary)
                }
                .accessibilityElement(children: .combine)
                CanopyProgressChart(
                    bars: CanopyProgressBar.bars(points, by: shown.span, calendar: centralCalendar, goalType: goalTypeForDay),
                    range: range,
                    span: shown.span,
                    onOpenDay: { presentedHistoryDaySummary = historySummary(for: $0) }
                )
            }
        } rows: {
            CanopyPadColumns {
                if let average, let burned { canopyNet(average - burned, burned: burned) }
                canopyNutrientTrends(points, range: range)
                if isCurrentDevicePrimaryHealthSource { canopyWeight(range) }
                canopyAverageSplit(range)
            } second: {
                canopyCalendar
                canopyInsights
            }
        }
        .sensoryFeedback(.selection, trigger: range)
        .task(id: healthKitService.authorizationState) {
            guard isCurrentDevicePrimaryHealthSource, !canopy.hasLoadedWeights, healthKitService.authorizationState == .connected else { return }
            canopy.hasLoadedWeights = true
            await refreshWeightChangeComparisonIfNeeded()
        }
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

    // MARK: - Over the range

    private func canopyNet(_ net: Int, burned: Int) -> some View {
        Button {
            isExpandedHistoryChartPresented = true
        } label: {
            CanopyRow(
                title: net == 0 ? "Right at what you burned" : net < 0 ? "Average deficit" : "Average surplus",
                subtitle: "\(burned.formatted()) burned a day",
                value: "\(abs(net).formatted()) a day",
                showsChevron: true
            )
        }
        .canopyTap(.plain)
        .canopyStillRow(top: Canopy.firstRowTop, line: 20)
        .accessibilityHint("Opens calorie trends")
    }

    @ViewBuilder
    private func canopyNutrientTrends(_ points: [CalorieGraphPoint], range: NetHistoryRange) -> some View {
        let trends = CanopyNutrientTrend.trends(
            for: activeNutrients, days: points, range: range, calendar: centralCalendar,
            goal: { goalForNutrient($0, on: $1) }, totals: nutrientTotals
        )
        if !trends.isEmpty {
            CanopySectionTitle(title: "Nutrients").canopyStillRow(top: 20, bottom: 6)
            ForEach(trends) { CanopyNutrientTrendRow(trend: $0).canopyStillRow(line: 20) }
        }
    }

    @ViewBuilder
    private func canopyWeight(_ range: NetHistoryRange) -> some View {
        let trend = canopyWeightTrend(range)
        CanopySectionTitle(title: "Weight").canopyStillRow(top: 20, bottom: 6)
        Button {
            isWeightChangeComparisonPresented = true
        } label: {
            VStack(spacing: 12) {
                CanopyRow(
                    title: trend.latest.map { "\(CanopyWeightTrend.text($0.pounds)) lb" } ?? "Weight",
                    subtitle: trend.changeText(range) ?? "Expected compared with actual",
                    showsChevron: true
                )
                if trend.line.count > 1 { canopyWeightGraph(trend.line) }
            }
            // The graph lets touches through, so the whole row is made tappable here.
            .contentShape(.rect)
        }
        .canopyTap(.plain)
        .canopyStillRow(line: 20)
        .accessibilityHint("Opens weight")
    }

    private func canopyWeightGraph(_ line: [CanopyWeightTrend.Place]) -> some View {
        // Two years of weigh-ins are more than so small a chart can show.
        let step = max(line.count / 90, 1)
        let points = line.enumerated().filter { ($0.offset - line.count + 1).isMultiple(of: step) }.map(\.element)
        let low = points.map(\.pounds).min() ?? 0
        let high = points.map(\.pounds).max() ?? 0
        // At least a pound tall, so ordinary daily wobble doesn't look dramatic.
        let margin = max((1 - (high - low)) / 2, (high - low) * 0.1)
        return Chart(points, id: \.date) { point in
            AreaMark(x: .value("Day", point.date), yStart: .value("Base", low - margin), yEnd: .value("Weight", point.pounds))
                .foregroundStyle(Canopy.accent.opacity(0.12))
            LineMark(x: .value("Day", point.date), y: .value("Weight", point.pounds))
                .foregroundStyle(Canopy.accent)
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartXScale(domain: points[0].date...points[points.count - 1].date)
        .chartYScale(domain: (low - margin)...(high + margin))
        .frame(height: 92)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func canopyAverageSplit(_ range: NetHistoryRange) -> some View {
        let split = averageMealDistribution(for: range)
        CanopySectionTitle(title: "Where calories come from").canopyStillRow(top: 20, bottom: 6)
        if split.isEmpty {
            Text("Log food to see how your day splits by meal.")
                .font(.subheadline)
                .foregroundStyle(Canopy.secondary)
                .canopyStillRow(line: 20)
        } else {
            // The line starts under the names.
            CanopyMealSplit(split: split).canopyStillRow(line: 39)
        }
    }

    // MARK: - Calendar

    @ViewBuilder
    private var canopyCalendar: some View {
        let isLatestMonth = displayedHistoryMonth >= monthStart(for: Date())
        HStack(spacing: 20) {
            Text(currentHistoryMonthTitle)
                .font(.headline)
                .contentTransition(.numericText())
            Spacer()
            Button("Previous month", systemImage: "chevron.backward") { moveCanopyMonth(by: -1) }
            Button("Next month", systemImage: "chevron.forward") { moveCanopyMonth(by: 1) }
                .disabled(isLatestMonth)
                .foregroundStyle(isLatestMonth ? AnyShapeStyle(Canopy.listFaint) : AnyShapeStyle(.tint))
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .fontWeight(.semibold)
        .padding(.top, 10)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .canopyStillRow()

        let days = historyMonthDays
        let today = todayDayIdentifier
        let weeks = Array(stride(from: 0, to: days.count, by: 7))
        // Never a lazy grid: it is measured wrongly before it is on screen, which makes scrolling jump.
        HStack(spacing: 5) {
            ForEach(Array(centralCalendar.veryShortStandaloneWeekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.footnote)
                    .foregroundStyle(Canopy.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .canopyStillRow(bottom: 5)
        ForEach(weeks, id: \.self) { week in
            HStack(spacing: 5) {
                ForEach(week..<min(week + 7, days.count), id: \.self) { index in
                    // The month's day list can end with the first of the next month.
                    if let date = days[index], centralCalendar.isDate(date, equalTo: displayedHistoryMonth, toGranularity: .month) {
                        canopyCalendarDay(date, today: today)
                    } else {
                        Color.clear.frame(height: 1)
                    }
                }
            }
            // Seven columns leave no room for more.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .canopyStillRow(top: 0, bottom: week == weeks.last ? 10 : 5)
        }
    }

    private func canopyCalendarDay(_ date: Date, today: String) -> some View {
        let day = centralDayIdentifier(for: date)
        let eaten = dailyCalories(for: day)
        let level = eaten == 0 ? nil : CanopyLevel(
            eaten: eaten, goal: calorieGoalForDay(day), burned: burnedCaloriesForDay(day), goalType: goalTypeForDay(day)
        )
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return Button { presentedHistoryDaySummary = historySummary(for: day) } label: {
            Text(centralCalendar.component(.day, from: date).formatted())
                .font(.subheadline.weight(day == today ? .bold : .medium))
                .monospacedDigit()
                .foregroundStyle(day > today ? Canopy.listFaint : Canopy.ink)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(level?.color.opacity(0.42) ?? .clear, in: shape)
                .overlay { if day == today { shape.strokeBorder(Canopy.accent, lineWidth: 2) } }
                .contentShape(.rect)
        }
        .canopyTap(.plain)
        .disabled(day > today)
        .accessibilityLabel("\(date.formatted(.dateTime.month(.wide).day()))\(day == today ? ", today" : "")")
        .accessibilityValue(level.map { "\(eaten.formatted()) calories, \($0.title.lowercased())" } ?? "Nothing logged")
        .accessibilityHint("Opens the day summary")
    }

    private func moveCanopyMonth(by months: Int) {
        guard let month = centralCalendar.date(byAdding: .month, value: months, to: displayedHistoryMonth) else { return }
        displayedHistoryMonth = monthStart(for: month)
        Haptics.selection()
    }

    // MARK: - Insights

    private var canopyInsights: some View {
        Button {
            isWeeklyInsightPresented = true
        } label: {
            CanopyRow(title: "Week in review", showsChevron: true) {
                CanopySymbol(name: "calendar")
                    .frame(width: 38, height: 38)
                    // The row's own circle is the same color as the box.
                    .background(Canopy.background, in: .circle)
            }
            .padding(.vertical, 9)
            .padding(.leading, 10)
            .padding(.trailing, 14)
            .background(Canopy.fill, in: .rect(cornerRadius: 14, style: .continuous))
        }
        .canopyTap(.plain)
        .canopyStillRow(top: 14)
    }
}
