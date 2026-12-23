import SwiftUI

/// Search on navy, with the barcode and camera buttons beside it.
struct CanopySearchBar: View {
    @Binding var text: String
    var isTyping: FocusState<Bool>.Binding
    let onSubmit: () -> Void
    let onBarcode: () -> Void
    let onPhoto: (PlateImagePickerView.Source) -> Void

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
                        prompt: Text("Search or describe a food").foregroundStyle(Canopy.headSecondary)
                    )
                    .foregroundStyle(.white)
                    .focused(isTyping)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .onSubmit(onSubmit)
                    if !text.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                            .labelStyle(.iconOnly)
                            .foregroundStyle(Canopy.headSecondary)
                    }
                }
                .buttonStyle(.plain)
                .padding(.leading, 14)
                .padding(.trailing, 14)
                .frame(height: 46)
                .glassEffect(.regular.interactive(), in: .capsule)

                Button("Scan a barcode", systemImage: "barcode.viewfinder", action: { Haptics.impact(.light); onBarcode() })
                    .labelStyle(CanopyRoundGlass())
                    .accessibilityLabel("Scan a barcode")
                Menu {
                    Button("Take photo", systemImage: "camera") { Haptics.impact(.light); onPhoto(.camera) }
                    Button("Choose from library", systemImage: "photo.on.rectangle") { Haptics.impact(.light); onPhoto(.photoLibrary) }
                } label: {
                    Label("Use a photo", systemImage: "camera").labelStyle(CanopyRoundGlass())
                }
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

/// A food to pick, with its serving always one tap away.
struct CanopyPickRow: View {
    let food: CanopyFood
    @Binding var picked: [CanopyPortion]
    var showsSource = true
    /// Opens a recipe's page instead of picking it, so its ingredients can be adjusted first.
    var onOpenRecipe: ((Recipe) -> Void)?

    private var index: Int? { picked.firstIndex { $0.id == food.id } }

    var body: some View {
        let portion = index.map { picked[$0] } ?? CanopyPortion(food)
        HStack(spacing: 12) {
            Button(action: tap) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(food.name)
                            .font(.body.weight(.medium))
                            .foregroundStyle(index == nil ? Canopy.ink : Canopy.accent)
                            .lineLimit(2)
                        Text(["\(portion.calories.formatted()) cal", detail].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", "))
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(Canopy.secondary)
                            .lineLimit(1)
                            .contentTransition(.numericText())
                    }
                    Spacer(minLength: 0)
                    if index != nil {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Canopy.accent)
                            .accessibilityHidden(true)
                    } else if opensRecipe {
                        Image(systemName: "chevron.forward")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(index != nil ? .isSelected : [])

            CanopyServingButton(
                name: food.name,
                amount: portion.amount,
                unit: food.servingUnit,
                caloriesPerUnit: food.calories / food.servingAmount,
                recent: food.recentAmounts,
                requiresConfirmation: true
            ) { amount in
                withAnimation(.snappy) {
                    if let index { picked[index].amount = amount } else { picked.append(CanopyPortion(food, amount: amount)) }
                }
            }
            .layoutPriority(1)
        }
    }

    private var opensRecipe: Bool { onOpenRecipe != nil && food.recipe != nil }

    private var detail: String? {
        if opensRecipe, let count = food.recipe?.ingredients.count { return "\(count) \(count == 1 ? "ingredient" : "ingredients")" }
        return showsSource ? food.source : nil
    }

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
    @Binding var picked: [CanopyPortion]
    let onAskAI: () -> Void
    var onOpenRecipe: ((Recipe) -> Void)?
    @ViewBuilder let rowMenu: (CanopyFood) -> RowMenu

    var body: some View {
        let mine = CanopyFoodLibrary.matches(library.foods, query: query)
        if !mine.isEmpty {
            CanopyFoodHeading(title: "Your foods and recipes", symbol: "bookmark")
            // Shorter once AI is asked, to keep its answer in view.
            ForEach(mine.prefix(ai.state == .idle ? 8 : 3)) { row($0) }
        }
        if !common.foods.isEmpty {
            CanopyFoodHeading(title: "Common foods", symbol: "magnifyingglass")
            ForEach(common.foods.prefix(ai.state == .idle ? 5 : 3)) { row($0) }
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
                CanopyRow("Look up “\(query)” with AI", subtitle: "Or press search on the keyboard", symbol: "sparkles")
            }
            .canopyTap(.plain)
        case .loading:
            CanopyFoodHeading(title: "From AI", symbol: "sparkles")
            waiting("Looking up the nutrition…")
        case let .failed(message):
            CanopyFoodHeading(title: "From AI", symbol: "sparkles")
            Text(message).font(.subheadline).foregroundStyle(Canopy.secondary).listRowSeparator(.hidden)
            Button("Try again", action: onAskAI).foregroundStyle(Canopy.accent)
        case .loaded:
            CanopyFoodHeading(title: "From AI", symbol: "sparkles")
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
        CanopyPickRow(food: food, picked: $picked, onOpenRecipe: onOpenRecipe).contextMenu { rowMenu(food) }
    }

    private func waiting(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text).foregroundStyle(Canopy.secondary)
        }
        .listRowSeparator(.hidden)
    }
}

/// The camera, looking for a barcode.
struct CanopyBarcodeScreen: View {
    let isLookingUp: Bool
    let didScan: Bool
    var message: String?
    let onScan: (String) -> Void

    var body: some View {
        BarcodeScannerView(onScan: onScan, didScan: didScan)
            .ignoresSafeArea()
            .overlay(alignment: .bottom) {
                HStack(spacing: 10) {
                    if isLookingUp { ProgressView() }
                    Text(isLookingUp ? "Looking up nutrition…" : message ?? "Point the camera at a barcode")
                        .font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .glassEffect(.regular, in: .capsule)
                .padding(.bottom, 24)
            }
            .navigationTitle("Barcode")
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// Plain, unbranded foods for the text being typed.
@Observable
final class CanopyCommonSearch {
    enum State { case idle, loading, loaded }

    private(set) var foods: [CanopyFood] = []
    private(set) var state = State.idle
    private var cache: [String: [CanopyFood]] = [:]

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
                state = .failed((error as? AITextMealError)?.errorDescription ?? "AI couldn't be reached. Check your connection and try again.")
            }
        }
    }

    /// An answer belongs to the words it was asked about.
    func textChanged(to text: String) {
        guard text != query else { return }
        task?.cancel()
        query = ""
        foods = []
        state = .idle
    }
}
