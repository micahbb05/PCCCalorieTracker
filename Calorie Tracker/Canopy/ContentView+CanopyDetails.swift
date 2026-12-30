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
                    split: CanopyArcSplit(eaten: summary.totalCalories, goal: goal, burned: burned, goalType: goalTypeForDay(day)),
                    value: summary.totalCalories,
                    caption: "calories eaten",
                    detail: summary.totalCalories == 0 ? nil : "\(abs(left).formatted()) \(left < 0 ? "over" : "under") goal"
                )
                if !activeNutrients.isEmpty {
                    CanopyStackingRow(alignment: .top, spacing: 20, stackedSpacing: 14) {
                        ForEach(activeNutrients.prefix(3)) { nutrient in
                            let sources = canopyNutrientSources(nutrient, on: day)
                            CanopyNutrientButton(sources: sources, filler: canopyNutrientFiller) {
                                CanopyNutrientBar(
                                    name: nutrient.name,
                                    total: totals[nutrient.key] ?? 0,
                                    goal: goalForNutrient(nutrient.key, on: day),
                                    unit: nutrient.unit,
                                    color: Canopy.nutrient(nutrient.key),
                                    isOver: sources.isOver
                                )
                            }
                        }
                    }
                }
            }
        } rows: {
            CanopyStackingRow(alignment: .top, stackedSpacing: 14) {
                canopyFigure("Goal", goal.formatted())
                canopyFigure("Burned", burned.formatted())
                canopyFigure(summary.totalCalories > burned ? "Surplus" : "Deficit", abs(summary.totalCalories - burned).formatted())
            }
            .canopyFirstRow()
            if split.count > 1 {
                CanopySectionTitle(title: "Where calories came from")
                CanopyMealSplit(split: split).listRowSeparator(.hidden)
            }
            if activeNutrients.count > 3 {
                CanopySectionTitle(title: "Other nutrients")
                ForEach(activeNutrients.dropFirst(3)) {
                    CanopyNutrientRow(sources: canopyNutrientSources($0, on: day), filler: canopyNutrientFiller, showsBar: false)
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
                )
                .contextMenu {
                    Button("Log again", systemImage: "plus") {
                        presentedHistoryDaySummary = nil
                        Task {
                            // The day's page has to close before the next sheet can open.
                            try? await Task.sleep(for: .milliseconds(450))
                            logCanopyFoodAgain(food)
                        }
                    }
                }
            }
            Button("Edit this day") {
                presentedHistoryDaySummary = nil
                canopy.shownDay = day >= todayDayIdentifier ? nil : day
                selectedTab = .today
            }
            .canopyTap(.plain)
            .fontWeight(.medium)
            .foregroundStyle(Canopy.accent)
            .frame(maxWidth: .infinity, minHeight: 44)
            .listRowSeparator(.hidden)
        }
    }

    // MARK: - Charts

    /// Shares Progress's range, so it opens on what was being looked at.
    var canopyCalorieTrends: some View {
        let range = canopy.progressRange
        return CanopyTrendsPage(
            trend: CanopyTrend(days: graphPoints(dayCount: range.dayCount), range: range, calendar: centralCalendar),
            range: $canopy.progressRange
        )
    }

    /// Leaves out what food predicts, which only the full page shows.
    func canopyWeightTrend(_ range: NetHistoryRange, showsExpected: Bool = false) -> CanopyWeightTrend {
        let now = Date(), days = dayIdentifiers(forLast: range.dayCount), learned = learnedWeights
        var expected: [WeightChangePoint] = []
        if showsExpected, let learned {
            var change = 0.0
            for day in days {
                change += learned.changes[day] ?? 0
                guard let date = date(fromCentralDayIdentifier: day) else { continue }
                expected.append(WeightChangePoint(date: date, change: change, series: .expected))
            }
        } else if showsExpected {
            // Without a learned burn, the one counted each day is all there is to go by.
            expected = expectedWeightChangePoints(for: range, aggregation: .daily)
        }
        return CanopyWeightTrend(
            weighIns: healthWeighIns,
            start: days.first.flatMap { date(fromCentralDayIdentifier: $0) } ?? now,
            end: now,
            learned: learned,
            expected: expected
        )
    }

    /// Shares Progress's range, so it opens on what was being looked at.
    var canopyWeightChange: some View {
        CanopyWeightPage(
            trend: canopyWeightTrend(canopy.progressRange, showsExpected: true),
            isRefreshing: isRefreshingWeightChangeComparison,
            range: $canopy.progressRange,
            startingWeight: healthWeighIns.max { $0.dayIdentifier < $1.dayIdentifier }?.representativePounds
                ?? Double(resolvedBMRProfile?.weightPounds ?? 170),
            today: healthWeighIns.first { $0.dayIdentifier == todayDayIdentifier }?.representativePounds,
            onLog: logCanopyWeight
        )
        .task { await refreshWeightChangeComparisonIfNeeded() }
    }

    /// Saved to Health like a scale's weigh-in, then read back the same way. Without Health, the app keeps it itself.
    private func logCanopyWeight(_ pounds: Double) async throws {
        guard healthKitService.authorizationState == .connected else { return keepTypedWeighIn(pounds) }
        try await healthKitService.saveWeight(pounds: pounds)
        keepRecentWeighIns(await healthKitService.fetchReducedBodyMassHistory(days: 21))
    }

    private func keepTypedWeighIn(_ pounds: Double) {
        let today = todayDayIdentifier
        healthWeighIns = healthWeighIns.filter { $0.dayIdentifier != today } + [.typed(pounds, on: today, at: Date())]
        saveHealthWeighIns()
        scheduleAdaptiveWeightGoalEvaluation(force: true)
    }

    // MARK: - Week in review

    var canopyWeeklyInsight: some View {
        let days = calorieGraphPoints
        let tracksProtein = activeNutrients.contains { $0.key == "g_protein" }
        return CanopyWeekReview(
            week: CanopyWeek(
                days: days,
                goalType: goalType,
                proteinByDay: tracksProtein
                    ? Dictionary(uniqueKeysWithValues: days.map { ($0.dayIdentifier, nutrientTotals(for: $0.dayIdentifier)["g_protein"] ?? 0) }) : [:],
                proteinGoal: tracksProtein ? goalForNutrient("g_protein") : nil,
                calendar: centralCalendar
            ),
            bars: CanopyProgressBar.bars(days, by: .day, calendar: centralCalendar, goalType: goalTypeForDay),
            weightChange: isCurrentDevicePrimaryHealthSource ? canopyWeightTrend(.sevenDays).change : nil,
            canSetWeekendGoal: isCurrentDevicePrimaryHealthSource && canopyCanSetWeekendGoal,
            foods: { canopySources.library().foods },
            weekendGoal: { AnyView(canopyGoalSheet(.weekends)) },
            writeUp: isCurrentDevicePrimaryHealthSource ? { AnyView(canopyWriteUp) } : nil
        )
    }

    private var canopyWriteUp: some View {
        func filled(_ text: String?) -> String? {
            let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty ? nil : text
        }
        return CanopyScreen(title: "Full write-up", showsHeader: false) {
            EmptyView()
        } rows: {
            if isWeeklyInsightLoading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Writing up your week…").foregroundStyle(Canopy.secondary)
                }
                .padding(.top, 12)
                .listRowSeparator(.hidden)
            } else if let text = filled(weeklyInsightText) ?? filled(weeklyInsightCachedText) {
                ForEach(Array(Self.splitWeeklyInsightIntoSections(text).enumerated()), id: \.offset) { _, section in
                    CanopySectionTitle(title: section.title)
                    weeklyInsightSectionBodyView(section.body).listRowSeparator(.hidden)
                }
            } else if weeklyInsightErrorMessage == GeminiWeeklyInsightService.needsConsent {
                VStack(alignment: .leading, spacing: 4) {
                    Text(GeminiWeeklyInsightService.needsConsent).foregroundStyle(Canopy.secondary)
                    Button("See what’s sent") { Task { await generateWeeklyInsight() } }
                        .canopyTap(.plain)
                        .fontWeight(.medium)
                        .foregroundStyle(Canopy.accent)
                        .frame(minHeight: 44)
                }
                .padding(.top, 12)
                .listRowSeparator(.hidden)
            } else {
                Text(weeklyInsightErrorMessage ?? "Log food, exercise and weigh-ins to see insights here.")
                    .foregroundStyle(weeklyInsightErrorMessage == nil ? Canopy.secondary : .red)
                    .padding(.top, 12)
                    .listRowSeparator(.hidden)
            }
        }
        // Not tied to the page, so leaving early still keeps the answer for next time.
        .onAppear {
            Task { await generateWeeklyInsight() }
        }
    }
}
