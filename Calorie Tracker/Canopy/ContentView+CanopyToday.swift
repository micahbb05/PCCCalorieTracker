import SwiftUI

extension ContentView {

    private var canopyDay: String { canopy.shownDay ?? todayDayIdentifier }
    private var isCanopyDayToday: Bool { canopyDay == todayDayIdentifier }

    // MARK: - Today

    var canopyToday: some View {
        let summary = canopyDaySummary
        return CanopyScreen(
            title: canopyDayTitle,
            subtitle: canopyDaySubtitle,
            collapsedSubtitle: summary.value.map { "\($0.formatted()) \(summary.caption)" }
        ) {
            CanopyDayHeader(title: canopyDayTitle, subtitle: canopyDaySubtitle) {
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
            } nutrients: {
                canopyHeaderNutrients
            }
        } rows: {
            CanopyLogFoodButton(label: isCanopyDayToday ? "Log food" : "Add food to \(canopyDayPhrase(canopyDay))") {
                if isCanopyDayToday { selectedTab = .add } else { canopy.sheet = .addToDay(canopyDay) }
            }
            if isCanopyDayToday, nutritionScreenshotDetector.isActive {
                nutritionScreenshotSection
            }
            canopyMeals
            canopyOtherNutrients
            if isCurrentDevicePrimaryHealthSource {
                canopyActivity
            }
            canopyDaySplit
            if !isCanopyDayToday {
                // At accessibility text sizes it is at the top instead.
                CanopyUsualTextOnly {
                    Button { canopy.sheet = .addToDay(canopyDay) } label: {
                        // Not a Label, whose icon a list draws in blue.
                        HStack(spacing: 9) {
                            Image(systemName: "plus")
                            Text("Add food")
                        }
                        .font(.headline)
                        .foregroundStyle(.white)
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
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Previous day", systemImage: "chevron.backward") { moveCanopyDay(by: -1) }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                // From yesterday the arrow already leads back in one tap.
                if isCanopyDayOlder {
                    Button("Today") { withAnimation(.snappy) { canopy.shownDay = nil } }.tint(.white)
                }
                Button("Next day", systemImage: "chevron.forward") { moveCanopyDay(by: 1) }
                    .disabled(isCanopyDayToday)
            }
        }
        .sensoryFeedback(.selection, trigger: canopyDay)
        .task(id: canopyDay) {
            guard isCurrentDevicePrimaryHealthSource else { return }
            await loadCanopyActivity(on: canopyDay)
        }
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

    private var isCanopyDayOlder: Bool {
        guard !isCanopyDayToday, let date = date(fromCentralDayIdentifier: canopyDay) else { return false }
        return !centralCalendar.isDateInYesterday(date)
    }

    /// Older days have their weekday as the title. Leaving it out here keeps the title centred beside the Today button.
    private var canopyDaySubtitle: String? {
        let date = date(fromCentralDayIdentifier: canopyDay)
        return isCanopyDayOlder
            ? date?.formatted(.dateTime.month(.wide).day())
            : date?.formatted(.dateTime.weekday(.wide).month(.wide).day())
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

    /// The foods a nutrient came from that day. They add up to the total the day shows.
    func canopyNutrientSources(_ nutrient: NutrientDefinition, on day: String) -> CanopyNutrientSources {
        let isToday = day == todayDayIdentifier
        return CanopyNutrientSources(
            nutrient, goal: goalForNutrient(nutrient.key, on: day), entries: isToday ? entries : entries(forDayIdentifier: day)
        ) { isToday ? entryValue(for: nutrient.key, in: $0) : $0.nutrientValues.nutrient(nutrient.key) ?? 0 }
    }

    var canopyNutrientFiller: CanopyNutrientFiller {
        CanopyNutrientFiller(add: addCanopyNutrients) { foods, nutrient in
            if await CanopyAIAccess.shared.runsHere() {
                let amounts = try await OnDeviceFoodEstimator.amounts(
                    of: nutrient.key, named: nutrient.name, unit: nutrient.unit,
                    in: foods.map { ($0.name, $0.question, $0.places.reduce(0) { $0 + $1.calories }) }
                )
                return zip(foods, amounts).compactMap { food, amount in amount.map { (food, $0) } }
            }
            let answers = try await canopySources.estimateText(CanopyNutrientFiller.question(foods, nutrient))
            return CanopyNutrientFiller.amounts(
                from: answers.map { ($0.food.name, $0.calories, $0.nutrients[nutrient.key]) }, for: foods
            )
        }
    }

    @ViewBuilder
    private var canopyHeaderNutrients: some View {
        let shown = activeNutrients.prefix(3)
        if !shown.isEmpty {
            CanopyHeaderNutrientStack {
                ForEach(shown) { nutrient in
                    let sources = canopyNutrientSources(nutrient, on: canopyDay)
                    CanopyNutrientButton(sources: sources, filler: canopyNutrientFiller) {
                        CanopyNutrientBar(
                            name: nutrient.name,
                            total: canopyNutrientTotal(nutrient.key),
                            goal: goalForNutrient(nutrient.key, on: canopyDay),
                            unit: nutrient.unit,
                            color: Canopy.nutrient(nutrient.key),
                            isOver: sources.isOver
                        )
                    }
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
                Text(isCanopyDayToday ? "Tap \(UIDevice.current.userInterfaceIdiom == .pad ? "Add" : "the plus button") to log your first meal." : "No food was logged this day.")
            }
            .listRowSeparator(.hidden)
        }
        // A screenshot being read is shown above the food.
        let isTop = !(isCanopyDayToday && nutritionScreenshotDetector.isActive)
        ForEach(meals, id: \.group.id) { meal in
            CanopyMealGap(isFirst: isTop && meal.group == meals.first?.group)
            CanopyMealHeading(meal: CanopyMealNutrients(
                meal: meal.group,
                calories: meal.entries.reduce(0) { $0 + $1.calories },
                amounts: activeNutrients.map { nutrient in
                    .init(
                        nutrient: nutrient,
                        total: meal.entries.reduce(0) { $0 + entryValue(for: nutrient.key, in: $1) },
                        goal: goalForNutrient(nutrient.key, on: canopyDay)
                    )
                }
            ))
            // Changing an amount changes the usual ID, which would close the serving sheet from under it.
            ForEach(meal.entries, id: \.primaryEntry?.id) { food in
                let isLast = food.primaryEntry?.id == meal.entries.last?.primaryEntry?.id
                if food.servingCount > 1 {
                    // The logs are always in the list, a sliver while hidden. Rows a list adds or removes fade in over
                    // the page, which broke the card apart while they opened.
                    let logs = food.entries.sorted { $0.createdAt < $1.createdAt }
                    let isOpen = isShowingLogs(of: food)
                    canopyFoodRow(food)
                        .canopyUnfoldingCardRow(isOpen: isOpen, of: logs.count, endsCard: isLast)
                    ForEach(Array(logs.enumerated()), id: \.element.id) { index, log in
                        canopyLogRow(log)
                            .canopyUnfoldingCardRow(isOpen: isOpen, log: index, of: logs.count, endsCard: isLast)
                    }
                } else {
                    canopyFoodRow(food)
                        .canopyMealCardRow(isLast ? .bottom : .middle)
                }
            }
        }
    }

    private func canopyFoodRow(_ food: FoodLogDisplayEntry) -> some View {
        CanopyLoggedFoodRow(
            name: food.name,
            logs: canopyLogs(of: food),
            serving: food.servingCount == 1 ? food.primaryEntry.flatMap(canopyServing) : nil,
            calories: food.calories,
            opensAmount: food.primaryEntry?.loggedRecipe == nil,
            onEdit: { food.servingCount > 1 ? toggleLogs(of: food) : editCanopyEntry(food.primaryEntry) }
        ) { amount in
            if let entry = food.primaryEntry { changeCanopyAmount(of: entry, to: amount) }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: food.servingCount == 1) {
            if food.servingCount > 1 {
                Button("Delete all", role: .destructive) { deleteCanopyEntries(food.entries) }
                    .tint(.red)
            } else {
                Button("Delete", systemImage: "trash", role: .destructive) { deleteCanopyEntries(food.entries) }
                    .tint(.red)
            }
        }
        .contextMenu {
            Button("Log again", systemImage: "plus") { logCanopyFoodAgain(food) }
            if food.servingCount == 1 {
                Button("Edit", systemImage: "pencil") { editCanopyEntry(food.primaryEntry) }
            }
            Button(food.servingCount > 1 ? "Delete all" : "Delete", systemImage: "trash", role: .destructive) {
                deleteCanopyEntries(food.entries)
            }
            .tint(.red)
        }
    }

    /// One time a food was logged, under the row it shares with the others.
    private func canopyLogRow(_ entry: MealEntry) -> some View {
        CanopyLoggedFoodRow(
            name: entry.name,
            time: entry.createdAt.formatted(date: .omitted, time: .shortened),
            serving: canopyServing(of: entry),
            calories: entry.calories,
            opensAmount: entry.loggedRecipe == nil,
            onEdit: { editCanopyEntry(entry) }
        ) { changeCanopyAmount(of: entry, to: $0) }
        .padding(.leading, 14)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button("Delete", systemImage: "trash", role: .destructive) { deleteCanopyEntries([entry]) }
                .tint(.red)
        }
        .contextMenu {
            Button("Edit", systemImage: "pencil") { editCanopyEntry(entry) }
            Button("Delete", systemImage: "trash", role: .destructive) { deleteCanopyEntries([entry]) }
                .tint(.red)
        }
    }

    private func isShowingLogs(of food: FoodLogDisplayEntry) -> Bool {
        food.servingCount > 1 && food.entries.contains { canopy.foodsShowingLogs.contains($0.id) }
    }

    private func toggleLogs(of food: FoodLogDisplayEntry) {
        Haptics.selection()
        let ids = food.entries.map(\.id), isOpen = isShowingLogs(of: food)
        withAnimation(.smooth(duration: 0.32)) {
            // By every log, so the food stays open when one of them is deleted.
            if isOpen { canopy.foodsShowingLogs.subtract(ids) } else { canopy.foodsShowingLogs.formUnion(ids) }
        }
    }

    func logCanopyFoodAgain(_ food: FoodLogDisplayEntry) {
        // Several logs of a food can differ, so the latest one is repeated.
        guard let entry = food.entries.max(by: { $0.createdAt < $1.createdAt }) else { return }
        Haptics.selection()
        canopy.sheet = .logAgain(entry)
    }

    private func editCanopyEntry(_ entry: MealEntry?) {
        editingEntry = entry
        Haptics.selection()
    }

    /// The amount that can be changed right on the row.
    private func canopyServing(of entry: MealEntry) -> CanopyLoggedFoodRow.Serving? {
        if let recipe = entry.loggedRecipe { return .init(amount: recipe.servingAmount, unit: recipe.servingUnit, calories: Double(entry.calories)) }
        guard let amount = entry.servingAmount, let unit = entry.servingUnit else { return nil }
        return .init(amount: amount, unit: unit, calories: entry.exactNutrition?.calories ?? Double(entry.calories))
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

    /// What several logs of the same food add up to, or how many there are when their amounts can't be added.
    private func canopyLogs(of food: FoodLogDisplayEntry) -> CanopyLoggedFoodRow.Logs? {
        guard food.servingCount > 1 else { return nil }
        let total = Self.canopyTotalAmount(of: food.entries).map { CanopyUnit($0.unit).text($0.amount) }
        return .init(count: food.servingCount, amount: total ?? "\(food.servingCount) logs", isOpen: isShowingLogs(of: food))
    }

    // MARK: - Nutrients

    @ViewBuilder
    private var canopyOtherNutrients: some View {
        let others = activeNutrients.dropFirst(3)
        if !others.isEmpty {
            CanopySectionTitle(title: "Other nutrients")
            ForEach(others) { CanopyNutrientRow(sources: canopyNutrientSources($0, on: canopyDay), filler: canopyNutrientFiller) }
        }
    }

    // MARK: - Activity

    @ViewBuilder
    private var canopyActivity: some View {
        // Workouts left out are still listed, so they can be counted again.
        let own = isCanopyDayToday ? exercises : exercises(forDayIdentifier: canopyDay)
        let past = isCanopyDayToday ? nil : canopy.dayActivity[canopyDay]
        let logged = own + (isCanopyDayToday ? originalTodayHealthWorkouts : past?.workouts ?? [])
        let changes = healthWorkoutChanges
        // Without a saved total for the day, there is no walking number to show.
        let burn = isCanopyDayToday ? nil : canopyDayBurn(on: canopyDay)
        let steps = isCanopyDayToday ? stepActivityService.todayStepCount : burn == nil ? 0 : past?.steps ?? 0
        let walking = isCanopyDayToday ? effectiveActivityCaloriesToday : burn?.walking ?? 0
        let total = changes.applied(to: logged).reduce(0) { $0 + $1.calories } + (steps > 0 ? walking : 0)
        let hasActivity = !logged.isEmpty || steps > 0
        // Always there today, as exercise is added from its heading.
        if hasActivity || isCanopyDayToday {
            if isCanopyDayToday {
                CanopyActivityHeading(calories: hasActivity ? total : nil) { isAddExerciseSheetPresented = true }
            } else {
                CanopySectionTitle(title: "Activity", detail: "\(total.formatted()) cal")
            }
            if !hasActivity, !isUsingSyncedHealthFallback {
                Text("Your workouts and steps show up here.")
                    .font(.subheadline)
                    .foregroundStyle(Canopy.secondary)
                    .listRowSeparator(.hidden)
            }
            ForEach(logged.sorted { $0.createdAt > $1.createdAt }) { exercise in
                let isOwn = own.contains { $0.id == exercise.id }
                let corrected = isOwn ? nil : changes.calories(for: exercise.id)
                let row = CanopyRow(
                    exercise.displayTitle,
                    subtitle: isOwn ? exercise.displayValue : exercise.canopyHealthDetail(corrected: corrected),
                    value: (corrected ?? exercise.calories).formatted(),
                    symbol: exercise.displayIconName
                )
                .opacity(corrected == 0 ? 0.55 : 1)
                Group {
                    if isOwn {
                        Button { canopy.sheet = .exercise(exercise) } label: { row }
                            .canopyTap(.plain)
                            .accessibilityHint("Edits this exercise")
                    } else if !isCanopyDayToday || shouldUseSyncedPrimaryHealthSource {
                        // A past day is already added up, and another device works out today's burn.
                        row.accessibilityElement(children: .combine)
                    } else {
                        Button { canopy.sheet = .healthWorkout(exercise) } label: { row }
                            .canopyTap(.plain)
                            .accessibilityHint("Changes how this workout counts")
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    if isOwn {
                        Button("Delete", systemImage: "trash", role: .destructive) { deleteCanopyExercise(exercise) }
                            .tint(.red)
                    }
                }
            }
            if steps > 0 {
                CanopyRow(
                    "Walking",
                    subtitle: "\(steps.formatted()) steps",
                    value: walking.formatted(),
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
        if !isCanopyDayToday { canopyDayBurnRow(on: canopyDay) }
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

/// Today's activity heading, with a button to add exercise.
private struct CanopyActivityHeading: View {
    /// Nil while there is no activity yet.
    let calories: Int?
    let onAdd: () -> Void

    var body: some View {
        CanopyStackingRow(spacing: 10, stackedSpacing: 10) {
            CanopyStackingRow(alignment: .firstTextBaseline, spacing: 8) {
                Text("Activity")
                    .font(.headline)
                    .foregroundStyle(Canopy.ink)
                    .accessibilityAddTraits(.isHeader)
                if let calories {
                    Text("\(calories.formatted()) cal")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Canopy.secondary)
                }
            }
            CanopyRowSpacer(minLength: 12)
            Button(action: onAdd) {
                HStack(spacing: 5) {
                    Image(systemName: "plus").font(.footnote.weight(.bold))
                    Text("Exercise").lineLimit(1)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Canopy.accent)
                .padding(.horizontal, 13)
                .frame(minHeight: 36)
                .glassEffect(.regular.interactive(), in: .capsule)
                // Easier to tap than it looks.
                .contentShape(.rect.inset(by: -4))
            }
            .canopyTap(.plain)
            .accessibilityLabel("Add exercise")
        }
        .listRowInsets(EdgeInsets(top: 20, leading: 20, bottom: 6, trailing: 20))
        .listRowSeparator(.hidden)
    }
}

/// A logged food: its name with the amount beside it, then calories. Tapping it changes the amount, with the rest
/// of the food one tap further. Without an amount to change, or for a recipe, it opens the food.
struct CanopyLoggedFoodRow: View {
    struct Serving {
        let amount: Double
        let unit: String
        /// Before rounding, so the calories shown while choosing an amount match what is saved.
        let calories: Double
    }

    /// Several logs of a food that share its row. Tapping it shows or hides them.
    struct Logs {
        let count: Int
        let amount: String
        let isOpen: Bool
    }

    let name: String
    var logs: Logs?
    /// Takes the name's place for one of those logs.
    var time: String?
    let serving: Serving?
    let calories: Int
    /// Tapping the row opens its amount. A recipe opens its page instead, where its ingredients are.
    let opensAmount: Bool
    let onEdit: () -> Void
    /// Only the amount. The unit is changed by editing the food.
    let onAmount: (Double) -> Void

    @State private var wantsAmount = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var tapOpensAmount: Bool { opensAmount && serving != nil }

    private func tap() {
        guard tapOpensAmount else { return onEdit() }
        Haptics.selection()
        wantsAmount = true
    }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize { stacked } else { line }
        }
        .frame(minHeight: 24)
        .background {
            // The gaps between the words belong to the food too.
            Button(action: tap) { Color.clear.contentShape(.rect) }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func editing(_ text: Text) -> some View {
        if let logs {
            // Opening is answer enough. Dimming only the words looked like a flicker.
            Button(action: tap) {
                text.overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                    if let text = layouts.first, let place = CanopyArrowMark.frame(in: text.layout) {
                        GeometryReader { proxy in
                            let origin = proxy[text.origin]
                            Image(systemName: "chevron.down")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Canopy.accent)
                                .rotationEffect(.degrees(logs.isOpen ? -180 : 0))
                                .position(x: origin.x + place.midX, y: origin.y + place.midY)
                        }
                    }
                }
            }
            .buttonStyle(CanopySteadyButton())
        } else {
            Button(action: tap) { text }.buttonStyle(.plain)
        }
    }

    private var nameText: Text {
        if let time { return Text(time).font(.subheadline).monospacedDigit().foregroundStyle(Canopy.ink) }
        return Text(name).font(.body).foregroundStyle(Canopy.ink)
    }

    private var hint: String {
        if let logs { return logs.isOpen ? "Hides the logs" : "Shows \(logs.count) logs" }
        return tapOpensAmount ? "Changes the amount" : "Edits this food"
    }

    private var title: some View { labeled(nameText) }

    private func labeled(_ text: Text) -> some View {
        editing(text)
            .accessibilityLabel(time.map { "\(name), \($0)" } ?? name)
            .accessibilityValue([logs?.amount, "\(calories.formatted()) calories"].compactMap(\.self).joined(separator: ", "))
            .accessibilityHint(hint)
    }

    private func servingButton(_ serving: Serving, look: CanopyServingButton.Look) -> some View {
        CanopyServingButton(
            name: name,
            amount: serving.amount,
            unit: serving.unit,
            caloriesPerUnit: serving.calories / max(serving.amount, 0.01),
            requiresConfirmation: true,
            look: look,
            request: $wantsAmount,
            onEdit: tapOpensAmount ? onEdit : nil
        ) { if $0 != serving.amount { onAmount($0) } }
    }

    @ViewBuilder
    private var amount: some View {
        if let serving {
            servingButton(serving, look: .beside)
        } else if let logs {
            editing(amount(of: logs))
                .accessibilityHidden(true)
        }
    }

    private var total: some View {
        editing(Text(calories.formatted())
            .font(time == nil ? .body : .subheadline)
            .monospacedDigit()
            .foregroundStyle(time == nil ? Canopy.ink : Canopy.secondary))
            .lineLimit(1)
            .accessibilityHidden(true)
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 2) {
            title.multilineTextAlignment(.leading)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                amount
                Spacer(minLength: 0)
                total.layoutPriority(1)
            }
        }
    }

    private func amount(of logs: Logs) -> Text {
        let words = Text(logs.amount.replacingOccurrences(of: " ", with: "\u{00A0}"))
            .font(.subheadline).monospacedDigit().foregroundStyle(Canopy.secondary)
        // Only holds the place. The arrow drawn over it can turn, which one in a text can't.
        let arrow = Text(Image(systemName: "chevron.down"))
            .font(.caption2.weight(.semibold)).foregroundStyle(.clear).customAttribute(CanopyArrowMark())
        return Text("\(words)\u{00A0}\u{00A0}\(arrow)")
    }

    /// The name with its amount after the last word, however many lines the name takes.
    private var nameAndAmount: Text {
        if let logs { return Text("\(nameText)  \(amount(of: logs))") }
        guard let words = serving.map({ CanopyUnit($0.unit).text($0.amount) }) else { return nameText }
        // Its own words stay together on one line.
        let amount = Text(words.replacingOccurrences(of: " ", with: "\u{00A0}"))
            .font(.subheadline)
            .monospacedDigit()
            .foregroundStyle(Canopy.secondary)
            .customAttribute(CanopyAmountWords())
        return Text("\(nameText)  \(amount)")
    }

    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            labeled(nameAndAmount)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                    // The amount is drawn with the name; its button lies over those words.
                    if let serving, let text = layouts.first, let words = CanopyAmountWords.frame(in: text.layout) {
                        GeometryReader { proxy in
                            let origin = proxy[text.origin]
                            servingButton(serving, look: .over)
                                .fixedSize()
                                .position(x: origin.x + words.midX, y: origin.y + words.midY)
                        }
                    }
                }
            // Keeps the amount from reading as part of the calories.
            Spacer(minLength: 32)
            total.layoutPriority(1)
        }
    }
}

private struct CanopySteadyButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.contentShape(.rect) }
}

/// Marks the amount inside a food's name, to find where it was drawn.
private nonisolated struct CanopyAmountWords: TextAttribute {}

/// Marks the place of the arrow on a food with several logs.
private nonisolated struct CanopyArrowMark: TextAttribute {}

private nonisolated extension TextAttribute {
    static func frame(in layout: Text.Layout) -> CGRect? {
        var frame: CGRect?
        for line in layout {
            for run in line where run[Self.self] != nil {
                let bounds = run.typographicBounds.rect
                frame = frame?.union(bounds) ?? bounds
            }
        }
        return frame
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
