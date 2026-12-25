import SwiftUI

/// Search on navy, with the barcode and camera buttons beside it.
struct CanopySearchBar: View {
    @Binding var text: String
    var isTyping: FocusState<Bool>.Binding
    let onSubmit: () -> Void
    let onBarcode: () -> Void
    let onPhoto: () -> Void

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Canopy.headSecondary)
                        .accessibilityHidden(true)
                    TextField(
                        "Search",
                        text: $text,
                        prompt: Text("Search or describe").foregroundStyle(Canopy.headSecondary)
                    )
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
                .frame(height: 46)
                .glassEffect(.regular.interactive(), in: .capsule)

                Button("Scan a barcode", systemImage: "barcode.viewfinder", action: { Haptics.impact(.light); onBarcode() })
                    .labelStyle(CanopyRoundGlass())
                    .accessibilityLabel("Scan a barcode")
                Button("Use a photo", systemImage: "camera", action: { Haptics.impact(.light); onPhoto() })
                    .labelStyle(CanopyRoundGlass())
                .accessibilityLabel("Use a photo")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .environment(\.colorScheme, .dark)
        // Outside the dark environment, so it is the same navy as the header below.
        .background(Canopy.head)
    }
}

private struct CanopyRoundGlass: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.icon
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 46, height: 46)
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
    /// Search allows two, to tell similar foods apart.
    var nameLines = 1
    /// Opens a recipe's page instead of picking it, so its ingredients can be adjusted first.
    var onOpenRecipe: ((Recipe) -> Void)?

    @Environment(\.canopyAmountDraft) private var amountDraft
    @Environment(\.dynamicTypeSize) private var typeSize

    private var index: Int? { picked.firstIndex { $0.id == food.id } }

    var body: some View {
        let portion = index.map { picked[$0] } ?? CanopyPortion(food)
        let isPicked = index != nil
        CanopyStackingRow(spacing: 12, stackedSpacing: 0) {
            Button(action: tap) {
                HStack(spacing: 9) {
                    if isPicked {
                        Image(systemName: "checkmark")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Canopy.accent)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(food.name)
                            .font(.body.weight(isPicked ? .semibold : .medium))
                            .foregroundStyle(isPicked ? Canopy.accent : Canopy.ink)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : nameLines)
                        if food.isNew, let brand = food.source, !brand.isEmpty {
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
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(food.name)
            .accessibilityValue("\(portion.calories.formatted()) calories")
            .accessibilityAddTraits(isPicked ? .isSelected : [])

            // A recipe's amount is set on its own page.
            if !opensRecipe {
                CanopyServingButton(
                    name: food.name,
                    amount: portion.amount,
                    // A picked food may have been typed in another unit than this row's.
                    unit: portion.food.servingUnit,
                    caloriesPerUnit: portion.food.calories / portion.food.servingAmount,
                    allowsZero: isIngredient,
                    requiresConfirmation: true,
                    look: isPicked ? .capsule : .quiet,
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
        .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
        .listRowSeparator(.hidden)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isPicked ? Canopy.picked : Canopy.background)
                .padding(.horizontal, 10)
                .padding(.vertical, 1)
                .background(Canopy.background)
        )
    }

    private var opensRecipe: Bool { onOpenRecipe != nil && food.recipe != nil }

    /// A recipe already picked is unpicked like any other food.
    private func tap() {
        if index == nil, let onOpenRecipe, let recipe = CanopyPortion(food).recipe {
            Haptics.impact(.light)
            onOpenRecipe(recipe)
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

/// Your own foods, then a few plain foods, then what AI finds.
struct CanopySearchResults<RowMenu: View>: View {
    let query: String
    let library: CanopyFoodLibrary
    let common: CanopyCommonSearch
    let ai: CanopyAISearch
    var isWaitingForConnection = false
    @Binding var picked: [CanopyPortion]
    var isIngredient = false
    let onAskAI: () -> Void
    var onOpenRecipe: ((Recipe) -> Void)?
    @ViewBuilder let rowMenu: (CanopyFood) -> RowMenu

    var body: some View {
        let calories = CanopyTypedCalories(query)
        let words = CanopyTypedCalories.words(in: query)
        let typed = CanopyTypedAmount(words)
        let mine = CanopyFoodLibrary.matches(library.foods, query: words, typed: typed)
        let plain = CanopyFoodLibrary.setting(typed, on: common.foods)
        if let calories { row(calories.asFood) }
        if !mine.isEmpty {
            CanopyFoodHeading(title: "Your foods and recipes", symbol: "bookmark", bottomGap: 5)
            // Shorter once AI is asked, to keep its answer in view.
            ForEach(mine.prefix(ai.state == .idle ? 8 : 3)) { row($0) }
        }
        if !plain.isEmpty {
            CanopyFoodHeading(title: "Common foods", symbol: "magnifyingglass", bottomGap: 5)
            ForEach(plain.prefix(ai.state == .idle ? 5 : 3)) { row($0) }
        } else if common.state == .loading, mine.isEmpty, ai.state == .idle {
            waiting("Searching…")
        }
        aiSection
    }

    @ViewBuilder
    private var aiSection: some View {
        switch ai.state {
        case .idle:
            Button(action: onAskAI) {
                Label("Ask AI", systemImage: "sparkles")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Canopy.accent)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
            }
            .canopyTap(.plain)
            .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
            .listRowSeparator(.hidden)
        case .loading:
            CanopyFoodHeading(title: "From AI", symbol: "sparkles", bottomGap: 5)
            waiting(isWaitingForConnection ? "Waiting for a connection…" : "Looking up the nutrition…")
        case let .failed(message):
            CanopyFoodHeading(title: "From AI", symbol: "sparkles", bottomGap: 5)
            Text(message).font(.subheadline).foregroundStyle(Canopy.secondary).listRowSeparator(.hidden)
            Button("Try again", action: onAskAI)
                .canopyTap(.borderless)
                .foregroundStyle(Canopy.accent)
        case .loaded:
            CanopyFoodHeading(title: "From AI", symbol: "sparkles", bottomGap: 5)
            ForEach(ai.foods) { row($0) }
            let left = ai.foods.filter { food in !picked.contains { $0.id == food.id } }
            if ai.foods.count > 1, !left.isEmpty {
                Button("Add all \(ai.foods.count)") {
                    Haptics.impact(.light)
                    withAnimation(.snappy) { picked += left.map { CanopyPortion($0) } }
                }
                .foregroundStyle(Canopy.accent)
            }
        }
    }

    private func row(_ food: CanopyFood) -> some View {
        CanopyPickRow(food: food, picked: $picked, isIngredient: isIngredient, nameLines: 2, onOpenRecipe: onOpenRecipe).contextMenu { rowMenu(food) }
    }

    private func waiting(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text).foregroundStyle(Canopy.secondary)
        }
        .listRowSeparator(.hidden)
    }
}

/// Plain, unbranded foods for the text being typed.
@Observable
final class CanopyCommonSearch {
    enum State { case idle, loading, loaded }

    private(set) var foods: [CanopyFood] = []
    private(set) var state = State.idle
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
            foods = []
            state = .idle
            return
        }
        if let known = cache[key] {
            foods = known
            state = .loaded
            return
        }
        state = .loading
        do {
            // Your own foods match at once; the online search waits for a pause in typing.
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

/// What AI makes of the text, asked for with the search key.
@Observable
final class CanopyAISearch {
    enum State: Equatable { case idle, loading, loaded, failed(String) }

    private(set) var foods: [CanopyFood] = []
    private(set) var state = State.idle
    private var query = ""
    private var task: Task<Void, Never>?

    func ask(_ text: String, with estimate: @escaping (String) async throws -> [CanopyPortion]) {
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
                state = foods.isEmpty ? .failed("AI couldn't find a food in that. Try adding the brand or the amount.") : .loaded
                if !foods.isEmpty { Haptics.notification(.success) }
            } catch {
                guard !Task.isCancelled else { return }
                // Only messages written for people; system errors can be a page of server text.
                if error is CanopyLookupMoved {
                    reset()
                    return
                }
                state = .failed((error as? AITextMealError)?.errorDescription ?? (error as? AIJobError)?.message ?? "AI couldn't be reached. Check your connection and try again.")
            }
        }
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
