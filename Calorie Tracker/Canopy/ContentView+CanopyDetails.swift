import SwiftUI

/// The screens opened from Progress and Goals.
extension ContentView {

    // MARK: - One day

    func canopyDaySummary(_ summary: HistoryDaySummary) -> some View {
        let day = summary.dayIdentifier
        let goal = calorieGoalForDay(day)
        let burned = burnedCaloriesForDay(day)
        let left = goal - summary.totalCalories
        let totals = nutrientTotals(for: day)
        let split = mealDistributionData(for: day)
        let logged = aggregatedFoodLogEntries(from: day == todayDayIdentifier ? entries : entries(forDayIdentifier: day))
        return CanopyScreen(
            title: summary.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()),
            collapsedSubtitle: "\(summary.totalCalories.formatted()) cal"
        ) {
            VStack(spacing: 20) {
                CanopyGauge(
                    progress: Double(summary.totalCalories) / Double(max(goal, 1)),
                    value: summary.totalCalories,
                    caption: "calories eaten",
                    detail: summary.totalCalories == 0 ? nil : "\(abs(left).formatted()) \(left < 0 ? "over" : "under") goal"
                )
                if !activeNutrients.isEmpty {
                    HStack(alignment: .top, spacing: 20) {
                        ForEach(activeNutrients.prefix(3)) { nutrient in
                            CanopyNutrientBar(
                                name: nutrient.name,
                                total: totals[nutrient.key] ?? 0,
                                goal: goalForNutrient(nutrient.key),
                                unit: nutrient.unit,
                                color: Canopy.nutrient(nutrient.key)
                            )
                        }
                    }
                }
            }
        } rows: {
            HStack(alignment: .top) {
                canopyFigure("Goal", goal.formatted())
                canopyFigure("Burned", burned.formatted())
                canopyFigure("Eaten less burned", (summary.totalCalories - burned).formatted(.number.sign(strategy: .always(includingZero: false))))
            }
            .padding(.top, 6)
            if split.count > 1 {
                CanopySectionTitle(title: "Where calories came from")
                CanopyMealSplit(split: split).listRowSeparator(.hidden)
            }
            if activeNutrients.count > 3 {
                CanopySectionTitle(title: "Other nutrients")
                ForEach(activeNutrients.dropFirst(3)) { nutrient in
                    LabeledContent(nutrient.name, value: "\(totals[nutrient.key] ?? 0) / \(goalForNutrient(nutrient.key)) \(nutrient.unit)")
                        .monospacedDigit()
                }
            }
            CanopySectionTitle(title: "Food")
            if logged.isEmpty {
                Text("No food was logged this day.")
                    .font(.subheadline)
                    .foregroundStyle(Canopy.secondary)
                    .listRowSeparator(.hidden)
            }
            ForEach(logged) { food in
                CanopyRow(
                    title: food.name,
                    subtitle: food.primaryEntry?.mealGroup.title,
                    value: food.calories.formatted()
                ) {
                    FoodLogIconView(token: foodLogIcon(for: food.name), accent: Canopy.accent, size: 26)
                }
            }
        }
    }

    // MARK: - Charts

    var canopyCalorieTrends: some View {
        let points = expandedCalorieGraphPoints.filter { $0.calories > 0 }
        let eaten = points.isEmpty ? nil : points.reduce(0) { $0 + $1.calories } / points.count
        let burned = points.isEmpty ? nil : points.reduce(0) { $0 + $1.burned } / points.count
        return CanopyScreen(title: "Calorie trends", collapsedSubtitle: eaten.map { "\($0.formatted()) a day" }) {
            canopyChartHeader(value: eaten?.formatted() ?? "--", caption: "calories a day on average")
        } rows: {
            Picker("Range", selection: $expandedHistoryChartRange) {
                ForEach(HistoryChartRange.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .listRowSeparator(.hidden)
            calorieChart(
                points: expandedCalorieGraphPoints,
                labelMode: .adaptive,
                style: .line,
                historyRange: expandedHistoryChartRange
            )
            .frame(height: 300)
            .listRowSeparator(.hidden)
            HStack(spacing: 16) {
                calorieTrendLegendChip(title: "Eaten", color: accent)
                calorieTrendLegendChip(title: "Burned", color: AppTheme.info)
                calorieTrendLegendChip(title: "Average", color: Canopy.secondary, isDashed: true)
            }
            .listRowSeparator(.hidden)
            HStack(alignment: .top) {
                canopyFigure("Eaten a day", eaten?.formatted() ?? "--")
                canopyFigure("Burned a day", burned?.formatted() ?? "--")
                canopyFigure("Days logged", points.count.formatted())
            }
            .padding(.top, 8)
        }
    }

    var canopyWeightChange: some View {
        let range = weightChangeComparisonRange
        let actual = actualWeightChangeSummary(for: range)
        return CanopyScreen(title: "Weight change", collapsedSubtitle: actual.map(formattedWeightChange)) {
            canopyChartHeader(value: actual.map(formattedWeightChange) ?? "--", caption: "on the scale")
        } rows: {
            HStack {
                Picker("Range", selection: $weightChangeComparisonRange) {
                    ForEach(NetHistoryRange.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                if isRefreshingWeightChangeComparison { ProgressView().controlSize(.small) }
            }
            .listRowSeparator(.hidden)
            weightChangeChart(points: weightChangeComparisonPoints(for: range), range: range)
                .frame(height: 300)
                .listRowSeparator(.hidden)
            HStack(spacing: 16) {
                weightChangeLegendChip(title: "Expected", color: color(for: .expected))
                weightChangeLegendChip(title: "Actual", color: color(for: .actual))
            }
            .listRowSeparator(.hidden)
            HStack(alignment: .top) {
                canopyFigure("Expected", formattedWeightChange(expectedWeightChangeSummary(for: range)))
                canopyFigure("Actual", actual.map(formattedWeightChange) ?? "--")
            }
            .padding(.top, 8)
            Text(actual == nil
                ? "Weigh in with Apple Health to compare the scale with what your log predicts."
                : "Expected comes from your logged calories, at 3,500 calories a pound. Actual comes from your Apple Health weigh-ins.")
                .font(.footnote)
                .foregroundStyle(Canopy.secondary)
                .listRowSeparator(.hidden)
        }
        .task { await refreshWeightChangeComparisonIfNeeded() }
    }

    private func canopyChartHeader(value: String, caption: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 46, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(caption).foregroundStyle(Canopy.headSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Insights

    var canopyWeeklyInsight: some View {
        func filled(_ text: String?) -> String? {
            let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty ? nil : text
        }
        let logged = calorieGraphPoints.filter { $0.calories > 0 }
        return CanopyScreen(title: "This week in review") {
            canopyChartHeader(
                value: logged.isEmpty ? "--" : (logged.reduce(0) { $0 + $1.calories } / logged.count).formatted(),
                caption: "calories a day on average"
            )
        } rows: {
            if let text = filled(weeklyInsightText) ?? filled(weeklyInsightCachedText) {
                ForEach(Array(Self.splitWeeklyInsightIntoSections(text).enumerated()), id: \.offset) { _, section in
                    CanopySectionTitle(title: section.title)
                    weeklyInsightSectionBodyView(section.body).listRowSeparator(.hidden)
                }
            } else {
                Text(weeklyInsightErrorMessage ?? "Log food, exercise and weigh-ins to see insights here.")
                    .foregroundStyle(weeklyInsightErrorMessage == nil ? Canopy.secondary : .red)
                    .listRowSeparator(.hidden)
            }
        }
    }

    var canopyAskLog: some View {
        CanopyScreen(title: "Ask about your log", showsHeader: false) {
            EmptyView()
        } rows: {
            Group {
                ForEach(calorieChatMessages) { message in
                    HStack {
                        if message.role == .user { Spacer(minLength: 40) }
                        calorieChatMessageBubble(message)
                        if message.role == .assistant { Spacer(minLength: 40) }
                    }
                }
                if isCalorieChatLoading { calorieChatLoadingBubble }
            }
            .listRowSeparator(.hidden)
        }
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .safeAreaBar(edge: .bottom) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ask a question", text: $calorieChatInput, axis: .vertical)
                    .focused($calorieChatFocused)
                    .lineLimit(1...4)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 23))
                Button("Send", systemImage: "arrow.up") { sendCalorieChatMessage() }
                    .labelStyle(.iconOnly)
                    .fontWeight(.semibold)
                    .frame(height: 32)
                    .canopyTap(.glassProminent)
                    .buttonBorderShape(.circle)
                    .tint(Canopy.button)
                    .disabled(calorieChatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isCalorieChatLoading)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }
}
