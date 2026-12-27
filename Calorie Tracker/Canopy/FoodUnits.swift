import Foundation

/// What each way of measuring a food comes to, so a banana can be counted or weighed.
nonisolated struct FoodUnits: Equatable, Sendable {
    /// "g", or "ml" for drinks. Every size is in it.
    let base: String
    /// What a plain number counts: "banana" for "2 bananas".
    let count: String?
    private let names: [String]
    private let sizes: [String: Double]

    /// `text` is "banana=118|cup=150", from the food list.
    init?(base: String, count: Substring, text: Substring) {
        var names: [String] = [], sizes: [String: Double] = [:]
        for part in text.split(separator: "|") {
            guard let equals = part.lastIndex(of: "="), let size = Double(part[part.index(after: equals)...]), size > 0 else { continue }
            let name = String(part[..<equals])
            if sizes.updateValue(size, forKey: name) == nil { names.append(name) }
        }
        guard base == "g" || base == "ml" else { return nil }
        self.base = base
        self.count = count.isEmpty || sizes[String(count)] == nil ? nil : String(count)
        self.names = names
        self.sizes = sizes
    }

    private static let weights = ["g": 1, "kg": 1000, "oz": 28.3495, "lb": 453.59237]
    private static let volumes = ["ml": 1, "l": 1000, "fl oz": 29.5735, "cup": 236.588, "tbsp": 14.787, "tsp": 4.929]

    /// How much one of the unit is, in `base`. Nil when it isn't known for this food.
    func size(of unit: String) -> Double? {
        let unit = Self.plain(unit)
        if unit == base { return 1 }
        if let size = sizes[unit] { return size }
        let isWeighed = base == "g"
        if let size = (isWeighed ? Self.weights : Self.volumes)[unit] { return size }
        if let volume = Self.volumes[unit], isWeighed {
            // A tablespoon is a sixteenth of the cup that was weighed.
            guard let known = ["cup", "tbsp", "tsp"].first(where: { sizes[$0] != nil }) else { return nil }
            return sizes[known]! / Self.volumes[known]! * volume
        }
        if let weight = Self.weights[unit], let gram = sizes["g"] { return gram * weight }
        return nil
    }

    /// The units to offer, likeliest first.
    var choices: [String] {
        let measures = base == "g" ? ["g", "oz", "cup"] : ["fl oz", "cup", "ml", "g"]
        return ([count].compactMap(\.self) + measures.filter { size(of: $0) != nil } + names).reduce(into: []) { found, unit in
            if !found.contains(unit) { found.append(unit) }
        }
    }

    /// Lowercase, one of it, and the short name of a measure.
    static func plain(_ unit: String) -> String {
        let words = unit.lowercased().replacingOccurrences(of: ".", with: "").split(whereSeparator: \.isWhitespace).map(String.init)
        guard let last = words.last else { return "" }
        let name = (words.dropLast() + [CanopyTypedAmount.singular(last)]).joined(separator: " ")
        return spelledOut[name] ?? name
    }

    private static let spelledOut = [
        "gram": "g", "ounce": "oz", "pound": "lb", "lbs": "lb", "kilogram": "kg", "milliliter": "ml", "liter": "l", "fluid ounce": "fl oz", "floz": "fl oz",
        "tablespoon": "tbsp", "teaspoon": "tsp",
    ]
}

extension CanopyFood {
    /// The same food with its serving said in another unit. Nil when that unit isn't known for it.
    func measured(in unit: String) -> CanopyFood? {
        guard let units, let metric = metricServing, metric.unit == units.base, metric.amount > 0, let size = units.size(of: unit) else { return nil }
        var food = self
        food.servingAmount = metric.amount / size
        food.servingUnit = FoodUnits.plain(unit)
        food.usualAmount = food.servingAmount
        return food
    }

    /// In pieces or cups rather than grams, for people who chose that in Settings.
    func inPiecesOrCups() -> CanopyFood {
        guard menuName == nil, servingUnit == "g", let units,
              let unit = units.count ?? ["cup", "tbsp", "tsp"].first(where: { units.choices.contains($0) }),
              var food = measured(in: unit) else { return self }
        // 1 cup rather than 0.93.
        let amount = max((food.servingAmount * 4).rounded() / 4, 0.25)
        let ratio = amount / food.servingAmount
        food.calories *= ratio
        food.nutrients = food.nutrients.mapValues { $0 * ratio }
        food.metricServing?.amount *= ratio
        food.servingAmount = amount
        food.usualAmount = amount
        return food
    }
}
