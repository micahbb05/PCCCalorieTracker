import SwiftUI

extension ContentView {

    private var canopyDay: String { canopy.shownDay ?? todayDayIdentifier }
    private var isCanopyDayToday: Bool { canopyDay == todayDayIdentifier }

    // MARK: - Today

    var canopyToday: some View {
        let summary = canopyDaySummary
        return CanopyScreen(
            title: canopyDayTitle,
            subtitle: date(fromCentralDayIdentifier: canopyDay)?.formatted(.dateTime.weekday(.wide).month(.wide).day()),
            collapsedSubtitle: summary.value.map { "\($0.formatted()) \(summary.caption)" }
        ) {
            VStack(spacing: 24) {
                CanopyGauge(
                    progress: summary.progress,
                    split: CanopyArcSplit(
                        eaten: summary.eaten,
                        goal: summary.goal,
                        burned: burnedCaloriesForDay(canopyDay),
                        goalType: goalTypeForDay(canopyDay)
                    ),
                    value: summary.value,
                    caption: summary.caption,
                    detail: summary.goal.map { "\(summary.eaten.formatted()) of \($0.formatted()) eaten" }
                )
                canopyHeaderNutrients
            }
        } rows: {
            if isCanopyDayToday, nutritionScreenshotDetector.isActive {
                nutritionScreenshotSection
            }
            canopyMeals
            canopyOtherNutrients
            canopyActivity
            canopyDaySplit
            if !isCanopyDayToday {
                Button { canopy.sheet = .addToDay(canopyDay) } label: {
                    Label("Add food", systemImage: "plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .canopyTap(.glassProminent)
                .tint(Canopy.button)
                .accessibilityLabel("Add food to \(canopyDayPhrase(canopyDay))")
                .listRowInsets(EdgeInsets(top: 20, leading: 20, bottom: 10, trailing: 20))
                .listRowSeparator(.hidden)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Previous day", systemImage: "chevron.backward") { moveCanopyDay(by: -1) }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Next day", systemImage: "chevron.forward") { moveCanopyDay(by: 1) }
                    .disabled(isCanopyDayToday)
            }
        }
        .sensoryFeedback(.selection, trigger: canopyDay)
    }

    private func moveCanopyDay(by days: Int) {
        guard let current = date(fromCentralDayIdentifier: canopyDay),
              let target = centralCalendar.date(byAdding: .day, value: days, to: current) else { return }
        let identifier = centralDayIdentifier(for: target)
        withAnimation(.snappy) {
            canopy.shownDay = identifier >= todayDayIdentifier ? nil : identifier
        }
    }

    private var canopyDayTitle: String {
        if isCanopyDayToday { return "Today" }
        guard let date = date(fromCentralDayIdentifier: canopyDay) else { return "Day" }
        return centralCalendar.isDateInYesterday(date) ? "Yesterday" : date.formatted(.dateTime.weekday(.wide))
    }

    private var canopyDaySummary: (value: Int?, caption: String, eaten: Int, goal: Int?, progress: Double) {
        if isCanopyDayToday {
            let hero = calorieHeroDisplay
            return (hero.value, hero.title.lowercased(), totalCalories, displayedCalorieGoal, displayedCalorieProgress)
        }
        let eaten = dailyCalories(for: canopyDay)
        let goal = calorieGoalForDay(canopyDay)
        return (
            abs(goal - eaten),
            eaten > goal ? "over goal" : "under goal",
            eaten,
            goal,
            Double(eaten) / Double(max(goal, 1))
        )
    }

    private func canopyNutrientTotal(_ key: String) -> Int {
        isCanopyDayToday ? totalNutrient(for: key) : nutrientTotals(for: canopyDay)[key] ?? 0
    }

    @ViewBuilder
    private var canopyHeaderNutrients: some View {
        let shown = activeNutrients.prefix(3)
        if !shown.isEmpty {
            CanopyStackingRow(alignment: .top, spacing: 20, stackedSpacing: 14) {
                ForEach(shown) { nutrient in
                    CanopyNutrientBar(
                        name: nutrient.name,
                        total: canopyNutrientTotal(nutrient.key),
                        goal: goalForNutrient(nutrient.key),
                        unit: nutrient.unit,
                        color: Canopy.nutrient(nutrient.key)
                    )
                }
            }
        }
    }

    // MARK: - Food

    private var canopyDayMeals: [(group: MealGroup, entries: [FoodLogDisplayEntry])] {
        guard !isCanopyDayToday else { return groupedTodayEntries }
        let logged = entries(forDayIdentifier: canopyDay)
        return MealGroup.logDisplayOrder.compactMap { group in
            let foods = aggregatedFoodLogEntries(from: logged.filter { $0.mealGroup == group })
            return foods.isEmpty ? nil : (group, foods)
        }
    }

    @ViewBuilder
    private var canopyMeals: some View {
        let meals = canopyDayMeals
        if meals.isEmpty {
            ContentUnavailableView {
                Label("Nothing logged", systemImage: "fork.knife")
            } description: {
                Text(isCanopyDayToday ? "Tap the plus button to log your first meal." : "No food was logged this day.")
            }
            .listRowSeparator(.hidden)
        }
        ForEach(meals, id: \.group.id) { meal in
            CanopyFoodHeading(
                title: meal.group.title,
                symbol: Canopy.symbol(for: meal.group),
                meal: meal.group,
                detail: "\(meal.entries.reduce(0) { $0 + $1.calories }.formatted()) cal"
            )
            ForEach(meal.entries) { canopyFoodRow($0) }
        }
    }

    private func canopyFoodRow(_ food: FoodLogDisplayEntry) -> some View {
        Button { editCanopyFood(food) } label: {
            CanopyLoggedFoodRow(name: food.name, amount: canopyFoodAmount(food), calories: food.calories)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Edits this food")
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button("Delete", systemImage: "trash", role: .destructive) { deleteCanopyEntries(food.entries) }
                .tint(.red)
        }
        .contextMenu {
            Button("Edit", systemImage: "pencil") { editCanopyFood(food) }
            Button(food.servingCount > 1 ? "Delete all" : "Delete", systemImage: "trash", role: .destructive) {
                deleteCanopyEntries(food.entries)
            }
            .tint(.red)
        }
    }

    private func editCanopyFood(_ food: FoodLogDisplayEntry) {
        if food.servingCount > 1 {
            foodLogEntryPickerContext = FoodLogEntryPickerContext(title: food.name, entries: food.entries)
        } else {
            editingEntry = food.primaryEntry
        }
        Haptics.selection()
    }

    /// Two logs of 3 pieces are 6 pieces. Nil when the amounts can't be added, such as a cup and 40 g.
    static func canopyTotalAmount(of entries: [MealEntry]) -> (amount: Double, unit: String)? {
        var total = 0.0
        var unit: String?
        for entry in entries {
            guard let amount = entry.servingAmount ?? entry.loggedRecipe?.servingAmount,
                  let entryUnit = entry.servingAmount == nil ? entry.loggedRecipe?.servingUnit : entry.servingUnit
            else { return nil }
            if let unit, CanopyUnit(unit).label(for: 2) != CanopyUnit(entryUnit).label(for: 2) { return nil }
            unit = unit ?? entryUnit
            total += amount
        }
        return unit.map { (total, $0) }
    }

    func canopyTimesLogged(_ count: Int) -> String { count == 1 ? "Logged once" : "Logged \(count) times" }

    private func canopyFoodAmount(_ food: FoodLogDisplayEntry) -> String? {
        if food.servingCount > 1 {
            guard let total = Self.canopyTotalAmount(of: food.entries) else { return canopyTimesLogged(food.servingCount) }
            return CanopyUnit(total.unit).text(total.amount)
        }
        if let amount = food.primaryEntry?.servingAmount, let unit = food.primaryEntry?.servingUnit {
            return formattedDisplayServingWithUnit(amount, unit: unit)
        }
        if let recipe = food.primaryEntry?.loggedRecipe {
            return CanopyUnit(recipe.servingUnit).text(recipe.servingAmount)
        }
        return nil
    }

    // MARK: - Nutrients

    @ViewBuilder
    private var canopyOtherNutrients: some View {
        let others = activeNutrients.dropFirst(3)
        if !others.isEmpty {
            CanopySectionTitle(title: "Other nutrients")
            ForEach(others) { nutrient in
                let total = canopyNutrientTotal(nutrient.key)
                let goal = goalForNutrient(nutrient.key)
                VStack(spacing: 8) {
                    LabeledContent(nutrient.name) {
                        Text("\(total) / \(goal) \(nutrient.unit)").monospacedDigit()
                    }
                    CanopyBar(progress: Double(total) / Double(max(goal, 1)), color: Canopy.accent, track: Canopy.fill)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: - Activity

    @ViewBuilder
    private var canopyActivity: some View {
        let logged = isCanopyDayToday ? exercises + effectiveTodayHealthWorkouts : exercises(forDayIdentifier: canopyDay)
        let steps = isCanopyDayToday ? stepActivityService.todayStepCount : 0
        let total = logged.reduce(0) { $0 + $1.calories } + (steps > 0 ? effectiveActivityCaloriesToday : 0)
        if !logged.isEmpty || steps > 0 || (isCanopyDayToday && isUsingSyncedHealthFallback) {
            CanopySectionTitle(title: "Activity", detail: "\(total.formatted()) cal")
            ForEach(logged.sorted { $0.createdAt > $1.createdAt }) { exercise in
                let canDelete = isCanopyDayToday && exercises.contains { $0.id == exercise.id }
                CanopyRow(
                    exercise.displayTitle,
                    subtitle: exercise.displayValue,
                    value: exercise.calories.formatted(),
                    symbol: exercise.displayIconName
                )
                .accessibilityElement(children: .combine)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    if canDelete {
                        Button("Delete", systemImage: "trash", role: .destructive) { deleteCanopyExercise(exercise) }
                            .tint(.red)
                    }
                }
            }
            if steps > 0 {
                CanopyRow(
                    "Walking",
                    subtitle: "\(steps.formatted()) steps",
                    value: effectiveActivityCaloriesToday.formatted(),
                    symbol: "figure.walk"
                )
                .accessibilityElement(children: .combine)
            }
            if isCanopyDayToday, isUsingSyncedHealthFallback {
                Text("Activity is synced from your iPhone.")
                    .font(.footnote)
                    .foregroundStyle(Canopy.secondary)
                    .listRowSeparator(.hidden)
            }
        }
    }

    // MARK: - Split

    @ViewBuilder
    private var canopyDaySplit: some View {
        let split = isCanopyDayToday ? mealDistributionData : mealDistributionData(for: canopyDay)
        if split.count > 1 {
            CanopySectionTitle(title: "Where calories came from")
            CanopyMealSplit(split: split)
                .listRowSeparator(.hidden)
        }
    }
}

/// A logged food: its name with the amount beside it, then calories.
struct CanopyLoggedFoodRow: View {
    let name: String
    let amount: String?
    let calories: Int

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize { stacked } else { line }
        }
        .frame(minHeight: 24)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
                .font(.body.weight(.medium))
                .foregroundStyle(Canopy.ink)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(amount ?? "")
                    .font(.subheadline)
                    .foregroundStyle(Canopy.secondary)
                Spacer(minLength: 0)
                Text(calories.formatted())
                    .font(.body)
                    .foregroundStyle(Canopy.ink)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            .monospacedDigit()
        }
    }

    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name)
                .font(.body.weight(.medium))
                .foregroundStyle(Canopy.ink)
                .lineLimit(2)
            if let amount, !amount.isEmpty {
                Text(amount)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Canopy.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            Spacer(minLength: 8)
            Text(calories.formatted())
                .font(.body)
                .monospacedDigit()
                .foregroundStyle(Canopy.ink)
                .lineLimit(1)
                .layoutPriority(2)
        }
    }
}

/// One bar divided by meal, with a legend.
struct CanopyMealSplit: View {
    let split: [(group: MealGroup, calories: Int)]

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let total = max(split.reduce(0) { $0 + $1.calories }, 1)
        VStack(spacing: 14) {
            GeometryReader { proxy in
                let width = proxy.size.width - CGFloat(split.count - 1) * 3
                HStack(spacing: 3) {
                    ForEach(split, id: \.group.id) { part in
                        Canopy.meal(part.group)
                            .frame(width: max(width * CGFloat(part.calories) / CGFloat(total), 0))
                    }
                }
            }
            .frame(height: 12)
            .clipShape(.capsule)
            .accessibilityHidden(true)

            VStack(spacing: 8) {
                ForEach(split, id: \.group.id) { part in
                    HStack(spacing: 10) {
                        Circle().fill(Canopy.meal(part.group)).frame(width: 9, height: 9)
                        let calories = Text("\(part.calories.formatted()) cal").foregroundStyle(Canopy.secondary)
                        let share = Text(Double(part.calories) / Double(total), format: .percent.precision(.fractionLength(0)))
                        if typeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 0) {
                                CanopyFittingRow { Text(part.group.title) } trailing: { share }
                                calories
                            }
                        } else {
                            Text(part.group.title)
                            Spacer()
                            calories
                            share.frame(minWidth: 44, alignment: .trailing)
                        }
                    }
                    .font(.subheadline)
                    .monospacedDigit()
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
