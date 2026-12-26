import SwiftUI

/// Search on navy, with the barcode and camera buttons beside it.
struct CanopySearchBar: View {
    @Binding var text: String
    var isTyping: FocusState<Bool>.Binding
    let onSubmit: () -> Void
    let onBarcode: () -> Void
    let onPhoto: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    private var isLocked: Bool { CanopyAIAccess.shared.isLocked }
    @Environment(\.canopyPad) private var pad

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Canopy.headSecondary)
                    .accessibilityHidden(true)
                TextField(
                    "Search",
                    text: $text,
                    prompt: Text(typeSize.isAccessibilitySize ? "Search" : isLocked ? "Search foods" : "Search or describe").foregroundStyle(Canopy.headSecondary)
                )
                .canopyKeyboardMatchesPhone()
                .foregroundStyle(.white)
                .focused(isTyping)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit(onSubmit)
                if !text.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                        .canopyTap(.plain)
                        .labelStyle(.iconOnly)
                        .foregroundStyle(Canopy.headSecondary)
                }
            }
            .buttonStyle(.plain)
            // The bar keeps its height, beside buttons that do too.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.leading, 14)
            .padding(.trailing, 14)
            .frame(height: typeSize.isAccessibilitySize ? 60 : 46)
            // Behind the field, not on it: glass makes a field dark, and its keyboard with it. The buttons' glass
            // is grouped without it, as a group draws its glass over what isn't on glass itself.
            .background { Color.clear.glassEffect(.regular.interactive(), in: .capsule) }

            // Large words need the whole bar once something is typed.
            if !typeSize.isAccessibilitySize || text.isEmpty {
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        Button("Scan a barcode", systemImage: "barcode.viewfinder", action: { Haptics.impact(.light); onBarcode() })
                            .labelStyle(CanopyRoundGlass())
                            .accessibilityLabel("Scan a barcode")
                        Button("Use a photo", systemImage: "camera", action: { Haptics.impact(.light); onPhoto() })
                            .labelStyle(CanopyRoundGlass())
                            .accessibilityLabel(isLocked ? "Use a photo, needs a subscription" : "Use a photo")
                    }
                }
                // Outside the glass group, which would melt it into the button.
                .overlay(alignment: .bottomTrailing) {
                    if isLocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Canopy.arc)
                            .frame(width: 20, height: 20)
                            .background(Canopy.head, in: .circle)
                            .offset(x: 3, y: 3)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        // In line with the foods on an iPad.
        .frame(maxWidth: pad == nil ? .infinity : CanopyPad.columnWidth)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .canopyAlwaysDark()
        // Outside the dark environment, so it is the same navy as the header below.
        .background(Canopy.head)
    }
}

private struct CanopyRoundGlass: LabelStyle {
    @Environment(\.dynamicTypeSize) private var typeSize

    func makeBody(configuration: Configuration) -> some View {
        let isLarge = typeSize.isAccessibilitySize
        configuration.icon
            .font(.system(size: isLarge ? 27 : 19, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: isLarge ? 60 : 46, height: isLarge ? 60 : 46)
            .glassEffect(.regular.interactive(), in: .circle)
            .contentShape(.circle)
    }
}

/// A food to pick on one line, with its serving always one tap away.
struct CanopyPickRow: View {
    let food: CanopyFood
    @Binding var picked: [CanopyPortion]
    /// Picking for a recipe, where any food can be in any unit, or none of it.
    var isIngredient = false
    /// A restaurant's food, in every size it comes in. `food` is the one offered or picked.
    var menuItem: CanopyMenuItem?
    /// Opens a recipe's page instead of picking it, so its ingredients can be adjusted first.
    var onOpenRecipe: ((Recipe) -> Void)?
    var place = CanopyCardPlace.middle

    @State private var isAskingAmount = false
    @Environment(\.canopyAmountDraft) private var amountDraft
    @Environment(\.dynamicTypeSize) private var typeSize

    private var index: Int? { picked.firstIndex { $0.id == food.id } }

    var body: some View {
        let portion = index.map { picked[$0] } ?? CanopyPortion(food)
        let isPicked = index != nil
        CanopyStackingRow(spacing: 12, stackedSpacing: 0) {
            Button(action: tap) {
                HStack(spacing: 9) {
                    if isPicked, !typeSize.isAccessibilitySize {
                        Image(systemName: "checkmark")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Canopy.pickedText)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(menuItem.map { $0.title(for: isPicked ? food : nil) } ?? food.name)
                            .foregroundStyle(isPicked ? Canopy.pickedText : Canopy.ink)
                            .multilineTextAlignment(.leading)
                            // Two, to tell similar foods apart.
                            .canopyLineLimit(2)
                        if food.isNew, let brand = food.source, !brand.isEmpty, menuItem?.isInMenu != true {
                            Text(brand)
                                .font(.subheadline)
                                .foregroundStyle(Canopy.secondary)
                                .canopyLineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    if opensRecipe {
                        if isPicked {
                            Text(portion.calories.formatted())
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(Canopy.servingText)
                        } else {
                            if food.hasTypedAmount {
                                Text("\(CanopyUnit(food.servingUnit).text(portion.amount)) · \(portion.calories.formatted())")
                                    .font(.subheadline)
                                    .monospacedDigit()
                                    .foregroundStyle(Canopy.secondary)
                            }
                            Image(systemName: "chevron.forward")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    if typeSize.isAccessibilitySize, isPicked || !opensRecipe {
                        // Shows that tapping the food adds it.
                        Image(systemName: isPicked ? "checkmark.circle.fill" : "plus.circle")
                            .font(.system(size: 34, weight: .medium))
                            .foregroundStyle(Canopy.accent)
                            .accessibilityHidden(true)
                    }
                }
                // Keeps names on two lines apart.
                .padding(.vertical, 3)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(food.name)
            .accessibilityValue("\(portion.calories.formatted()) calories")
            .accessibilityAddTraits(isPicked ? .isSelected : [])

            // A recipe's amount is set on its own page.
            if let menuItem, menuItem.sizes.count > 1, !isPicked {
                sizeMenu(menuItem)
                    .layoutPriority(1)
            } else if !opensRecipe {
                CanopyServingButton(
                    name: food.name,
                    amount: portion.amount,
                    // A picked food may have been typed in another unit than this row's.
                    unit: portion.food.servingUnit,
                    caloriesPerUnit: portion.food.calories / portion.food.servingAmount,
                    allowsZero: isIngredient,
                    requiresConfirmation: true,
                    look: isPicked ? .capsule : .quiet,
                    request: $isAskingAmount,
                    showsCalories: isPicked || food.isNew || food.hasTypedAmount,
                    onDraft: { amount in
                        amountDraft?.portion = amount.map { CanopyPortion(portion.food, amount: $0) }
                    },
                    servingSize: portion.food.servingAmount,
                    servingCount: portion.food.servingCount,
                    onChangeUnit: !(isIngredient ? portion.food.recipe == nil : portion.food.isNew) ? nil : { change in
                        var changed = portion
                        changed.changeUnit(change)
                        withAnimation(.snappy) {
                            if let index { picked[index] = changed } else { picked.append(changed) }
                        }
                    }
                ) { amount in
                    withAnimation(.snappy) {
                        if let index { picked[index].amount = amount } else { picked.append(CanopyPortion(food, amount: amount)) }
                    }
                }
                .layoutPriority(1)
            }
        }
        .canopyCardRow(place, vertical: 3, highlight: isPicked ? Canopy.pickedOnCard : .clear)
    }

    /// Where other foods have their amount. Choosing a size picks it.
    private func sizeMenu(_ item: CanopyMenuItem) -> some View {
        Menu {
            ForEach(item.sizes, id: \.food.id) { size in
                Button("\(size.label) · \(CanopyPortion(size.food).calories.formatted())") {
                    withAnimation(.snappy) { picked.append(CanopyPortion(size.food)) }
                    Haptics.selection()
                }
            }
        } label: {
            let label = item.sizes.first { $0.food.id == food.id }?.label ?? ""
            Text("\(Text(label).foregroundStyle(Canopy.accent))\(Text(" · \(CanopyPortion(food).calories.formatted())").foregroundStyle(Canopy.secondary))")
                .font(.subheadline)
                .monospacedDigit()
                .canopyLineLimit(1)
                .frame(minWidth: 44, minHeight: 44, alignment: typeSize.isAccessibilitySize ? .leading : .trailing)
                .contentShape(.rect)
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("Size of \(item.name)")
    }

    private var opensRecipe: Bool { onOpenRecipe != nil && food.recipe != nil }

    /// A recipe already picked is unpicked like any other food.
    private func tap() {
        if index == nil, let onOpenRecipe, let recipe = CanopyPortion(food).recipe {
            Haptics.impact(.light)
            onOpenRecipe(recipe)
        } else if index == nil, food.asksAmount, !food.hasTypedAmount {
            Haptics.impact(.light)
            isAskingAmount = true
        } else {
            toggle()
        }
    }

    private func toggle() {
        withAnimation(.snappy) {
            if let index { picked.remove(at: index) } else { picked.append(CanopyPortion(food)) }
        }
        Haptics.selection()
    }
}

/// Your saved foods, then other foods you logged, then the dining hall's, then a few common ones, then what AI finds.
struct CanopySearchResults<RowMenu: View>: View {
    let query: String
    let library: CanopyFoodLibrary
    let common: CanopyCommonSearch
    let ai: CanopyAISearch
    var isWaitingForConnection = false
    @Binding var picked: [CanopyPortion]
    var isIngredient = false
    /// The dining hall menu being looked at, when it is turned on.
    var diningMenu: (title: String, foods: [CanopyFood])?
    let onAskAI: () -> Void
    /// Asks for a Pro estimate of the same words.
    var onGetPro: () -> Void = {}
    var onOpenRecipe: ((Recipe) -> Void)?
    @ViewBuilder let rowMenu: (CanopyFood) -> RowMenu

    var body: some View {
        let calories = CanopyTypedCalories(query)
        let words = CanopyTypedCalories.words(in: query)
        let typed = CanopyTypedAmount(words)
        let mine = CanopyFoodLibrary.ownMatches(library.foods, query: words, typed: typed)
        let plain = CanopyFoodLibrary.setting(typed, on: common.foods)
        if let calories { row(calories.asFood, place: .alone) }
        if mine.recentComesFirst {
            recentSection(mine)
            savedSection(mine)
        } else {
            savedSection(mine)
            recentSection(mine)
        }
        // Right below the food when you already have it, since search doesn't ask by itself then.
        let served = diningMenu.map { CanopyFoodLibrary.matches($0.foods, query: words, typed: typed) } ?? []
        let hasFood = CanopyFoodLibrary.hasFood(named: query, in: mine.saved + mine.recent + served)
        if hasFood { aiSection }
        if let diningMenu, !served.isEmpty {
            CanopyFoodHeading(title: "PCC menu", symbol: "fork.knife", detail: diningMenu.title)
            let hidesSome = served.count > 3 && !common.showsAllServed
            rows(served.prefix(hidesSome ? 3 : served.count), endsCard: !hidesSome)
            if hidesSome { showMore { common.showsAllServed = true } }
        }
        let menu = common.menu.map { $0.setting(typed) }
        if let restaurant = common.menuOf {
            CanopyFoodHeading(title: "Restaurants", symbol: "fork.knife")
            menuRow(restaurant, place: common.isMenuOpen && !menu.isEmpty ? .middle : .last)
            if common.isMenuOpen { rows(menu[...]) }
        } else if !menu.isEmpty {
            CanopyFoodHeading(title: "Restaurants", symbol: "fork.knife")
            let hidesSome = menu.count > 3 && !common.showsAllMenu
            rows(menu.prefix(hidesSome ? 3 : menu.count), endsCard: !hidesSome)
            if hidesSome { showMore { common.showsAllMenu = true } }
        }
        if !plain.isEmpty {
            CanopyFoodHeading(title: "Common foods", symbol: "magnifyingglass")
            let hidesSome = plain.count > 3 && !common.showsAllFoods
            rows(plain.prefix(hidesSome ? 3 : plain.count), endsCard: !hidesSome)
            if hidesSome { showMore { common.showsAllFoods = true } }
        } else if common.state == .loading, mine.saved.isEmpty, mine.recent.isEmpty, served.isEmpty, ai.state == .idle {
            waiting("Searching…")
        }
        if !hasFood { aiSection }
        if common.needsCredit {
            // Its license asks for this wherever its foods are shown.
            Link("Food data from OpenNutrition", destination: CommonFoods.website)
                .font(.footnote)
                .foregroundStyle(Canopy.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder
    private func savedSection(_ mine: CanopyOwnMatches) -> some View {
        if !mine.saved.isEmpty {
            CanopyFoodHeading(title: "Saved", symbol: "bookmark")
            let limit = mine.savedLimit
            let hidesSome = mine.saved.count > limit && !common.showsAllSaved
            rows(mine.saved.prefix(hidesSome ? limit : mine.saved.count), endsCard: !hidesSome)
            if hidesSome { showMore { common.showsAllSaved = true } }
        }
    }

    @ViewBuilder
    private func recentSection(_ mine: CanopyOwnMatches) -> some View {
        if !mine.recent.isEmpty {
            CanopyFoodHeading(title: "Recent", symbol: "clock")
            let limit = mine.recentLimit
            let hidesSome = mine.recent.count > limit && !common.showsAllRecent
            rows(mine.recent.prefix(hidesSome ? limit : mine.recent.count), endsCard: !hidesSome)
            if hidesSome { showMore { common.showsAllRecent = true } }
        }
    }

    private func menuRow(_ restaurant: String, place: CanopyCardPlace) -> some View {
        Button {
            Haptics.impact(.light)
            withAnimation(.snappy) { common.isMenuOpen.toggle() }
        } label: {
            HStack {
                Text("\(restaurant) menu").foregroundStyle(Canopy.ink)
                Spacer(minLength: 8)
                Image(systemName: common.isMenuOpen ? "chevron.down" : "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .canopyTap(.plain)
        .canopyCardRow(place)
        .accessibilityValue(common.isMenuOpen ? "Open" : "Closed")
    }

    private func showMore(_ action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy, action) } label: {
            Text("Show more")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Canopy.accent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
        }
        .canopyTap(.plain)
        .canopyCardRow(.last, vertical: 0)
    }

    private func rows(_ items: ArraySlice<CanopyMenuItem>, endsCard: Bool = true) -> some View {
        ForEach(items) { row($0, place: endsCard && $0.id == items.last?.id ? .last : .middle) }
    }

    private func rows(_ foods: ArraySlice<CanopyFood>, endsCard: Bool = true) -> some View {
        ForEach(foods) { row($0, place: endsCard && $0.id == foods.last?.id ? .last : .middle) }
    }

    private func row(_ item: CanopyMenuItem, place: CanopyCardPlace) -> some View {
        let food = item.sizes.first { size in picked.contains { $0.id == size.food.id } }?.food ?? item.usual
        return CanopyPickRow(food: food, picked: $picked, isIngredient: isIngredient, menuItem: item, place: place).contextMenu { rowMenu(food) }
    }

    @ViewBuilder
    private var aiSection: some View {
        switch ai.state {
        case .idle:
            Button(action: onAskAI) {
                HStack {
                    Label("Ask AI", systemImage: "sparkles")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Canopy.accent)
                    Spacer(minLength: 8)
                    CanopyAIStatus()
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .canopyTap(.plain)
            .canopyCardRow(.alone, vertical: 0)
        case .loading:
            CanopyFoodHeading(title: "From AI", symbol: "sparkles")
            waiting(isWaitingForConnection ? "Waiting for a connection…" : "Looking up the nutrition…")
                .canopyCardRow(.last)
        case let .failed(message):
            CanopyFoodHeading(title: "From AI", symbol: "sparkles")
            Text(message).font(.subheadline).foregroundStyle(Canopy.secondary).canopyCardRow(.middle)
            Button("Try again", action: onAskAI)
                .canopyTap(.borderless)
                .foregroundStyle(Canopy.accent)
                .canopyCardRow(.last)
        case .loaded:
            CanopyFoodHeading(title: "From AI", symbol: "sparkles")
            if ai.foods.contains(where: \.isEstimatedHere) {
                CanopyPhoneSourceRow(source: .estimate, onSubscribe: onGetPro).canopyCardRow(.middle)
            } else if CanopyAIAccess.shared.freeLeft != nil, ai.foods.contains(where: { !$0.describeIDs.isEmpty }) {
                Text("Uses one \(CanopyAIAccess.shared.phone == .missing ? "free try" : "\(CanopyPro.name) estimate") only when you log a result.")
                    .font(.footnote).foregroundStyle(Canopy.secondary).canopyCardRow(.middle)
            }
            let left = ai.foods.filter { food in !picked.contains { $0.id == food.id } }
            let offersAll = ai.foods.count > 1 && !left.isEmpty
            rows(ai.foods[...], endsCard: !offersAll)
            if offersAll {
                Button("Add all \(ai.foods.count)") {
                    Haptics.impact(.light)
                    withAnimation(.snappy) { picked += left.map { CanopyPortion($0) } }
                }
                .foregroundStyle(Canopy.accent)
                .canopyCardRow(.last, vertical: 10)
            }
        }
    }

    private func row(_ food: CanopyFood, place: CanopyCardPlace) -> some View {
        CanopyPickRow(food: food, picked: $picked, isIngredient: isIngredient, onOpenRecipe: onOpenRecipe, place: place).contextMenu { rowMenu(food) }
    }

    private func waiting(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text).foregroundStyle(Canopy.secondary)
        }
        .listRowSeparator(.hidden)
    }
}

/// A restaurant's food, in every size it comes in.
struct CanopyMenuItem: Identifiable {
    /// Without the restaurant.
    let name: String
    /// The restaurant's name is already above it.
    let isInMenu: Bool
    var sizes: [(label: String, food: CanopyFood)]
    var usual: CanopyFood

    var id: String { sizes[0].food.id }

    init(_ item: CommonFoods.Sizes, isInMenu: Bool) {
        name = item.entries[0].name
        self.isInMenu = isInMenu
        // "Large (1/8 pizza)" is "Large", unless that says two things.
        let short = item.entries.map { $0.size.components(separatedBy: " (")[0] }
        let labels = Set(short).count == short.count ? short : item.entries.map(\.size)
        sizes = zip(labels, item.entries).map { ($0, CanopyFood($1, size: item.entries.count > 1 ? $0 : "")) }
        usual = sizes[item.usual].food
    }

    /// Says which size, once one is picked.
    func title(for picked: CanopyFood?) -> String {
        guard sizes.count > 1, let label = sizes.first(where: { $0.food.id == picked?.id })?.label else { return name }
        return "\(name), \(label.lowercased())"
    }

    /// In the amount typed.
    func setting(_ typed: CanopyTypedAmount?) -> CanopyMenuItem {
        guard let typed else { return self }
        var item = self
        item.sizes = sizes.map { ($0.label, typed.applied(to: $0.food) ?? $0.food) }
        item.usual = typed.applied(to: usual) ?? usual
        return item
    }
}

/// Common and restaurant foods for the text being typed. They come with the app; the online database is only asked when they have nothing.
@Observable
final class CanopyCommonSearch {
    enum State { case idle, loading, loaded }

    private(set) var foods: [CanopyFood] = []
    private(set) var menu: [CanopyMenuItem] = []
    /// The restaurant whose whole menu `menu` is.
    private(set) var menuOf: String?
    private(set) var needsCredit = false
    private(set) var state = State.idle
    var showsAllSaved = false
    var showsAllRecent = false
    var showsAllFoods = false
    var showsAllMenu = false
    var showsAllServed = false
    var isMenuOpen = false
    private var cache: [String: [CanopyFood]] = [:]

    /// What to look up for the text: the food without how much of it, so changing the amount doesn't search again.
    static func words(in query: String) -> String {
        let query = CanopyTypedCalories.words(in: query)
        guard let food = CanopyTypedAmount(query)?.food, food.count >= 3 else { return query }
        return food
    }

    func search(_ text: String) async {
        let key = text.lowercased()
        guard key.count >= 3 else {
            show(CommonFoods.Results())
            state = .idle
            return
        }
        let results = await CommonFoods.results(for: key)
        guard !Task.isCancelled else { return }
        show(results)
        guard results.isEmpty else {
            state = .loaded
            return
        }
        if let known = cache[key] {
            foods = known
            state = .loaded
            return
        }
        state = .loading
        do {
            // Waits for a pause in typing.
            try await Task.sleep(for: .milliseconds(450))
            let matches = try await GenericFoodSearch().search(text)
            try Task.checkCancellation()
            foods = matches.map { CanopyFood($0) }
            cache[key] = foods
            state = .loaded
        } catch {
            guard !Task.isCancelled else { return }
            // Offline, your own foods and AI's message are enough.
            foods = []
            state = .loaded
        }
    }

    func showLessOfYourFoods() {
        showsAllSaved = false
        showsAllRecent = false
    }

    private func show(_ results: CommonFoods.Results) {
        foods = results.foods.map { CanopyFood($0) }
        menu = results.restaurantFoods.map { CanopyMenuItem($0, isInMenu: results.isMenu) }
        menuOf = results.isMenu ? results.restaurant : nil
        needsCredit = !results.isEmpty
        showLessOfYourFoods()
        showsAllFoods = false
        showsAllMenu = false
        showsAllServed = false
        isMenuOpen = false
    }
}

extension CanopyFood {
    /// `size` is named when the food comes in several.
    init(_ entry: CommonFoods.Entry, size: String = "") {
        // "McDonald's Big Mac" still says where it's from once logged.
        let restaurant = entry.brand.isEmpty || entry.name.hasPrefix(entry.brand) ? "" : entry.brand + " "
        self.init(
            id: entry.id, name: restaurant + entry.name + (size.isEmpty ? "" : ", " + size.lowercased()), source: entry.brand.isEmpty ? nil : entry.brand,
            calories: 0, nutrients: [:], servingAmount: entry.amount, servingUnit: entry.unit, origin: .packaged
        )
        calories = entry.calories
        nutrients = entry.nutrients
        metricServing = (entry.metricAmount, entry.metricUnit)
        menuName = entry.brand.isEmpty ? nil : entry.name
    }
}

extension CanopyFood {
    /// The database gives 100 g. Offer 4 oz, or one large egg.
    init(_ match: GenericFoodSearch.Match) {
        let isEgg = GenericFoodSearch.words(match.name).first == "egg" && match.name.localizedCaseInsensitiveContains("whole")
        let grams = isEgg ? 50.0 : 4 * 28.3495
        self.init(
            id: "usda-\(match.id)", name: match.name, calories: 0, nutrients: [:],
            servingAmount: isEgg ? 1 : 4, servingUnit: isEgg ? "egg" : "oz", origin: .packaged
        )
        calories = Double(match.calories) * grams / 100
        nutrients = match.nutrients.mapValues { Double($0) * grams / 100 }
    }
}

/// What AI makes of the text, asked for with the search key unless you already have the food, or with its button.
@Observable
final class CanopyAISearch {
    enum State: Equatable { case idle, loading, loaded, failed(String) }

    private(set) var foods: [CanopyFood] = []
    private(set) var state = State.idle
    private var query = ""
    private var task: Task<Void, Never>?

    static func shouldPreview(_ text: String, matches: Int, exact: Bool, left: Int?) -> Bool {
        guard let left, left > 0, matches <= 2, !exact, CanopyTypedCalories(text) == nil else { return false }
        return CanopyCommonSearch.words(in: text).filter { $0.isLetter }.count >= 3
    }

    @MainActor
    func preview(_ text: String, library: CanopyFoodLibrary, common: CanopyCommonSearch,
                 with estimate: @escaping (String) async throws -> [CanopyPortion]) async {
        guard common.state == .loaded, common.menuOf == nil, state == .idle,
              let left = CanopyAIAccess.shared.freeLeft, left > 0 else { return }
        let words = CanopyTypedCalories.words(in: text)
        let mine = CanopyFoodLibrary.ownMatches(library.foods, query: words, typed: CanopyTypedAmount(words))
        let foods = mine.saved + mine.recent + common.foods + common.menu.map { $0.usual }
        guard Self.shouldPreview(text, matches: foods.count, exact: CanopyFoodLibrary.hasFood(named: text, in: foods), left: left) else { return }
        try? await Task.sleep(for: .milliseconds(700))
        guard !Task.isCancelled, state == .idle, (CanopyAIAccess.shared.freeLeft ?? 0) > 0 else { return }
        ask(text, byItself: true, with: estimate)
    }

    /// - Parameter byItself: Nobody pressed anything, so a failure goes back to the button instead of saying so.
    func ask(_ text: String, byItself: Bool = false, with estimate: @escaping (String) async throws -> [CanopyPortion]) {
        if text == query, state == .loading || state == .loaded { return }
        task?.cancel()
        query = text
        foods = []
        state = .loading
        task = Task {
            do {
                let portions = try await estimate(text)
                guard !Task.isCancelled else { return }
                foods = portions.map { portion in
                    var food = portion.food
                    food.usualAmount = portion.amount
                    return food
                }
                state = foods.isEmpty ? byItself ? .idle : .failed("AI couldn't find a food in that. Try adding the brand or the amount.") : .loaded
                if !foods.isEmpty { Haptics.notification(.success) }
            } catch {
                guard !Task.isCancelled else { return }
                // Only messages written for people; system errors can be a page of server text.
                if error is CanopyLookupMoved {
                    reset()
                    return
                }
                state = byItself ? .idle : .failed((error as? AITextMealError)?.errorDescription ?? (error as? AIJobError)?.message ?? (error as? OnDeviceEstimateError)?.message ?? "AI couldn't be reached. Check your connection and try again.")
            }
        }
    }

    /// Replaces the answer with a better one for the same words.
    func askAgain(with estimate: @escaping (String) async throws -> [CanopyPortion]) {
        let text = query
        guard !text.isEmpty else { return }
        query = ""
        ask(text, with: estimate)
    }

    /// An answer belongs to the words it was asked about.
    func textChanged(to text: String) {
        guard text != query else { return }
        task?.cancel()
        reset()
    }

    private func reset() {
        query = ""
        foods = []
        state = .idle
    }
}
