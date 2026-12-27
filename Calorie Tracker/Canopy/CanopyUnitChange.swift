import SwiftUI

/// The same amount of food said another way: 21 g of cheese is 1 slice.
struct CanopyUnitChange {
    let unit: String
    /// New units in one old unit.
    let ratio: Double
    /// How much was picked, in the new unit.
    let amount: Double
}

/// What a package calls its serving, such as the 1 slice in "1 slice (21 g)".
struct CanopyServingCount: Equatable {
    let count: Double
    let unit: String

    init(count: Double, unit: String) {
        self.count = count
        self.unit = unit
    }

    /// Nil when the label only gives a weight or volume.
    init?(label: String?) {
        guard let label else { return nil }
        let pattern = #/(\d+/\d+|\d+(?:[.,]\d+)?)\s*([A-Za-z]+(?: [A-Za-z]+)?)\s*(?=[(|,)/\d]|$)/#
        for match in label.matches(of: pattern) {
            let unit = CanopyUnit.singular(String(match.2))
            // Open Food Facts also writes weights as "GRM", "MLT" and "ONZ".
            let isMeasure = ["g", "gram", "grm", "mg", "kg", "oz", "onz", "ounce", "lb", "pound", "ml", "mlt", "l", "liter", "litre", "fl oz", "fluid ounce"].contains(unit)
            guard !isMeasure, unit.count <= 18, unit != "serving", unit != "portion" else { continue }
            let parts = match.1.split(separator: "/").compactMap { Double($0.replacing(",", with: ".")) }
            let count = parts.count == 2 && parts[1] > 0 ? parts[0] / parts[1] : parts.first ?? 0
            // "1/12 pizza" would only offer an odd fraction.
            guard count >= 0.25, count <= 200 else { continue }
            self.init(count: count, unit: unit)
            return
        }
        return nil
    }
}

extension CanopyUnit {
    /// A unit as it is stored: lowercase, one of it.
    static func singular(_ text: String) -> String {
        let words = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.isEmpty ? "" : inflectServingUnitToken(words, quantity: 1)
    }
}

extension CanopyPortion {
    /// Renames the unit. Calories and nutrients stay what they were for the same food.
    mutating func changeUnit(_ change: CanopyUnitChange) {
        guard change.ratio > 0 else { return }
        food.servingAmount = max((food.servingAmount * change.ratio * 1_000_000).rounded() / 1_000_000, 0.000001)
        food.usualAmount *= change.ratio
        food.servingUnit = change.unit
        amount = change.amount
    }
}

/// An amount in one unit, worked out in others.
struct CanopyUnitOptions {
    let amount: Double
    let unit: String
    /// The size of one serving, in `unit`.
    let servingSize: Double
    var count: CanopyServingCount?
    /// Exact for this food, so nothing has to be guessed.
    var known: FoodUnits?

    /// The first guess at the same amount in another unit.
    func amount(in other: String) -> Double {
        let raw: Double
        if let converted = converted(to: other) {
            raw = converted
        } else if let count, count.unit == other {
            raw = amount / servingSize * count.count
        } else if other == "serving" || Self.measure(unit) != nil {
            raw = amount / servingSize
        } else {
            // One kind of counted thing for another.
            raw = amount
        }
        return max((raw * 100).rounded() / 100, 0.01)
    }

    /// Between two weights, or two volumes, or whatever the food list knows.
    func converted(to other: String) -> Double? {
        if let known, let old = known.size(of: unit), let new = known.size(of: other) { return amount * old / new }
        guard let old = Self.measure(unit), let new = Self.measure(other), old.isWeight == new.isWeight else { return nil }
        return amount * old.value / new.value
    }

    /// Units worth offering, the package's own word first.
    var choices: [String] {
        if let known, known.size(of: unit) != nil { return known.choices.filter { $0 != FoodUnits.plain(unit) } }
        let common: [String] = switch Self.measure(unit)?.isWeight {
        case true: ["piece", "serving", "g", "oz"]
        case false: ["serving", "cup", "fl oz", "ml"]
        case nil: ["slice", "piece", "serving"]
        }
        return ([count?.unit].compactMap(\.self) + common).reduce(into: []) { found, other in
            if other != CanopyUnit.singular(unit), !found.contains(other) { found.append(other) }
        }
    }

    private static func measure(_ unit: String) -> (value: Double, isWeight: Bool)? {
        normalizedRecipeMeasurement(amount: 1, unit: unit)
    }
}

/// Retypes an amount and its unit, inside the serving sheet.
struct CanopyUnitControl: View {
    let name: String
    let calories: Int
    let options: CanopyUnitOptions
    /// The unit the sheet opened with, to go back to.
    var original: (unit: String, amount: Double)?
    let onBack: () -> Void
    let onUse: (Double, String) -> Void

    private enum Field { case amount, unit }

    @State private var amountText = ""
    @State private var unitText = ""
    @FocusState private var focus: Field?

    private var typed: (amount: Double, unit: String)? {
        let unit = CanopyUnit.singular(unitText)
        guard let amount = Double(amountText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
              amount >= 0.01, amount <= 100_000, unit.contains(where: \.isLetter), unit != CanopyUnit.singular(options.unit)
        else { return nil }
        return (amount, unit)
    }

    private var choices: [(unit: String, amount: Double)] {
        let others = options.choices.filter { $0 != original?.unit }.map { (unit: $0, amount: options.amount(in: $0)) }
        return Array(((original.map { [$0] } ?? []) + others).prefix(4))
    }

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 2) {
                Text("\(name), \(calories.formatted()) cal")
                    .font(.subheadline)
                    .foregroundStyle(Canopy.secondary)
                    .canopyLineLimit(1)
                Text("\(CanopyUnit(options.unit).text(options.amount)) is the same as")
                    .font(.headline)
                    .foregroundStyle(Canopy.ink)
            }
            .canopyCentered()
            HStack(spacing: 10) {
                field("1", text: $amountText, is: .amount)
                    .keyboardType(.decimalPad)
                    .monospacedDigit()
                    .frame(width: 100)
                    .accessibilityLabel("New amount")
                field("Unit", text: $unitText, is: .unit)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(use)
                    .accessibilityLabel("New unit")
            }
            CanopyStackingRow(spacing: 8, stackedAlignment: .center, stackedSpacing: 10) {
                ForEach(choices, id: \.unit) { choice in
                    Button(CanopyUnit(choice.unit).text(choice.amount)) {
                        Haptics.selection()
                        onUse(choice.amount, choice.unit)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
            }
            .canopyTap(.bordered)
            .buttonBorderShape(.capsule)
            .tint(Canopy.accent)
            HStack(spacing: 10) {
                Button("Back", action: onBack).canopyTap(.glass)
                Button(action: use) {
                    Text(typed.map { "Use \(CanopyUnit($0.unit).text($0.amount))" } ?? "Use")
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                }
                .canopyTap(.glassProminent)
                .tint(Canopy.button)
                .disabled(typed == nil)
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 20)
        .onAppear {
            // A word of one's own starts from the number of servings.
            amountText = Self.plain(options.amount(in: ""))
            focus = .unit
        }
        .onChange(of: unitText) { _, new in
            if let converted = options.converted(to: CanopyUnit.singular(new)) { amountText = Self.plain(max(converted, 0.01)) }
        }
    }

    private func field(_ title: String, text: Binding<String>, is field: Field) -> some View {
        TextField(title, text: text)
            .font(.title2.weight(.semibold))
            .foregroundStyle(Canopy.ink)
            .multilineTextAlignment(.center)
            .focused($focus, equals: field)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Canopy.fill, in: .rect(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Canopy.accent, lineWidth: 2)
                    .opacity(focus == field ? 1 : 0)
            }
            .contentShape(.rect)
            .onTapGesture { focus = field }
    }

    private func use() {
        guard let typed else { return }
        Haptics.selection()
        onUse(typed.amount, typed.unit)
    }

    private static func plain(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
    }
}
