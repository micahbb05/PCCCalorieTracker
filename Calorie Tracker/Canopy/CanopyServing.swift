import SwiftUI

/// How amounts of a unit are stepped and shown.
struct CanopyUnit {
    let name: String
    /// Distance between two marks on the ruler.
    let mark: Double
    /// Countable servings use discrete amounts instead of a fixed increment.
    private let nudge: Double?
    let top: Double

    let allowsZero: Bool
    var lowestMark: Int { allowsZero ? 0 : 1 }

    init(_ unit: String, allowsZero: Bool = false) {
        self.allowsZero = allowsZero
        name = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch name {
        case "oz", "oz.", "ounce", "ounces", "fl oz", "fl oz.", "floz", "fluid ounce", "fluid ounces": (mark, nudge, top) = (0.25, 0.5, 40)
        case "g", "gram", "grams", "grms", "mg", "milligram", "milligrams",
             "ml", "milliliter", "milliliters", "millilitre", "millilitres":
            (mark, nudge, top) = (5, 10, 1500)
        case "lb", "lbs", "pound", "pounds", "kg", "kilogram", "kilograms", "l", "liter", "liters", "litre", "litres":
            (mark, nudge, top) = (0.05, 0.25, 10)
        case Self.bodyWeight: (mark, nudge, top) = (0.1, 0.2, 1)
        case "cal": (mark, nudge, top) = (5, 25, 2000)
        case "min": (mark, nudge, top) = (1, 5, 300)
        case "mi": (mark, nudge, top) = (0.1, 0.5, 60)
        case "cup", "cups", "tbsp", "tablespoon", "tablespoons", "tsp", "teaspoon", "teaspoons", "pt", "qt", "gal":
            (mark, nudge, top) = (0.25, 0.5, 24)
        default: (mark, nudge, top) = (0.25, nil, 24)
        }
    }

    /// Weighed and metered amounts are exact, so they are typed. Cups, spoons and counted items suit the ruler.
    var opensKeyboard: Bool {
        if normalizedRecipeMeasurement(amount: 1, unit: name)?.isWeight == true { return true }
        return ["ml", "milliliter", "milliliters", "millilitre", "millilitres", "fl oz", "floz", "fluid ounce", "fluid ounces"]
            .contains(name.replacingOccurrences(of: ".", with: ""))
    }

    func nextAmount(after amount: Double) -> Double {
        // From below the first step, land on it. Miles went 0.1, 0.6, 1.1 instead of 0.5 and 1.
        if let nudge { return amount < nudge ? nudge : amount + nudge }
        if amount < 0.25 { return 0.25 }
        if amount < 0.5 { return 0.5 }
        return amount.rounded(.down) + 1
    }

    func previousAmount(before amount: Double) -> Double {
        if let nudge { return max(amount - nudge, allowsZero ? 0 : mark) }
        if allowsZero && amount <= mark { return 0 }
        if amount <= 0.5 { return 0.25 }
        if amount <= 1 { return 0.5 }
        return amount.rounded(.up) - 1
    }

    /// The nearest amount a kitchen scale would show: whole grams, or tenths of an ounce. Other units stay exact.
    func measurable(_ amount: Double) -> Double {
        let perUnit: Double
        switch name.replacingOccurrences(of: ".", with: "") {
        case "g", "gram", "grams", "grms", "mg", "milligram", "milligrams",
             "ml", "milliliter", "milliliters", "millilitre", "millilitres": perUnit = 1
        case "oz", "ounce", "ounces", "fl oz", "floz", "fluid ounce", "fluid ounces": perUnit = 10
        default: return amount
        }
        guard amount > 0 else { return amount }
        return max((amount * perUnit).rounded(), 1) / perUnit
    }

    func accepts(_ amount: Double) -> Bool {
        amount > 0 || (allowsZero && amount == 0)
    }

    /// Pounds on a scale, in tenths. A pound of food moves in larger steps.
    static let bodyWeight = "lb of body weight"

    func label(for amount: Double) -> String {
        if name == Self.bodyWeight { return "lb" }
        return ["cal", "min", "mi"].contains(name) ? name : inflectServingUnitToken(name, quantity: amount)
    }

    func text(_ amount: Double) -> String { "\(Self.number(amount)) \(label(for: amount))" }

    static func number(_ amount: Double) -> String {
        amount.formatted(.number.precision(.fractionLength(0...2)))
    }
}

extension EnvironmentValues {
    /// Set where the screen shows what is left of today, so it can follow an amount being changed.
    @Entry var canopyAmountDraft: CanopyAmountDraft?
}

/// The food whose amount is being changed, before it is confirmed.
/// Only what shows the totals reads this, so dragging the ruler doesn't redraw the whole screen.
@Observable
final class CanopyAmountDraft {
    var portion: CanopyPortion?

    /// The picked foods as they would be if the amount were confirmed now.
    func applied(to picked: [CanopyPortion]) -> [CanopyPortion] {
        guard let portion else { return picked }
        guard let index = picked.firstIndex(where: { $0.id == portion.id }) else { return picked + [portion] }
        var result = picked
        result[index] = portion
        return result
    }
}

/// Shows how much of a food, and opens a quick way to change it.
struct CanopyServingButton: View {
    enum Look {
        case capsule
        /// Blue text, for rows where a capsule would be too much.
        case quiet
        /// Gray, right after a food's name. It takes no more room than its words, but can be tapped just past them.
        case beside
        /// Beside, over the same words already drawn in the name's text, so it draws nothing itself.
        case over
    }

    let name: String
    let amount: Double
    let unit: String
    /// Calories in one unit.
    let caloriesPerUnit: Double
    var allowsZero = false
    var requiresConfirmation = false
    var look = Look.capsule
    /// Opens the sheet when set, for a row that opens it from anywhere. Goes back to false by itself.
    var request: Binding<Bool> = .constant(false)
    /// Shows "Edit food" in the sheet, for everything but the amount. An amount not saved yet is dropped.
    var onEdit: (() -> Void)?
    /// Puts the calories after the amount.
    var showsCalories = false
    /// Takes the button's place, for the calories at the top of a page. The sheet then starts with the calories.
    var total: CanopyFoodTotal?
    /// Takes the place of `onChange` when calories were set, for foods whose parts have to be weighed too.
    var onSetCalories: ((Double) -> Void)?
    /// Follows the calories being set, and gets nil when the amount is used instead or the sheet closes.
    var onDraftCalories: (Double?) -> Void = { _ in }
    /// Follows the amount while the sheet is open, and gets nil when it closes.
    var onDraft: (Double?) -> Void = { _ in }
    /// One serving in `unit`, to start from when the unit is changed. The amount itself when nil.
    var servingSize: Double?
    /// What the package calls that serving.
    var servingCount: CanopyServingCount?
    /// What the food weighs in other units, when the food list says.
    var units: FoodUnits?
    /// Takes the place of `onChange` when the unit was changed too. Nil when it can't be.
    var onChangeUnit: ((CanopyUnitChange) -> Void)?
    let onChange: (Double) -> Void

    @State private var isOpen = false
    @State private var draft: Double = 1
    /// The unit being used in the sheet, and how many of it are in one `unit`.
    @State private var draftUnit = ""
    @State private var ratio: Double = 1
    /// As the sheet opened, so nothing jumps while it closes on a changed food.
    @State private var opened = (caloriesPerUnit: 0.0, amount: 0.0, servingSize: 1.0)
    @State private var isChangingUnit = false
    @State private var isDone = false
    /// Edit food was tapped, and opens once the sheet is gone.
    @State private var isEditing = false
    @State private var isZeroTyped = false
    /// The calories are being set, and the amount follows them.
    @State private var isByCalories = false
    @State private var typedCalories: Double = 0
    /// The calories to reach, until the amount is changed directly.
    @State private var calorieGoal: Double?
    @State private var sheetHeight: CGFloat = 290
    @Environment(\.dynamicTypeSize) private var typeSize

    private var calories: Int { Int((caloriesPerUnit * amount).rounded()) }
    private var isQuiet: Bool { look != .capsule }
    private var isBeside: Bool { look == .beside || look == .over }
    /// Calories in one of the unit being used in the sheet.
    private var draftCaloriesPerUnit: Double { opened.caloriesPerUnit / ratio }
    private var draftCalories: Int { isZeroTyped ? 0 : Int((draftCaloriesPerUnit * draft).rounded()) }

    /// In `unit`, whatever unit the sheet shows.
    private var openAmount: Double? { isOpen ? (isZeroTyped ? 0 : draft / ratio) : nil }
    private var openCalories: Double? { isOpen && !isZeroTyped ? calorieGoal : nil }

    var body: some View {
        let unitInfo = CanopyUnit(unit)
        Button(action: open) {
            if let total { total } else { amountLabel(unitInfo) }
        }
        .canopyTap(.plain)
        .padding(.horizontal, isBeside ? -8 : 0)
        .padding(.vertical, isBeside ? -12 : 0)
        .accessibilityLabel(total.map { "\($0.calories.formatted()) \($0.caption)" } ?? "Serving of \(name)")
        .accessibilityValue(total != nil ? "" : showsCalories ? "\(unitInfo.text(amount)), \(calories.formatted()) calories" : unitInfo.text(amount))
        .accessibilityHint(total != nil ? "Sets the calories" : "")
        // A sheet rather than a popover: it rides above the keyboard instead of being re-anchored by it.
        .sheet(isPresented: $isOpen) {
            guard isEditing else { return }
            isEditing = false
            onEdit?()
        } content: {
            Group {
                if typeSize.isAccessibilitySize {
                    // Too tall to sit above the keyboard whole, so it scrolls with Done always in reach.
                    ScrollView { sheetControls.padding(.top, 26) }
                        .scrollBounceBehavior(.basedOnSize)
                        .safeAreaInset(edge: .bottom) {
                            if !isChangingUnit {
                                doneButton
                                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                                    .padding(.vertical, 12)
                            }
                        }
                        .presentationDetents([.large])
                } else {
                    VStack(spacing: 18) {
                        sheetControls
                        if !isChangingUnit { doneButton }
                    }
                    .padding(.top, 26)
                    .padding(.bottom, 12)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { sheetHeight = $0 }
                    .presentationDetents([.height(sheetHeight)])
                }
            }
            .presentationDragIndicator(.visible)
            .canopyShortSheet()
            .closesFromTopWhileTyping()
        }
        .onChange(of: request.wrappedValue) { _, isRequested in
            guard isRequested else { return }
            request.wrappedValue = false
            open()
        }
        .onChange(of: openAmount) { _, amount in onDraft(amount) }
        .onChange(of: openCalories) { _, calories in onDraftCalories(calories) }
        .onDisappear {
            guard isOpen else { return }
            onDraft(nil)
            onDraftCalories(nil)
        }
        .onChange(of: isOpen) { _, open in
            // Existing ingredient and review editors still save edits on swipe.
            if !requiresConfirmation, !open, !isDone, draft != opened.amount || draftUnit != unit || calorieGoal != nil { save() }
        }
    }

    private func open() {
        draft = amount
        draftUnit = unit
        ratio = 1
        opened = (caloriesPerUnit, amount, servingSize ?? amount)
        isChangingUnit = false
        isDone = false
        isEditing = false
        isByCalories = false
        calorieGoal = nil
        if total != nil, caloriesPerUnit > 0 { switchWhatIsSet() }
        isOpen = true
    }

    @ViewBuilder
    private func amountLabel(_ unitInfo: CanopyUnit) -> some View {
        let number = Text(CanopyUnit.number(amount)).fontWeight(isQuiet ? .regular : .semibold)
        let serving = Text("\(number) \(unitInfo.label(for: amount))")
            .foregroundStyle(look == .over ? Color.clear : isBeside ? Canopy.secondary : isQuiet ? Canopy.accent : Canopy.servingText)
        // Only the part that can be changed is blue.
        let total = Text(showsCalories ? " · \(calories.formatted())" : "")
            .foregroundStyle(isQuiet ? Canopy.secondary : Canopy.servingText)
        Text("\(serving)\(total)")
            .font(.subheadline)
            .monospacedDigit()
            .canopyLineLimit(1)
            .contentTransition(.numericText())
            .padding(.horizontal, isBeside ? 8 : isQuiet ? 0 : 12)
            .padding(.vertical, isBeside ? 12 : 7)
            .glassEffect(isQuiet ? .identity : .regular.interactive(), in: .capsule)
            .frame(minWidth: isBeside ? nil : 44, minHeight: isBeside ? nil : 44, alignment: !isQuiet ? .center : typeSize.isAccessibilitySize ? .leading : .trailing)
            .contentShape(.rect)
    }

    private func save() {
        if draftUnit != unit, let onChangeUnit {
            onChangeUnit(CanopyUnitChange(unit: draftUnit, ratio: ratio, amount: draft))
        } else if let calorieGoal, let onSetCalories {
            onSetCalories(calorieGoal)
        } else {
            onChange(draft)
        }
    }

    @ViewBuilder
    private var sheetControls: some View {
        if isChangingUnit {
            CanopyUnitControl(
                name: name,
                calories: draftCalories,
                options: CanopyUnitOptions(amount: draft, unit: draftUnit, servingSize: opened.servingSize * ratio, count: servingCount, known: units),
                original: draftUnit == unit ? nil : (unit, (draft / ratio * 100).rounded() / 100),
                onBack: { isChangingUnit = false },
                onUse: useUnit
            )
        } else {
            amountControls
        }
    }

    /// The same food under another name, so its calories stay.
    private func useUnit(_ amount: Double, _ newUnit: String) {
        if newUnit == unit {
            draft /= ratio
            ratio = 1
        } else {
            ratio *= amount / draft
            draft = amount
        }
        draftUnit = newUnit
        isChangingUnit = false
    }

    private var amountControls: some View {
        VStack(spacing: 18) {
            VStack(spacing: 2) {
                Text(name)
                    .font(.subheadline)
                    .foregroundStyle(Canopy.secondary)
                    .canopyCentered()
                    .canopyLineLimit(1)
                if opened.caloriesPerUnit > 0 {
                    Button(action: switchWhatIsSet) {
                        other(isByCalories ? CanopyUnit(draftUnit).text(isZeroTyped ? 0 : draft) : "\(draftCalories.formatted()) cal")
                            .foregroundStyle(Canopy.accent)
                            // Easier to hit, without moving anything.
                            .contentShape(.rect.inset(by: -12))
                    }
                    .canopyTap(.plain)
                    .accessibilityHint(isByCalories ? "Sets the amount instead" : "Sets the calories instead")
                } else {
                    other("\(draftCalories.formatted()) cal").foregroundStyle(Canopy.ink)
                }
            }
            Group {
                if isByCalories {
                    CanopyAmountControl(
                        amount: Binding(get: { typedCalories }, set: setCalories), unit: "cal", allowsZero: allowsZero,
                        startsTyping: true, isZeroTyped: $isZeroTyped
                    )
                } else {
                    CanopyAmountControl(
                        amount: Binding(get: { draft }, set: setAmount), unit: draftUnit, allowsZero: allowsZero,
                        startsTyping: CanopyUnit(draftUnit).opensKeyboard, isZeroTyped: $isZeroTyped
                    )
                }
            }
            .padding(.horizontal, 20)
            if onChangeUnit != nil, !isByCalories {
                Button("Change unit") { isChangingUnit = true }
                    .fontWeight(.medium)
                    .foregroundStyle(Canopy.accent)
                    .contentShape(.rect.inset(by: -12))
                    .canopyTap(.plain)
                    .disabled(isZeroTyped || draft <= 0)
            }
            if onEdit != nil {
                Button("Edit food") {
                    isEditing = true
                    isOpen = false
                }
                .fontWeight(.medium)
                .foregroundStyle(Canopy.accent)
                .contentShape(.rect.inset(by: -12))
                .canopyTap(.plain)
            }
        }
    }

    /// The one not being set: the calories, or the amount when it follows them.
    private func other(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .monospacedDigit()
            .contentTransition(.numericText())
            .canopyCentered()
    }

    private func switchWhatIsSet() {
        if !isByCalories { typedCalories = max((draftCaloriesPerUnit * draft).rounded(), draft > 0 ? 1 : 0) }
        isByCalories.toggle()
    }

    private func setAmount(_ amount: Double) {
        // The control shows two decimals, and can hand the same amount back rounded.
        guard abs(amount - draft) > 0.005 else { return }
        draft = amount
        calorieGoal = nil
    }

    private func setCalories(_ calories: Double) {
        typedCalories = calories
        calorieGoal = calories
        draft = CanopyUnit(draftUnit).measurable(calories / draftCaloriesPerUnit)
    }

    private var doneButton: some View {
        Button {
            save()
            isDone = true
            isOpen = false
        } label: {
            Text("Done").fontWeight(.semibold).frame(maxWidth: .infinity)
        }
        .canopyTap(.glassProminent)
        .tint(Canopy.button)
        .controlSize(.large)
        .disabled(isZeroTyped)
        .padding(.horizontal, 20)
    }
}

/// Observe taps outside the amount without consuming taps on the sheet's buttons.
private struct AmountTapObserver: UIViewRepresentable {
    let endEditing: () -> Void

    final class Marker: UIView, UIGestureRecognizerDelegate {
        var endAmountEditing: (() -> Void)?
        private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(tapped))

        override func didMoveToWindow() {
            super.didMoveToWindow()
            tap.view?.removeGestureRecognizer(tap)
            tap.cancelsTouchesInView = false
            tap.delegate = self
            window?.addGestureRecognizer(tap)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            !bounds.contains(touch.location(in: self))
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc private func tapped() {
            endAmountEditing?()
        }
    }

    func makeUIView(context: Context) -> Marker {
        let marker = Marker()
        marker.isUserInteractionEnabled = false
        return marker
    }

    func updateUIView(_ marker: Marker, context: Context) {
        marker.endAmountEditing = endEditing
    }
}

/// Minus, a number you can type over, plus, and a ruler to drag.
struct CanopyAmountControl: View {
    @Binding var amount: Double
    let unit: String
    var allowsZero = false
    /// Amounts to pick with one tap, for exercise. Servings don't have any.
    var common: [Double] = []
    /// Opens the keyboard as soon as the control appears.
    var startsTyping = false
    /// How far the ruler goes to each side of the starting amount, instead of from zero.
    var rulerSpan: Double?
    /// True while the field shows a zero that can't be used, so the screen doesn't act on the amount before it.
    var isZeroTyped: Binding<Bool> = .constant(false)

    @State private var text = ""
    /// Fixed while the control is up, so nothing moves or resizes as the amount changes.
    @State private var bottom: Double = 0
    @State private var top: Double = 0
    @State private var selecting: Task<Void, Never>?
    @State private var padEditorVisible = false
    /// The last change came from the keyboard, so the text is already ahead of the amount.
    @State private var isAmountTyped = false
    @FocusState private var isTyping: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let info = CanopyUnit(unit, allowsZero: allowsZero)
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                CanopyUsualTextOnly { nudgeButton("Less", "minus") { info.previousAmount(before: amount) } }
                CanopyStackingRow(alignment: .firstTextBaseline, spacing: 6, stackedAlignment: .center, stackedSpacing: 0) {
                    if UIDevice.current.userInterfaceIdiom == .pad {
                        if padEditorVisible {
                            amountField
                                .onAppear { isTyping = true }
                                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
                                    finishPadEditing()
                                }
                                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { event in
                                    // On iPad the full keyboard can collapse to just the shortcut bar.
                                    guard let start = event.userInfo?[UIResponder.keyboardFrameBeginUserInfoKey] as? CGRect,
                                          let end = event.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
                                          start.height > 120, end.height < 120 || end.minY >= start.maxY - 1 else { return }
                                    finishPadEditing()
                                }
                        } else {
                            Text(plain(amount))
                                .font(.system(.largeTitle, weight: .semibold))
                                .monospacedDigit()
                                .fixedSize()
                                .accessibilityLabel("Amount")
                                .accessibilityValue(plain(amount))
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { padEditorVisible = true }
                        }
                    } else {
                        amountField
                    }
                    Text(info.label(for: amount))
                        .foregroundStyle(Canopy.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.6 : 1)
                }
                .foregroundStyle(Canopy.ink)
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
                .onTapGesture { beginEditing() }
                .background {
                    if padEditorVisible {
                        AmountTapObserver { finishPadEditing() }
                    }
                }
                CanopyUsualTextOnly { nudgeButton("More", "plus") { info.nextAmount(after: amount) } }
            }
            if typeSize.isAccessibilitySize {
                CanopyLargeNudges {
                    largeNudge("Less", "minus") { info.previousAmount(before: amount) }
                } plus: {
                    largeNudge("More", "plus") { info.nextAmount(after: amount) }
                }
            } else {
                CanopyRuler(
                    value: Binding(get: { amount }, set: pick), mark: info.mark, top: max(info.top, top),
                    first: Int((bottom / info.mark).rounded()), lowest: info.lowestMark
                )
                    .id("\(info.name) \(top)")
            }
            if !common.isEmpty {
                CanopyStackingRow(spacing: 8, stackedAlignment: .center, stackedSpacing: 10) {
                    ForEach(common, id: \.self) { value in
                        Button(info.text(value)) {
                            isTyping = false
                            pick(value)
                        }
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .canopyTap(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .tint(Canopy.accent)
            }
        }
        .onAppear {
            text = plain(amount)
            if let rulerSpan {
                bottom = max(amount - rulerSpan, 0)
                top = amount + rulerSpan
            } else {
                top = amount * 1.5
            }
            if startsTyping { beginEditing() }
        }
        .onChange(of: amount) { _, new in
            // Typing sets the amount itself. While typing quickly this can arrive after the next digit,
            // and must not put the shorter number back.
            guard !(isTyping && isAmountTyped), parsed(text) != new else { return }
            text = plain(new)
            if isTyping { selectNumber() }
        }
        .onChange(of: text) { _, new in
            let value = parsed(new)
            isZeroTyped.wrappedValue = value.map { !info.accepts($0) } ?? false
            if let value, info.accepts(value), value != amount {
                isAmountTyped = isTyping
                amount = min(value, 100_000)
                if value > 100_000 { text = plain(100_000) }
            }
        }
        .onDisappear { isZeroTyped.wrappedValue = false }
        .onChange(of: isTyping) { _, typing in
            if typing {
                selectNumber()
            } else {
                if padEditorVisible { finishPadEditing() }
                text = plain(amount)
            }
        }
    }

    private var amountField: some View {
        TextField(plain(amount), text: $text)
            .font(.system(.largeTitle, weight: .semibold))
            .monospacedDigit()
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .fixedSize()
            .focused($isTyping)
            .accessibilityLabel("Amount")
    }

    private func beginEditing() {
        if UIDevice.current.userInterfaceIdiom == .pad {
            padEditorVisible = true
        } else {
            isTyping = true
        }
    }

    private func finishPadEditing() {
        guard padEditorVisible else { return }
        selecting?.cancel()
        isTyping = false
        padEditorVisible = false
    }

    /// Sets the amount with the ruler or a button.
    private func pick(_ value: Double) {
        isAmountTyped = false
        amount = value
    }

    /// Selected, so typing replaces the number.
    private func selectNumber() {
        selecting?.cancel()
        selecting = Task {
            // A tap places the cursor after focus arrives, and the ruler changes the number many times a second.
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled, isTyping else { return }
            UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
        }
    }

    private func nudge(to value: Double) {
        isTyping = false
        pick((value * 100).rounded() / 100)
        Haptics.selection()
    }

    private func largeNudge(_ title: String, _ symbol: String, to value: @escaping () -> Double) -> some View {
        Button { nudge(to: value()) } label: { CanopyLargeNudges<EmptyView, EmptyView>.symbol(symbol) }
            .accessibilityLabel(title)
    }

    private func nudgeButton(_ title: String, _ symbol: String, to value: @escaping () -> Double) -> some View {
        Button { nudge(to: value()) } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .frame(width: 26, height: 26)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(title)
    }

    private func plain(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
    }

    private func parsed(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }
}

/// A strip of marks dragged under a fixed pointer.
struct CanopyRuler: View {
    @Binding var value: Double
    let mark: Double
    /// Marks are multiples of `mark`, from `first` to `count`.
    let first: Int
    let count: Int
    /// The lowest mark that can be picked.
    let lowest: Int
    let spacing: CGFloat
    /// Called when the strip stops moving.
    let onRest: () -> Void

    @State private var scroll: ScrollPosition
    @State private var index: Int
    @State private var isDragging = false

    init(
        value: Binding<Double>,
        mark: Double,
        top: Double,
        first: Int = 0,
        lowest: Int = 1,
        spacing: CGFloat = 11,
        onRest: @escaping () -> Void = {}
    ) {
        _value = value
        self.mark = mark
        self.first = first
        self.lowest = max(lowest, first)
        self.spacing = spacing
        self.onRest = onRest
        count = Int((top / mark).rounded())
        let start = Int((value.wrappedValue / mark).rounded())
        _index = State(initialValue: start)
        _scroll = State(initialValue: ScrollPosition(x: CGFloat(start - first) * spacing))
    }

    private var nearest: Int { min(max(Int((value / mark).rounded()), first), count) }
    private func offset(_ index: Int) -> CGFloat { CGFloat(index - first) * spacing }

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.horizontal) {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(first...count, id: \.self) { index in
                        Capsule()
                            .fill(index.isMultiple(of: 4) ? Canopy.secondary : Canopy.secondary.opacity(0.4))
                            .frame(width: 2, height: index.isMultiple(of: 4) ? 22 : 13)
                            .frame(width: spacing, height: 34, alignment: .bottom)
                    }
                }
                // Puts the first and last marks under the pointer, so mark n sits at exactly n spacings.
                .padding(.horizontal, max((proxy.size.width - spacing) / 2, 0))
            }
            .scrollIndicators(.hidden)
            .scrollPosition($scroll)
            .scrollTargetBehavior(Snap(spacing: spacing))
            .onScrollGeometryChange(for: Int.self) { Int(($0.contentOffset.x / spacing).rounded()) } action: { _, new in
                guard isDragging else { return }
                index = min(max(new + first, lowest), count)
                value = (Double(index) * mark * 100).rounded() / 100
            }
            .onScrollPhaseChange { _, phase in
                isDragging = phase == .interacting || phase == .decelerating
                if phase == .idle { onRest() }
            }
            .onAppear { scroll.scrollTo(x: offset(nearest)) }
        }
        .frame(height: 34)
        .overlay(alignment: .bottom) {
            Capsule().fill(Canopy.accent).frame(width: 3, height: 34).allowsHitTesting(false)
        }
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2), .init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
        }
        .onChange(of: value) {
            guard !isDragging else { return }
            let isNear = abs(nearest - index) <= 12
            index = nearest
            withAnimation(isNear ? .snappy : nil) { scroll.scrollTo(x: offset(nearest)) }
        }
        .sensoryFeedback(.selection, trigger: index)
        .accessibilityHidden(true)
    }

    private struct Snap: ScrollTargetBehavior {
        let spacing: CGFloat

        func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
            target.rect.origin.x = (target.rect.minX / spacing).rounded() * spacing
        }
    }
}
