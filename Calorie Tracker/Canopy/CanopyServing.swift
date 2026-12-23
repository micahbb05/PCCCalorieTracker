import SwiftUI

/// How amounts of a unit are stepped and shown.
struct CanopyUnit {
    let name: String
    /// Distance between two marks on the ruler.
    let mark: Double
    /// Countable servings use discrete amounts instead of a fixed increment.
    private let nudge: Double?
    let top: Double

    init(_ unit: String) {
        name = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch name {
        case "oz", "ounce", "ounces", "fl oz": (mark, nudge, top) = (0.25, 0.5, 40)
        case "g", "gram", "grams", "grms", "ml": (mark, nudge, top) = (5, 10, 1500)
        case "lb", "lbs", "kg", "l": (mark, nudge, top) = (0.05, 0.25, 10)
        case "cal": (mark, nudge, top) = (5, 25, 2000)
        case "min": (mark, nudge, top) = (1, 5, 300)
        case "mi": (mark, nudge, top) = (0.1, 0.5, 60)
        case "cup", "cups", "tbsp", "tablespoon", "tablespoons", "tsp", "teaspoon", "teaspoons",
             "pound", "pounds", "kilogram", "kilograms", "liter", "liters", "milliliter", "milliliters",
             "fluid ounce", "fluid ounces", "fl oz.", "oz.", "mg", "pt", "qt", "gal":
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
        if let nudge { return amount + nudge }
        if amount < 0.25 { return 0.25 }
        if amount < 0.5 { return 0.5 }
        return amount.rounded(.down) + 1
    }

    func previousAmount(before amount: Double) -> Double {
        if let nudge { return max(amount - nudge, mark) }
        if amount <= 0.5 { return 0.25 }
        if amount <= 1 { return 0.5 }
        return amount.rounded(.up) - 1
    }

    func label(for amount: Double) -> String {
        ["cal", "min", "mi"].contains(name) ? name : inflectServingUnitToken(name, quantity: amount)
    }

    func text(_ amount: Double) -> String { "\(Self.number(amount)) \(label(for: amount))" }

    static func number(_ amount: Double) -> String {
        amount.formatted(.number.precision(.fractionLength(0...2)))
    }
}

/// Shows how much of a food, and opens a quick way to change it.
struct CanopyServingButton: View {
    let name: String
    let amount: Double
    let unit: String
    /// Calories in one unit.
    let caloriesPerUnit: Double
    var recent: [Double] = []
    var requiresConfirmation = false
    let onChange: (Double) -> Void

    @State private var isOpen = false
    @State private var draft: Double = 1
    @State private var sheetHeight: CGFloat = 290

    var body: some View {
        let unitInfo = CanopyUnit(unit)
        Button {
            draft = amount
            isOpen = true
        } label: {
            Text("\(Text(CanopyUnit.number(amount)).fontWeight(.semibold)) \(unitInfo.label(for: amount))")
                .font(.subheadline)
                .monospacedDigit()
                .lineLimit(1)
                .contentTransition(.numericText())
                .foregroundStyle(Canopy.servingText)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .glassEffect(.regular.interactive(), in: .capsule)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .canopyTap(.plain)
        .accessibilityLabel("Serving of \(name)")
        .accessibilityValue(unitInfo.text(amount))
        // A sheet rather than a popover: it rides above the keyboard instead of being re-anchored by it.
        .sheet(isPresented: $isOpen) {
            VStack(spacing: 18) {
                VStack(spacing: 2) {
                    Text(name)
                        .font(.subheadline)
                        .foregroundStyle(Canopy.secondary)
                        .lineLimit(1)
                    Text("\(Int((caloriesPerUnit * draft).rounded()).formatted()) cal")
                        .font(.headline)
                        .monospacedDigit()
                        .foregroundStyle(Canopy.ink)
                        .contentTransition(.numericText())
                }
                CanopyAmountControl(amount: $draft, unit: unit, recent: recent, startsTyping: unitInfo.opensKeyboard)
                    .padding(.horizontal, 20)
                Button {
                    onChange(draft)
                    isOpen = false
                } label: {
                    Text("Done").fontWeight(.semibold).frame(maxWidth: .infinity)
                }
                .canopyTap(.glassProminent)
                .tint(Canopy.button)
                .controlSize(.large)
                .padding(.horizontal, 20)
            }
            .padding(.top, 26)
            .padding(.bottom, 12)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { sheetHeight = $0 }
            .presentationDetents([.height(sheetHeight)])
            .presentationDragIndicator(.visible)
        }
        .onChange(of: isOpen) { _, open in
            // Existing ingredient and review editors still save edits on swipe.
            if !requiresConfirmation, !open, draft != amount { onChange(draft) }
        }
    }
}

/// Minus, a number you can type over, plus, a ruler to drag, and the amounts used before.
struct CanopyAmountControl: View {
    @Binding var amount: Double
    let unit: String
    var recent: [Double] = []
    /// Opens the keyboard as soon as the control appears.
    var startsTyping = false

    @State private var text = ""
    /// Fixed while the control is up, so nothing moves or resizes as the amount changes.
    @State private var choices: [Double] = []
    @State private var top: Double = 0
    @FocusState private var isTyping: Bool

    var body: some View {
        let info = CanopyUnit(unit)
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                nudgeButton("Less", "minus") { info.previousAmount(before: amount) }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    TextField(plain(amount), text: $text)
                        .font(.system(.largeTitle, weight: .semibold))
                        .monospacedDigit()
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .fixedSize()
                        .focused($isTyping)
                        .accessibilityLabel("Amount")
                    Text(info.label(for: amount))
                        .foregroundStyle(Canopy.secondary)
                        .lineLimit(1)
                }
                .foregroundStyle(Canopy.ink)
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
                .onTapGesture { isTyping = true }
                nudgeButton("More", "plus") { info.nextAmount(after: amount) }
            }
            CanopyRuler(value: $amount, mark: info.mark, top: max(info.top, top))
                .id("\(info.name) \(top)")
            if !choices.isEmpty {
                HStack(spacing: 8) {
                    ForEach(choices, id: \.self) { value in
                        Button(info.text(value)) {
                            isTyping = false
                            amount = value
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
            top = amount * 1.5
            choices = Array(recent.filter { abs($0 - amount) > 0.001 }.prefix(3))
            if startsTyping { isTyping = true }
        }
        .onChange(of: amount) { _, new in
            // Never rewrite the number under someone's typing.
            if !isTyping, parsed(text) != new { text = plain(new) }
        }
        .onChange(of: text) { _, new in
            if let value = parsed(new), value > 0, value != amount { amount = min(value, 100_000) }
        }
        .onChange(of: isTyping) { _, typing in
            if typing {
                // Selected, so typing replaces it. A tap places the cursor after focus arrives, so wait for that.
                Task {
                    try? await Task.sleep(for: .milliseconds(50))
                    guard isTyping else { return }
                    UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
                }
            } else {
                text = plain(amount)
            }
        }
    }

    private func nudgeButton(_ title: String, _ symbol: String, to value: @escaping () -> Double) -> some View {
        Button {
            isTyping = false
            amount = (value() * 100).rounded() / 100
            Haptics.selection()
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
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
private struct CanopyRuler: View {
    @Binding var value: Double
    let mark: Double
    let count: Int

    fileprivate static let spacing: CGFloat = 11
    @State private var scroll: ScrollPosition
    @State private var index: Int
    @State private var isDragging = false

    init(value: Binding<Double>, mark: Double, top: Double) {
        _value = value
        self.mark = mark
        count = Int((top / mark).rounded())
        let start = Int((value.wrappedValue / mark).rounded())
        _index = State(initialValue: start)
        _scroll = State(initialValue: ScrollPosition(x: CGFloat(start) * Self.spacing))
    }

    private var nearest: Int { min(max(Int((value / mark).rounded()), 0), count) }

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.horizontal) {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(0...count, id: \.self) { index in
                        Capsule()
                            .fill(index.isMultiple(of: 4) ? Canopy.secondary : Canopy.secondary.opacity(0.4))
                            .frame(width: 2, height: index.isMultiple(of: 4) ? 22 : 13)
                            .frame(width: Self.spacing, height: 34, alignment: .bottom)
                    }
                }
                // Puts the first and last marks under the pointer, so mark n sits at exactly n spacings.
                .padding(.horizontal, max((proxy.size.width - Self.spacing) / 2, 0))
            }
            .scrollIndicators(.hidden)
            .scrollPosition($scroll)
            .scrollTargetBehavior(Snap())
            .onScrollGeometryChange(for: Int.self) { Int(($0.contentOffset.x / Self.spacing).rounded()) } action: { _, new in
                guard isDragging else { return }
                index = min(max(new, 1), count)
                value = (Double(index) * mark * 100).rounded() / 100
            }
            .onScrollPhaseChange { _, phase in
                isDragging = phase == .interacting || phase == .decelerating
            }
            .onAppear { scroll.scrollTo(x: CGFloat(nearest) * Self.spacing) }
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
            withAnimation(isNear ? .snappy : nil) { scroll.scrollTo(x: CGFloat(nearest) * Self.spacing) }
        }
        .sensoryFeedback(.selection, trigger: index)
        .accessibilityHidden(true)
    }

    private struct Snap: ScrollTargetBehavior {
        func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
            target.rect.origin.x = (target.rect.minX / CanopyRuler.spacing).rounded() * CanopyRuler.spacing
        }
    }
}
