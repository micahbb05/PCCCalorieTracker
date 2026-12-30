import SwiftUI

/// Search on navy, with barcode inside it and one button beside it.
struct CanopySearchBar: View {
    @Binding var text: String
    let common: CanopyCommonSearch
    @Binding var isTyping: Bool
    let onSubmit: () -> Void
    let onBarcode: () -> Void
    let onPhoto: () -> Void
    /// Takes the camera's place, where the plus is the camera.
    var onManual: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize
    private var isLocked: Bool { CanopyAIAccess.shared.isLocked }
    @Environment(\.canopyPad) private var pad
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        field
            .padding(.horizontal, 16)
            .frame(maxWidth: pad == nil ? .infinity : CanopyPad.columnWidth)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            .padding(.bottom, 10)
            .canopyAlwaysDark()
            .background(Canopy.head)
            .task {
                await common.prepareRestaurants()
                if !Task.isCancelled, common.scope == nil, let filter = common.filter(in: text) {
                    common.scope = filter.brand
                    text = filter.rest
                }
            }
    }

    private var photoButton: some View {
        Button("Use a photo", systemImage: "camera", action: { Haptics.impact(.light); onPhoto() })
            .labelStyle(CanopyRoundGlass())
            .accessibilityLabel(isLocked ? "Use a photo, needs a subscription" : "Use a photo")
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

    /// Clearing takes its place once something is typed, and a restaurant's menu has no barcodes.
    private var showsBarcode: Bool { text.isEmpty && common.scope == nil }

    private var field: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                if let brand = common.scope {
                    Button {
                        common.scope = nil
                        isTyping = true
                    } label: {
                        HStack(spacing: 5) {
                            Text(brand).lineLimit(1).minimumScaleFactor(0.85)
                            Image(systemName: "xmark").font(.caption.bold())
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Canopy.arc)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 32)
                        .background(Canopy.headTrack, in: .capsule)
                        .frame(maxWidth: 165, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .accessibilityLabel("Remove \(brand) filter")
                    .transition(.opacity)
                } else {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Canopy.headSecondary)
                        .accessibilityHidden(true)
                }
                CanopySearchInput(
                    text: $text, focused: $isTyping, common: common,
                    prompt: common.scope.map { common.isRestaurant($0) ? "Search menu" : "Search foods" } ?? (typeSize.isAccessibilitySize ? "Search" : isLocked ? "Search foods" : "Search or describe"),
                    submit: onSubmit
                )
                .canopyKeyboardMatchesPhone()
                .frame(maxWidth: .infinity)
                if !text.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                        .canopyTap(.plain)
                        .labelStyle(.iconOnly)
                        .foregroundStyle(Canopy.headSecondary)
                } else if showsBarcode {
                    Button { Haptics.impact(.light); onBarcode() } label: {
                        Image(systemName: "barcode.viewfinder")
                            .font(.system(size: typeSize.isAccessibilitySize ? 27 : 19, weight: .medium))
                            .foregroundStyle(.white)
                            // The full height of the bar, so a tap near it doesn't open the keyboard.
                            .frame(width: 48)
                            .frame(maxHeight: .infinity)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Scan a barcode")
                }
            }
            .buttonStyle(.plain)
            // The bar keeps its height, beside a button that does too.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.leading, common.scope == nil ? 14 : 6)
            .padding(.trailing, showsBarcode ? 4 : 14)
            .frame(height: typeSize.isAccessibilitySize ? 60 : 46)
            // Behind the field, not on it: glass makes a field dark, and its keyboard with it.
            .background { Color.clear.glassEffect(.regular.interactive(), in: .capsule) }

            // Large words need the whole bar once something is typed.
            if common.scope == nil && (!typeSize.isAccessibilitySize || text.isEmpty) {
                Group {
                    if let onManual {
                        Button("Enter manually", systemImage: "square.and.pencil", action: { Haptics.impact(.light); onManual() })
                            .labelStyle(CanopyRoundGlass())
                            .accessibilityLabel("Enter manually")
                    } else {
                        photoButton
                    }
                }
                .transition(.opacity)
            }
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: common.scope)
    }
}

/// Replace the restaurant prefix in the live editor as well as the search model.
/// The next keystroke must start from the remaining dish, even during rapid typing.
private struct CanopySearchInput: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    let common: CanopyCommonSearch
    let prompt: String
    let submit: () -> Void
    var theme = CanopyThemeStore.shared.theme

    final class Field: UITextField, UITextFieldDelegate {
        var input: CanopySearchInput?
        var theme: CanopyTheme?

        @objc func edited() {
            guard let input, markedTextRange == nil else { return }
            let value = text ?? ""
            if let rest = input.common.completeName(with: value) {
                text = rest
                input.text = rest
            } else if let filter = input.common.filter(in: value),
               input.common.scope == nil || input.common.scope == filter.brand {
                text = filter.rest
                input.common.scope = filter.brand
                input.common.typedName = String(value.dropLast(filter.rest.count))
                input.text = filter.rest
            } else {
                input.text = value
            }
        }

        override func deleteBackward() {
            guard !hasText, let input, let brand = input.common.scope else {
                super.deleteBackward()
                return
            }
            input.common.scope = nil
            text = brand
            input.text = brand
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            if let input, !input.focused { input.focused = true }
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            if let input, input.focused { input.focused = false }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            if let input, let rest = input.common.completeName(with: textField.text ?? "", submitted: true) {
                // The menu opens with the keyboard still up, like any restaurant's.
                textField.text = rest
                input.text = rest
                if rest.isEmpty { return false }
            }
            input?.submit()
            return false
        }
    }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.delegate = field
        field.addTarget(field, action: #selector(Field.edited), for: .editingChanged)
        field.returnKeyType = .search
        field.autocorrectionType = .no
        field.textColor = .white
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        field.input = self
        if field.markedTextRange == nil, field.text != text { field.text = text }
        if field.placeholder != prompt || field.theme != theme {
            field.theme = theme
            field.tintColor = UIColor(Canopy.arc)
            field.attributedPlaceholder = NSAttributedString(string: prompt,
                attributes: [.foregroundColor: UIColor(Canopy.headSecondary)])
            field.accessibilityLabel = prompt
        }
        if focused != field.isFirstResponder {
            if focused {
                field.becomeFirstResponder()
            } else {
                field.resignFirstResponder()
            }
        }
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
    var restaurant: (dish: String, brand: String)? = nil
    /// Opens a recipe's page instead of picking it, so its ingredients can be adjusted first.
    var onOpenRecipe: ((Recipe) -> Void)?
    var place = CanopyCardPlace.middle
    /// Read aloud, as only the card around it shows this.
    var mark: CanopyFoodMark?

    @State private var isAskingAmount = false
    @Environment(\.canopyAmountDraft) private var amountDraft
    @Environment(\.dynamicTypeSize) private var typeSize

    private var index: Int? { picked.firstIndex { $0.id == food.id } }

    var body: some View {
        let portion = index.map { picked[$0] } ?? CanopyPortion(food)
        let subtitle = restaurant?.brand ?? (food.isNew && menuItem?.isInMenu != true ? food.source : nil)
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
                        Text(menuItem.map { $0.title(for: isPicked ? food : nil) } ?? restaurant?.dish ?? food.name)
                            .foregroundStyle(isPicked ? Canopy.pickedText : Canopy.ink)
                            .multilineTextAlignment(.leading)
                            // Two, to tell similar foods apart.
                            .canopyLineLimit(2)
                        if let brand = subtitle, !brand.isEmpty {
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
            .accessibilityValue("\(portion.calories.formatted()) calories\(mark.map { ", \($0.label)" } ?? "")")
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
                    units: portion.food.units,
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

/// Where one of your own foods comes from.
enum CanopyFoodMark {
    case saved, recent

    var label: String { self == .saved ? "saved" : "recent" }
}

/// The best match, your foods (saved, then recent), the dining hall's, restaurants', a few common ones, then what AI finds.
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
    let onRestaurant: (String) -> Void
    let onAskAI: () -> Void
    /// Asks for a Pro estimate of the same words.
    var onGetPro: () -> Void = {}
    var onOpenRecipe: ((Recipe) -> Void)?
    @ViewBuilder let rowMenu: (CanopyFood) -> RowMenu

    @Environment(\.dynamicTypeSize) private var typeSize

    // A new keystroke can reuse the last rows until the local lookup finishes.
    private var displayedQuery: String { common.displayQuery(for: query) }

    var body: some View {
        // The list becomes the menu together with the filter in the search bar, never before it.
        if let brand = common.scope {
            let ready = common.scope == common.loadedScope && common.loadedKey == CanopyCommonSearch.words(in: query).lowercased()
            let sameMenu = common.loadedScope == common.scope || common.menuOf == common.scope
            let typed = CanopyTypedAmount(query)
            let menu = sameMenu ? common.menu.map { $0.setting(typed) } : []
            let own = common.ownFoods(in: library.foods, matching: query)
            let hasOwn = !own.saved.items.isEmpty || !own.recent.items.isEmpty
            // A store or maker has no menu. Plain foods stand in for what you haven't had from it.
            let plain = common.loadedScope == brand ? common.plainFoods(beside: own, matching: query) : .init()
            let asksAI = !query.isEmpty
            let endsWithAI = asksAI && ai.state == .idle && (!menu.isEmpty || !plain.items.isEmpty)
            yourFoods(saved: own.saved, recent: own.recent)
            if !menu.isEmpty {
                if hasOwn { CanopyFoodHeading(title: "Menu", symbol: "fork.knife", group: .restaurants) }
                rows(menu[...], startsCard: !hasOwn, endsCard: !endsWithAI)
                    .allowsHitTesting(ready)
                if endsWithAI { cardFooter(more: 0) {} }
            } else if !plain.items.isEmpty {
                commonFoods(plain, hasFooter: endsWithAI)
                    .allowsHitTesting(ready)
                if endsWithAI {
                    cardFooter(more: common.showsAllFoods ? 0 : plain.items.count - plain.limit) { common.showsAllFoods = true }
                }
            } else if sameMenu, !hasOwn {
                // Stays while the next letter is looked up, so Ask AI below doesn't jump.
                Text(common.isRestaurant(brand) ? "No matches on this menu." : "No matches from \(brand).")
                    .foregroundStyle(Canopy.secondary).canopyCardRow(.alone)
            }
            if asksAI && !endsWithAI { aiSection }
        } else {
            generalResults(for: displayedQuery)
        }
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
    private func generalResults(for query: String) -> some View {
        let results = LocalFoodSearch(query: query, library: library.foods, served: diningMenu?.foods ?? [], common: common)
        let isCurrent = query == self.query
        let plain = results.plain.forDisclosure(false)
        let showsPlain = !plain.items.isEmpty && plain.limit > 0
        // The last card ends with Ask AI, unless something comes between them.
        let endsWithAI = showsPlain && results.disclosureCount == 0 && ai.state == .idle
        Group {
            if let calories = CanopyTypedCalories(query) { row(calories.asFood, place: .alone) }
            if let best = results.best {
                CanopyFoodHeading(title: "Best Match", symbol: "star.fill", group: .best)
                if let item = results.bestMenu { row(item, place: .last) }
                else { row(best, place: .last, mark: mark(of: best)) }
            }
            yourFoods(saved: results.saved, recent: results.recent)
            otherSections(results, extra: false)
            if showsPlain { commonFoods(plain, hasFooter: endsWithAI) }
            if results.disclosureCount > 0 {
                disclosure(count: results.disclosureCount, query: query)
                if common.revealedQuery == query {
                    otherSections(results, extra: true)
                    let more = results.plain.forDisclosure(true)
                    if !more.items.isEmpty && more.limit > 0 { commonFoods(more, hasFooter: false) }
                }
            }
        }
        .allowsHitTesting(isCurrent)
        if endsWithAI {
            cardFooter(more: common.showsAllFoods ? 0 : plain.items.count - plain.limit) { common.showsAllFoods = true }
        } else {
            aiSection
        }
    }

    /// Nil for a food that isn't yours.
    private func mark(of food: CanopyFood) -> CanopyFoodMark? {
        guard let own = library.foods.first(where: { $0.id == food.id }) else { return nil }
        if case .logged = own.origin { return .recent }
        return .saved
    }

    /// Saved foods are always above recent ones.
    @ViewBuilder
    private func yourFoods(saved allSaved: LocalFoodSearch.Section<CanopyFood>, recent allRecent: LocalFoodSearch.Section<CanopyFood>) -> some View {
        let saved = allSaved.items.prefix(common.showsAllSaved ? .max : allSaved.limit)
        let recent = allRecent.items.prefix(common.showsAllRecent ? .max : allRecent.limit)
        let hidden = allSaved.items.count - saved.count + allRecent.items.count - recent.count
        if !saved.isEmpty || !recent.isEmpty {
            if saved.isEmpty {
                CanopyFoodHeading(title: "Recent", symbol: "clock", group: .yours)
            } else {
                CanopyFoodHeading(title: recent.isEmpty ? "Saved" : "Your foods", symbol: "bookmark", group: .yours)
            }
            rows(saved, endsCard: hidden == 0 && recent.isEmpty, mark: .saved)
            if !saved.isEmpty && !recent.isEmpty { recentLine }
            rows(recent, endsCard: hidden == 0, mark: .recent)
            if hidden > 0 {
                showMore(hidden) {
                    common.showsAllSaved = true
                    common.showsAllRecent = true
                }
            }
        }
    }

    /// Where recent foods begin, under saved ones.
    private var recentLine: some View {
        HStack(spacing: 10) {
            Text("Recent")
                .font(.footnote.weight(.medium))
                .foregroundStyle(Canopy.secondary)
                .accessibilityAddTraits(.isHeader)
            Canopy.line.frame(height: 1)
        }
        .canopyCardRow(.middle, vertical: 2)
    }

    @ViewBuilder
    private func otherSections(_ results: LocalFoodSearch, extra: Bool) -> some View {
        let served = results.served.forDisclosure(extra).items
        if let diningMenu, !served.isEmpty && results.served.limit > 0 {
            CanopyFoodHeading(title: "PCC menu", symbol: "fork.knife", group: .restaurants, detail: diningMenu.title)
            let hidden = common.showsAllServed ? 0 : served.count - results.served.limit
            rows(served.prefix(served.count - max(0, hidden)), endsCard: hidden <= 0)
            if hidden > 0 { showMore(hidden) { common.showsAllServed = true } }
        }
        let menu = results.menu.forDisclosure(extra).items
        if let restaurant = common.menuOf, !menu.isEmpty {
            CanopyFoodHeading(title: "Restaurants", symbol: "fork.knife", group: .restaurants)
            menuRow(restaurant, place: .last)
        } else if !menu.isEmpty && results.menu.limit > 0 {
            CanopyFoodHeading(title: "Restaurants", symbol: "fork.knife", group: .restaurants)
            let hidden = common.showsAllMenu ? 0 : menu.count - results.menu.limit
            rows(menu.prefix(menu.count - max(0, hidden)), endsCard: hidden <= 0)
            if hidden > 0 { showMore(hidden) { common.showsAllMenu = true } }
        }
    }

    @ViewBuilder
    private func commonFoods(_ section: LocalFoodSearch.Section<CanopyFood>, hasFooter: Bool) -> some View {
        CanopyFoodHeading(title: "Common foods", symbol: "magnifyingglass", group: .common)
        let hidden = common.showsAllFoods ? 0 : section.items.count - section.limit
        rows(section.items.prefix(section.items.count - max(0, hidden)), endsCard: hidden <= 0 && !hasFooter)
        if hidden > 0 && !hasFooter { showMore(hidden) { common.showsAllFoods = true } }
    }

    private func disclosure(count: Int, query: String) -> some View {
        let expanded = common.revealedQuery == query
        return Button {
            withAnimation(.snappy) { common.revealedQuery = expanded ? nil : query }
        } label: {
            HStack(spacing: 5) {
                if expanded {
                    Text("Show fewer results")
                } else if count == 1 {
                    Text("Show 1 more result")
                } else {
                    Text("Show \(count) more results")
                }
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(Canopy.accent)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .canopyTap(.plain)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
    }

    private func menuRow(_ restaurant: String, place: CanopyCardPlace) -> some View {
        HStack {
            Text(restaurant).foregroundStyle(Canopy.ink)
            Spacer(minLength: 8)
            Button("Browse menu") { onRestaurant(restaurant) }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Canopy.accent)
                .canopyTap(.plain)
                .frame(minHeight: 44)
                .accessibilityLabel("Browse \(restaurant) menu")
        }
        .canopyCardRow(place)
    }

    private func showMore(_ count: Int, _ action: @escaping () -> Void) -> some View {
        showMoreButton(count, action)
            .canopyCardRow(.last, vertical: 0)
    }

    private func showMoreButton(_ count: Int, _ action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy, action) } label: {
            Text("Show \(count) more")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Canopy.accent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
        }
        .canopyTap(.plain)
    }

    /// Ends the last card: the rest of its foods, beside asking AI.
    private func cardFooter(more: Int, onMore: @escaping () -> Void) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            if more > 0 {
                showMoreButton(more, onMore)
                if !typeSize.isAccessibilitySize { Canopy.line.frame(width: 1, height: 44) }
            }
            Button(action: onAskAI) {
                Label("Ask AI", systemImage: "sparkles")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Canopy.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
            }
            .canopyTap(.plain)
        }
        .overlay(alignment: .top) { Canopy.line.frame(height: 1) }
        .canopyCardRow(.last, vertical: 0)
    }

    private func rows(_ items: ArraySlice<CanopyMenuItem>, startsCard: Bool = false, endsCard: Bool = true) -> some View {
        ForEach(items) { item in
            let starts = startsCard && item.id == items.first?.id
            let ends = endsCard && item.id == items.last?.id
            row(item, place: starts ? (ends ? .alone : .first) : ends ? .last : .middle)
        }
    }

    private func rows(_ foods: ArraySlice<CanopyFood>, endsCard: Bool = true, mark: CanopyFoodMark? = nil) -> some View {
        ForEach(foods) { row($0, place: endsCard && $0.id == foods.last?.id ? .last : .middle, mark: mark) }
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
            CanopyFoodHeading(title: "From AI", symbol: "sparkles", group: .ai)
            waiting(isWaitingForConnection ? "Waiting for a connection…" : "Looking up the nutrition…")
                .canopyCardRow(.last)
        case let .failed(message):
            CanopyFoodHeading(title: "From AI", symbol: "sparkles", group: .ai)
            Text(message).font(.subheadline).foregroundStyle(Canopy.secondary).canopyCardRow(.middle)
            Button("Try again", action: onAskAI)
                .canopyTap(.borderless)
                .foregroundStyle(Canopy.accent)
                .canopyCardRow(.last)
        case .loaded:
            CanopyFoodHeading(title: "From AI", symbol: "sparkles", group: .ai)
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

    private func row(_ food: CanopyFood, place: CanopyCardPlace, mark: CanopyFoodMark? = nil) -> some View {
        CanopyPickRow(food: food, picked: $picked, isIngredient: isIngredient, restaurant: common.title(of: food), onOpenRecipe: onOpenRecipe, place: place, mark: mark).contextMenu { rowMenu(food) }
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

/// Common and restaurant foods for the text being typed. They are on this iPhone, so this never needs a connection.
@Observable
final class CanopyCommonSearch {
    enum State { case idle, loaded }

    private(set) var foods: [CanopyFood] = []
    private(set) var menu: [CanopyMenuItem] = []
    /// The restaurant whose whole menu `menu` is.
    private(set) var menuOf: String?
    private(set) var loadedKey: String?
    private(set) var confidence: [String: Int] = [:]
    private(set) var browsingRestaurant = false
    private var restaurantNames = CommonFoods.RestaurantNames()

    func restaurant(for food: CanopyFood) -> (dish: String, brand: String)? {
        guard !food.isNew, food.recipe == nil else { return nil }
        return restaurantNames.split(food.name)
    }

    /// The restaurant, store or maker to show below one of your own foods. Restaurants come first, and only match
    /// a name like "Chipotle" when the rest is on its menu, so "Chipotle mayo" stays whole.
    func brand(for food: CanopyFood) -> (dish: String, brand: String)? {
        if let restaurant = restaurant(for: food) { return restaurant }
        guard !food.isNew, food.recipe == nil else { return nil }
        return BrandNames.split(food.name)
    }

    /// The brand is already in the search bar when it is the filter, so it isn't repeated below its foods.
    func title(of food: CanopyFood) -> (dish: String, brand: String)? {
        guard let title = brand(for: food) else { return nil }
        return title.brand == scope ? (title.dish, "") : title
    }

    /// The dish and brand of each of your own foods that has one, by the food's name.
    private(set) var ownBrands: [String: (dish: String, brand: String)] = [:]
    /// A store or maker only becomes a filter when you have a food from it. Otherwise there would be nothing to show.
    private var filterBrands: Set<String> = []
    private var learning: Task<Void, Never>?

    /// Away from the main thread, because the log can hold thousands of foods.
    func learnBrands(of foods: [CanopyFood]) {
        let names = foods.map(\.name)
        learning?.cancel()
        learning = Task {
            await prepareRestaurants()
            let restaurants = restaurantNames
            let found = await Task.detached(priority: .userInitiated) {
                var found: [String: (dish: String, brand: String)] = [:]
                for name in names {
                    found[name] = restaurants.split(name, loosely: true) ?? BrandNames.split(name, loosely: true)
                }
                return found
            }.value
            guard !Task.isCancelled else { return }
            ownBrands = found
            filterBrands = Set(found.values.map(\.brand))
        }
    }

    func isRestaurant(_ brand: String) -> Bool { restaurantNames.contains(brand) }

    typealias OwnFoods = (saved: LocalFoodSearch.Section<CanopyFood>, recent: LocalFoodSearch.Section<CanopyFood>)

    /// Your own foods from the brand that is the filter, all of them until a food is typed.
    func ownFoods(in foods: [CanopyFood], matching query: String) -> OwnFoods {
        guard let scope else { return (.init(), .init()) }
        var found = foods.filter { ownBrands[$0.name]?.brand == scope }
        let words = CanopyTypedCalories.words(in: query)
        let typed = CanopyTypedAmount(words)
        if !words.isEmpty {
            // Only the dish is compared, so "d" doesn't find everything from Dunkin'.
            let dishes = found.map {
                CanopyFood(id: $0.id, name: ownBrands[$0.name]?.dish ?? $0.name, calories: 0, nutrients: [:], servingAmount: nil, servingUnit: nil, origin: $0.origin)
            }
            let byID = Dictionary(found.map { ($0.id, $0) }) { first, _ in first }
            let matches = [words, typed?.food].lazy.compactMap { $0 }.map { CanopyFoodLibrary.matches(dishes, query: $0) }.first { !$0.isEmpty } ?? []
            found = CanopyFoodLibrary.setting(typed, on: matches.compactMap { byID[$0.id] })
        }
        var saved: [CanopyFood] = [], recent: [CanopyFood] = []
        for food in found {
            if case .logged = food.origin { recent.append(food) } else { saved.append(food) }
        }
        recent = recent.filter { !$0.isUnmeasuredRecent } + recent.filter(\.isUnmeasuredRecent)
        return (.init(items: saved, limit: min(5, saved.count)), .init(items: recent, limit: min(3, recent.count)))
    }

    /// Common foods for a store or maker's filter, without the ones already among your own.
    func plainFoods(beside own: OwnFoods, matching query: String) -> LocalFoodSearch.Section<CanopyFood> {
        let shown = Set((own.saved.items + own.recent.items).map(\.searchName))
        let left = CanopyFoodLibrary.setting(CanopyTypedAmount(CanopyTypedCalories.words(in: query)), on: foods.filter { !shown.contains($0.searchName) })
        return .init(items: left, limit: min(3, left.count))
    }

    /// Whether Search should ask AI by itself while a brand is the filter.
    func needsAI(_ text: String, library: [CanopyFood]) -> Bool {
        let own = ownFoods(in: library, matching: text)
        return menu.isEmpty && own.saved.items.isEmpty && own.recent.items.isEmpty
    }

    private(set) var needsCredit = false
    private(set) var state = State.idle
    var revealedQuery: String?
    var showsAllSaved = false
    var showsAllRecent = false
    var showsAllFoods = false
    var showsAllMenu = false
    var showsAllServed = false
    var scope: String? {
        didSet { typedName = nil }
    }
    /// How the restaurant was typed when it became the filter, while the next word can still be part of its name.
    var typedName: String?
    private(set) var loadedScope: String?

    func prepareRestaurants() async {
        if let catalog = await CommonFoods.shared.value { restaurantNames = catalog.restaurantNames }
    }

    func filter(in text: String, submitted: Bool = false) -> (brand: String, rest: String)? {
        restaurantNames.filter(in: text, submitted: submitted) ?? BrandNames.filter(in: text, submitted: submitted, from: filterBrands)
    }

    /// "Dunkin donuts" is all the restaurant's name, though "dunkin" is already the filter. Nil when the text isn't part of it.
    func completeName(with text: String, submitted: Bool = false) -> String? {
        guard scope != nil, let typedName else { return nil }
        let rest = restaurantNames.rest(of: text, completing: typedName, submitted: submitted)
            ?? BrandNames.rest(of: text, completing: typedName, submitted: submitted)
        // Any other finished word is a food.
        if rest != nil || text.contains(where: \.isWhitespace) { self.typedName = nil }
        return rest
    }

    /// Keep the restaurant in the estimate even though the editor only contains the dish.
    func estimateQuery(_ text: String) -> String {
        guard let scope, !text.isEmpty else { return text }
        return scope + " " + text
    }

    private var loadedVersion = 0
    private var loadedQuery = ""

    /// Render personal and catalog rows from the same completed lookup. The editor
    /// and AI submission still use the live text. Amount-only edits apply immediately.
    func displayQuery(for query: String) -> String {
        guard scope == nil, loadedScope == nil, !loadedQuery.isEmpty,
              loadedKey != Self.words(in: query).lowercased() else { return query }
        return loadedQuery
    }

    func searchID(_ text: String) -> String {
        String(CommonFoodsUpdate.refresh.installedVersion) + "\n" + (scope ?? "") + "\n" + Self.words(in: text)
    }

    /// What to look up for the text: the food without how much of it, so changing the amount doesn't search again.
    static func words(in query: String) -> String {
        let query = CanopyTypedCalories.words(in: query)
        guard let food = CanopyTypedAmount(query)?.food, food.count >= 3 else { return query }
        return food
    }

    func search(_ text: String) async {
        let key = Self.words(in: text).lowercased()
        let brand = scope
        let version = CommonFoodsUpdate.refresh.installedVersion
        guard key != loadedKey || brand != loadedScope || loadedVersion != version else { return }
        if let brand {
            if key.isEmpty, menuOf == brand, loadedVersion == version {
                loadedScope = brand
                loadedKey = key
                menuOf = nil
                return
            }
            guard isRestaurant(brand) else { return await searchPlain(key, from: brand, version: version) }
            let matches = await CommonFoods.menu(brand, matching: key)
            guard !Task.isCancelled, scope == brand else { return }
            loadedVersion = version
            loadedKey = key
            loadedScope = brand
            menu = matches.map { CanopyMenuItem($0, isInMenu: true) }
            menuOf = nil
            foods = []
            needsCredit = !menu.isEmpty
            showLessOfYourFoods()
            return
        }
        let shouldSearch = key.count >= 3 || filter(in: key, submitted: true) != nil
        let results: CommonFoods.Results
        if shouldSearch {
            results = await CommonFoods.results(for: key)
        } else {
            var empty = CommonFoods.Results()
            if let catalog = await CommonFoods.shared.value { empty.restaurantNames = catalog.restaurantNames }
            results = empty
        }
        guard !Task.isCancelled, scope == nil, version == CommonFoodsUpdate.refresh.installedVersion else { return }
        // Commit the query and its matches together, without clearing the old rows first.
        loadedVersion = version
        loadedQuery = text
        loadedKey = key
        show(results)
        state = shouldSearch ? .loaded : .idle
    }

    /// A store or maker has no menu, only the few common foods named after it and plain ones like what was typed.
    private func searchPlain(_ key: String, from brand: String, version: Int) async {
        let name = CanopyFoodLibrary.normalized(brand)
        var found = await CommonFoods.results(for: brand + " " + key).foods.filter { CanopyFoodLibrary.normalized($0.name).hasPrefix(name) }
        if key.count >= 3 {
            let named = Set(found.map(\.id))
            found += await CommonFoods.results(for: key).foods.filter { !named.contains($0.id) }
        }
        guard !Task.isCancelled, scope == brand else { return }
        loadedVersion = version
        loadedKey = key
        loadedScope = brand
        menu = []
        menuOf = nil
        foods = found.map(Self.common)
        needsCredit = !foods.isEmpty
        showLessOfYourFoods()
        showsAllFoods = false
    }

    private static func common(_ entry: CommonFoods.Entry) -> CanopyFood {
        let prefersCups = UserDefaults.standard.string(forKey: "aiPortionMeasurementPreferenceRaw") == AIPortionMeasurementPreference.preferHousehold.rawValue
        return prefersCups ? CanopyFood(entry).inPiecesOrCups() : CanopyFood(entry)
    }

    func showLessOfYourFoods() {
        showsAllSaved = false
        showsAllRecent = false
    }

    private func show(_ results: CommonFoods.Results) {
        loadedScope = nil
        foods = results.foods.map(Self.common)
        menu = results.restaurantFoods.map { CanopyMenuItem($0, isInMenu: results.isMenu) }
        menuOf = results.isMenu ? results.restaurant : nil
        confidence = results.confidence
        browsingRestaurant = results.browsingRestaurant
        restaurantNames = results.restaurantNames
        revealedQuery = nil
        needsCredit = !results.isEmpty
        showLessOfYourFoods()
        showsAllFoods = false
        showsAllMenu = false
        showsAllServed = false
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
        units = entry.units
        metricServing = units == nil ? nil : (entry.metricAmount, entry.metricUnit)
        menuName = entry.brand.isEmpty ? nil : entry.name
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
