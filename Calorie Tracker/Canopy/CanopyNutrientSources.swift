import SwiftUI

/// The foods one nutrient came from on a day, most first.
struct CanopyNutrientSources {
    struct Source: Identifiable, Equatable {
        /// The name, however it was capitalized. Several logs of a food count as one.
        let id: String
        let name: String
        var amount: Int
        var isEstimate = false
        /// The food doesn't list its fiber, so its net carbs may be lower.
        var isMost = false
        /// How the amount was worked out, such as "24 carbs − 10 fiber".
        var detail: String?
    }

    /// A food that doesn't say how much of the nutrient it has, so the total may be too low.
    struct Missing: Identifiable, Equatable {
        /// A log entry, or one ingredient of a logged recipe.
        struct Place: Equatable {
            let entry: UUID
            var ingredient: UUID?
            let calories: Int
        }

        let id: String
        /// What isn't listed. For net carbs, the carbs or the fiber.
        let nutrient: String
        let name: String
        /// The amount, or the recipe it's in.
        let detail: String
        var places: [Place]
        var calories: Int { places.reduce(0) { $0 + $1.calories } }
        /// What AI is asked about.
        let question: String
    }

    let nutrient: NutrientDefinition
    let goal: Int
    let sources: [Source]
    let missing: [Missing]

    var total: Int { sources.reduce(0) { $0 + $1.amount } }
    /// Past a goal that is a limit.
    var isOver: Bool { nutrient.isOver(total, goal: goal) }
    var isEstimate: Bool { sources.contains(where: \.isEstimate) }
    /// The total can only be lower. Foods that don't list their carbs could make it higher, too.
    var isMost: Bool { sources.contains(where: \.isMost) && !missing.contains { $0.nutrient == NetCarbs.carbs } }
    var totalPrefix: String { isMost ? "up to " : isEstimate ? "about " : "" }
    /// The total for speaking.
    var spokenTotal: String { "\(totalPrefix)\(total)" }

    /// - Parameter amount: How much of the nutrient an entry has.
    init(_ nutrient: NutrientDefinition, goal: Int, entries: [MealEntry], amount: (MealEntry) -> Int) {
        self.nutrient = nutrient
        self.goal = goal
        var byFood: [String: Source] = [:]
        var missing: [Missing] = []
        var logged: [String: [MealEntry]] = [:]
        for entry in entries {
            let key = Self.key(entry.name), value = amount(entry)
            let gaps = NetCarbs.parts(of: nutrient.key).flatMap { Self.gaps(in: entry, nutrient: $0, forNetCarbs: nutrient.key == NetCarbs.key) }
            for gap in gaps {
                if let index = missing.firstIndex(where: { $0.id == gap.id }) {
                    missing[index].places += gap.places
                } else {
                    missing.append(gap)
                }
            }
            guard value > 0 else { continue }
            byFood[key, default: Source(id: key, name: entry.name, amount: 0)].amount += value
            if NetCarbs.parts(of: nutrient.key).contains(where: entry.hasEstimate) { byFood[key]?.isEstimate = true }
            guard nutrient.key == NetCarbs.key else { continue }
            logged[key, default: []].append(entry)
            if gaps.contains(where: { $0.nutrient == NetCarbs.fiber }) { byFood[key]?.isMost = true }
        }
        for (key, entries) in logged { byFood[key]?.detail = Self.math(entries.map(\.nutrientValues)) }
        sources = byFood.values.sorted { $0.amount != $1.amount ? $0.amount > $1.amount : $0.name < $1.name }
        self.missing = missing.sorted { $0.calories > $1.calories }
    }

    private static func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespaces).lowercased() }

    private static func math(_ foods: [[String: Int]]) -> String {
        let totals = NetCarbs.totals(foods), carbs = totals[NetCarbs.carbs] ?? 0
        guard let listed = totals[NetCarbs.fiber] else {
            return totals[NetCarbs.fiberOutsideCarbs] == nil ? "\(carbs) carbs, fiber not listed" : "\(carbs) carbs"
        }
        let fiber = listed - (totals[NetCarbs.fiberOutsideCarbs] ?? 0)
        return fiber > 0 ? "\(carbs) carbs \u{2212} \(fiber) fiber" : "\(carbs) carbs"
    }

    /// Fiber matters to net carbs only where there are carbs that could include it.
    private static func isMissing(_ nutrient: String, from values: [String: Int], forNetCarbs: Bool) -> Bool {
        guard values[nutrient] == nil else { return false }
        guard forNetCarbs, nutrient == NetCarbs.fiber else { return true }
        return values[NetCarbs.carbs, default: 0] > 0 && values[NetCarbs.fiberOutsideCarbs] == nil
    }

    private static func gaps(in entry: MealEntry, nutrient: String, forNetCarbs: Bool) -> [Missing] {
        guard let recipe = entry.loggedRecipe, !recipe.ingredients.isEmpty else {
            guard isMissing(nutrient, from: entry.nutrientValues, forNetCarbs: forNetCarbs), isExpected(nutrient, calories: entry.calories) else { return [] }
            let amount = entry.servingAmount.map { CanopyUnit(entry.servingUnit ?? "serving").text($0) }
            return [Missing(
                id: "\(nutrient)-\(key(entry.name))-\(entry.servingUnit ?? "")", nutrient: nutrient, name: entry.name, detail: "\(entry.calories.formatted()) cal",
                places: [.init(entry: entry.id, calories: entry.calories)],
                question: "\(entry.name), \(amount ?? "1 serving"), \(entry.calories) calories"
            )]
        }
        return recipe.ingredients.compactMap { item in
            guard isMissing(nutrient, from: item.baseNutrients, forNetCarbs: forNetCarbs), item.loggedServingAmount > 0,
                  isExpected(nutrient, calories: item.loggedCalories) else { return nil }
            return Missing(
                id: "\(nutrient)-\(key(item.name))-\(item.servingUnit)-\(key(recipe.name))", nutrient: nutrient, name: item.name, detail: "In \(recipe.name)",
                places: [.init(entry: entry.id, ingredient: item.id, calories: item.loggedCalories)],
                question: "\(item.name), \(CanopyUnit(item.servingUnit).text(item.loggedServingAmount)), \(item.loggedCalories) calories"
            )
        }
    }

    /// Protein, carbs, fat and the like have calories, so a food with next to none has next to none of them.
    private static func isExpected(_ nutrient: String, calories: Int) -> Bool {
        !nutrient.hasPrefix("g_") || calories >= 5
    }
}

extension MealEntry {
    func hasEstimate(of nutrient: String) -> Bool {
        if let loggedRecipe { return loggedRecipe.ingredients.contains { $0.estimatedNutrients?.contains(nutrient) == true } }
        return estimatedNutrients?.contains(nutrient) == true
    }

    /// The same entry with a nutrient it didn't list.
    /// - Parameter ingredient: The recipe ingredient that has it, for a logged recipe.
    func adding(_ amount: Int, of nutrient: String, isEstimate: Bool, to ingredient: UUID? = nil) -> MealEntry {
        func marked(_ estimated: [String]?) -> [String]? {
            let others = (estimated ?? []).filter { $0 != nutrient }
            let all = isEstimate ? others + [nutrient] : others
            return all.isEmpty ? nil : all
        }
        var values = nutrientValues
        var recipe = loggedRecipe
        if let ingredient, let index = recipe?.ingredients.firstIndex(where: { $0.id == ingredient }), let item = recipe?.ingredients[index] {
            guard item.logMultiplier > 0 else { return self }
            var base = item.baseNutrients
            base.setNutrient(nutrient, to: Int((Double(amount) / item.logMultiplier).rounded()))
            recipe?.ingredients[index] = RecipeIngredient(
                id: item.id, sourceQuickAddID: item.sourceQuickAddID, name: item.name, baseCalories: item.baseCalories, baseNutrients: base,
                baseServingAmount: item.baseServingAmount, servingUnit: item.servingUnit, logMultiplier: item.logMultiplier,
                estimatedNutrients: marked(item.estimatedNutrients)
            )
            for key in [nutrient, NetCarbs.fiberOutsideCarbs] {
                if let total = recipe?.totalNutrients[key] { values[key] = total }
            }
        } else {
            values.setNutrient(nutrient, to: amount)
        }
        var copy = MealEntry(
            id: id, name: name, calories: calories, nutrientValues: values, loggedCount: loggedCount,
            servingAmount: servingAmount, servingUnit: servingUnit, loggedRecipe: recipe, createdAt: createdAt,
            mealGroup: mealGroup, timeZoneOffset: timeZoneOffset, exactNutrition: exactNutrition
        )
        copy.estimatedNutrients = recipe == nil ? marked(estimatedNutrients) : estimatedNutrients
        return copy
    }
}

/// Ways to fill in what foods don't list.
struct CanopyNutrientFiller {
    typealias Amounts = [(food: CanopyNutrientSources.Missing, amount: Int)]

    let add: (_ amounts: Amounts, _ nutrient: NutrientDefinition, _ isEstimate: Bool) -> Void
    let estimate: ([CanopyNutrientSources.Missing], NutrientDefinition) async throws -> Amounts

    /// What to ask, so every food comes back once and in order.
    static func question(_ foods: [CanopyNutrientSources.Missing], _ nutrient: NutrientDefinition) -> String {
        """
        How much \(nutrient.name.lowercased()) is in each of these foods, in exactly the amount given? Return one item per line, in the same \
        order and with the same name, for that whole amount. Always include \(nutrient.key) in nutrients, using your best estimate for a \
        typical version of the food when there is no exact number, and 0 only when it has none.
        \(foods.enumerated().map { "\($0.offset + 1). \($0.element.question)" }.joined(separator: "\n"))
        """
    }

    /// Matches the answers to the foods. A food AI described in another amount is scaled by its calories.
    static func amounts(
        from answers: [(name: String, calories: Int, amount: Int?)], for foods: [CanopyNutrientSources.Missing]
    ) -> Amounts {
        func key(_ name: String) -> String { name.lowercased().filter { $0.isLetter || $0.isNumber } }
        return foods.enumerated().compactMap { index, food in
            let answer = answers.count == foods.count ? answers[index] : answers.first { key($0.name) == key(food.name) }
            guard let answer, let amount = answer.amount else { return nil }
            let scale = answer.calories > 0 && food.calories > 0 ? Double(food.calories) / Double(answer.calories) : 1
            return (food, Int((Double(amount) * scale).rounded()))
        }
    }
}

/// Makes a nutrient on a day's page open the foods it came from.
struct CanopyNutrientButton<Label: View>: View {
    let sources: CanopyNutrientSources
    let filler: CanopyNutrientFiller
    @ViewBuilder let label: Label

    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: { label.contentShape(.rect) }
            .canopyTap(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(sources.nutrient.name)
            .accessibilityValue("\(sources.spokenTotal) of \(sources.goal) \(sources.nutrient.unit)")
            .accessibilityHint("Shows the foods it came from")
            .accessibilityAction { isOpen = true }
            .sheet(isPresented: $isOpen) { CanopyNutrientSourcesSheet(sources: sources, filler: filler) }
    }
}

/// A row for the nutrients below the food, with a chevron like other rows that open something.
struct CanopyNutrientRow: View {
    let sources: CanopyNutrientSources
    let filler: CanopyNutrientFiller
    var showsBar = true

    var body: some View {
        CanopyNutrientButton(sources: sources, filler: filler) {
            HStack(spacing: 12) {
                VStack(spacing: 8) {
                    LabeledContent(sources.nutrient.name) {
                        amount.monospacedDigit()
                    }
                    if showsBar {
                        CanopyBar(progress: Double(sources.total) / Double(max(sources.goal, 1)), color: Canopy.accent, track: Canopy.fill, showsOver: sources.isOver)
                    }
                }
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var amount: Text {
        let rest = " / \(sources.goal) \(sources.nutrient.unit)"
        guard sources.isOver else { return Text("\(sources.total)\(rest)") }
        return Text("\(Text("\(sources.total)").foregroundStyle(Canopy.overText).fontWeight(.semibold))\(rest)")
    }
}

private struct CanopyNutrientSourcesSheet: View {
    let sources: CanopyNutrientSources
    let filler: CanopyNutrientFiller

    @State private var height: CGFloat
    /// The food whose number is being typed.
    @State private var typing: CanopyNutrientSources.Missing?
    @State private var text = ""
    /// The nutrient AI is working out.
    @State private var estimating: String?
    @State private var failure: String?
    @State private var asking: CanopyAILock?
    @FocusState private var isTyping: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Taller lists scroll, and can be pulled up to the full screen.
    private static let tallest: CGFloat = 560

    init(sources: CanopyNutrientSources, filler: CanopyNutrientFiller) {
        self.sources = sources
        self.filler = filler
        let sections = Set(sources.missing.map(\.nutrient)).count
        let missing = CGFloat(sections) * 110 + CGFloat(sources.missing.count) * 58
        let row: CGFloat = sources.nutrient.key == NetCarbs.key ? 72 : 52
        _height = State(initialValue: 120 + CGFloat(max(sources.sources.count, sources.missing.isEmpty ? 1 : 0)) * row + missing)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                if sources.sources.isEmpty, sources.missing.isEmpty {
                    Text("Nothing logged has any.").foregroundStyle(Canopy.secondary)
                }
                ForEach(sources.sources) { row($0) }
                ForEach(NetCarbs.parts(of: sources.nutrient.key), id: \.self) { key in
                    let foods = sources.missing.filter { $0.nutrient == key }
                    if !foods.isEmpty { missing(foods, NutrientCatalog.definition(for: key)) }
                }
                if let failure {
                    Text(failure)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .padding(.top, 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .animation(.snappy, value: sources.sources)
        .animation(.snappy, value: sources.missing)
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: isTyping) { if !isTyping { finishTyping() } }
        .onDisappear(perform: finishTyping)
        .canopySubscribeSheet($asking)
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
        .canopyShortSheet()
    }

    private var detents: Set<PresentationDetent> {
        if typeSize.isAccessibilitySize { return [.large] }
        return height > Self.tallest ? [.height(Self.tallest), .large] : [.height(height)]
    }

    private var header: some View {
        let total = "\(sources.totalPrefix)\(sources.total.formatted())"
        return VStack(alignment: .leading, spacing: 2) {
            Text(sources.nutrient.name)
                .font(.headline)
                .foregroundStyle(Canopy.ink)
                .accessibilityAddTraits(.isHeader)
            Text("\(Text(total).foregroundStyle(sources.isOver ? Canopy.overText : Canopy.ink).fontWeight(.semibold)) of \(sources.goal.formatted()) \(sources.nutrient.unit)")
                .monospacedDigit()
                .foregroundStyle(Canopy.secondary)
                .accessibilityLabel("\(sources.spokenTotal) of \(sources.goal) \(sources.nutrient.unit)")
        }
        .padding(.bottom, 12)
    }

    private func row(_ source: CanopyNutrientSources.Source) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(source.name)
                    .fontWeight(.medium)
                    .canopyLineLimit(2)
                Spacer(minLength: 0)
                Text("\(source.isMost ? "up to " : source.isEstimate ? "about " : "")\(source.amount.formatted()) \(sources.nutrient.unit)")
                    .monospacedDigit()
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            .foregroundStyle(Canopy.ink)
            if let detail = source.detail {
                Text(detail).font(.subheadline).monospacedDigit().foregroundStyle(Canopy.secondary).padding(.top, -5)
            }
            // Against the biggest one, so the lengths compare the foods with each other.
            CanopyBar(
                progress: Double(source.amount) / Double(max(sources.sources.first?.amount ?? 1, 1)),
                color: Canopy.nutrient(sources.nutrient.key), track: .clear
            )
            .accessibilityHidden(true)
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Foods that don't list it

    private func missing(_ foods: [CanopyNutrientSources.Missing], _ nutrient: NutrientDefinition) -> some View {
        let isEstimating = estimating == nutrient.key
        return VStack(alignment: .leading, spacing: 0) {
            Text("\(nutrient.name) not listed")
                .font(.headline)
                .foregroundStyle(Canopy.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, sources.sources.isEmpty ? 4 : 18)
                .padding(.bottom, 4)
            ForEach(foods) { missingRow($0, nutrient) }
            Button { estimate(foods, nutrient) } label: {
                HStack(spacing: 8) {
                    if isEstimating { ProgressView().controlSize(.small) }
                    Text(isEstimating ? "Estimating…" : "Estimate with AI").fontWeight(.semibold)
                    if !isEstimating { CanopyAIStatus() }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
            .disabled(estimating != nil)
            .padding(.top, 12)
        }
    }

    private func missingRow(_ food: CanopyNutrientSources.Missing, _ nutrient: NutrientDefinition) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(food.name).fontWeight(.medium).foregroundStyle(Canopy.ink).canopyLineLimit(2)
                Text(food.detail).font(.subheadline).monospacedDigit().foregroundStyle(Canopy.secondary).canopyLineLimit(1)
            }
            Spacer(minLength: 0)
            if typing?.id == food.id {
                HStack(spacing: 4) {
                    TextField("0", text: $text)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .focused($isTyping)
                        .frame(width: 64)
                        .accessibilityLabel("\(nutrient.name) in \(food.name)")
                    Text(nutrient.unit).foregroundStyle(Canopy.secondary)
                }
                // In the place of the Add that opened it.
                Button("Save") { isTyping = false }
                    .fontWeight(.semibold)
                    .buttonStyle(.borderless)
                    .tint(Canopy.accent)
                    .frame(minHeight: 44)
            } else {
                Button("Add") { startTyping(food) }
                    .fontWeight(.semibold)
                    .buttonStyle(.borderless)
                    .tint(Canopy.accent)
                    .frame(minHeight: 44)
                    .accessibilityLabel("Add \(nutrient.name.lowercased()) to \(food.name)")
            }
        }
        .frame(minHeight: 56)
    }

    private func startTyping(_ food: CanopyNutrientSources.Missing) {
        Haptics.selection()
        let wasTyping = typing != nil
        isTyping = false
        finishTyping()
        Task {
            // The last field gives up the keyboard first, and the new one has to be on screen to take it.
            if wasTyping { try? await Task.sleep(for: .milliseconds(100)) }
            typing = food
            try? await Task.sleep(for: .milliseconds(50))
            isTyping = true
        }
    }

    /// An empty field adds nothing. A typed zero does, since the food really has none.
    private func finishTyping() {
        guard let food = typing else { return }
        typing = nil
        if let amount = Int(text.filter(\.isNumber)) {
            filler.add([(food, min(amount, 99_999))], NutrientCatalog.definition(for: food.nutrient), false)
            Haptics.notification(.success)
        }
        text = ""
    }

    private func estimate(_ foods: [CanopyNutrientSources.Missing], _ nutrient: NutrientDefinition) {
        isTyping = false
        guard !CanopyAIAccess.shared.isLocked else { return asking = .nutrients }
        failure = nil
        estimating = nutrient.key
        Task {
            do {
                let amounts = try await filler.estimate(foods, nutrient)
                if amounts.isEmpty {
                    failure = "AI couldn't tell. You can add a number yourself."
                } else {
                    filler.add(amounts, nutrient, true)
                    CanopyAIAccess.shared.countUse()
                    Haptics.notification(.success)
                }
            } catch {
                failure = (error as? AITextMealError)?.errorDescription ?? "Check your connection and try again."
            }
            estimating = nil
        }
    }
}
