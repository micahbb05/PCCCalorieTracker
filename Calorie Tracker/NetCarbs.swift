import Foundation

/// Carbs minus fiber. Always worked out from those two, never typed or saved with a food.
enum NetCarbs {
    static let key = "g_net_carbs"
    static let carbs = "g_carbs"
    static let fiber = "g_fiber"
    /// Fiber that a food's carbs don't include, as on European labels, so it isn't taken off twice.
    /// Kept beside the other nutrients so that it scales and adds up with them. Never shown.
    static let fiberOutsideCarbs = "g_fiber_outside_carbs"

    /// The nutrients whose amounts a food has to list to know this one.
    static func parts(of nutrient: String) -> [String] { nutrient == key ? [carbs, fiber] : [nutrient] }

    /// The nutrients to ask for when these are tracked.
    static func typedKeys(for tracked: [String]) -> [String] {
        var seen: Set<String> = []
        let typed = tracked.filter { $0 != key }
        return (typed + (tracked.contains(key) ? [carbs, fiber] : [])).filter { seen.insert($0).inserted }
    }

    static func typed(for tracked: [NutrientDefinition]) -> [NutrientDefinition] {
        typedKeys(for: tracked.map(\.key)).map { NutrientCatalog.definition(for: $0) }
    }

    /// The nutrients of several foods together. Net carbs is added up food by food, so it matches the foods' own numbers.
    static func totals(_ foods: some Sequence<[String: Int]>) -> [String: Int] {
        foods.reduce(into: [:]) { totals, food in
            for (key, value) in food where key != NetCarbs.key { totals[key, default: 0] += value }
            if let net = food.nutrient(NetCarbs.key) { totals[NetCarbs.key, default: 0] += net }
        }
    }

    /// GS1 prefixes of places whose labels list carbs without the fiber: Europe, Australia and New Zealand.
    private static let labelsWithoutFiber = [300...440, 500...509, 520...521, 529...531, 535...535, 539...549, 560...560, 569...579,
                                             590...590, 594...594, 599...599, 640...649, 700...709, 730...739, 760...769, 800...849,
                                             858...859, 870...879, 900...919, 930...949]

    static func leavesFiberOut(barcode: String) -> Bool {
        guard barcode.count == 13, barcode.allSatisfy(\.isNumber), let prefix = Int(barcode.prefix(3)) else { return false }
        return labelsWithoutFiber.contains { $0.contains(prefix) }
    }
}

extension [String: Int] {
    /// How much of a nutrient there is, working out net carbs. Nil when it isn't listed.
    func nutrient(_ key: String) -> Int? {
        if let listed = self[key] { return listed }
        guard key == NetCarbs.key, let carbs = self[NetCarbs.carbs] else { return nil }
        return Swift.max(0, carbs - (self[NetCarbs.fiber] ?? 0) + (self[NetCarbs.fiberOutsideCarbs] ?? 0))
    }

    /// Marks that the carbs don't include the fiber. Stays when no fiber is listed, for when it is filled in.
    func withFiberOutsideCarbs(_ isOutside: Bool) -> [String: Int] {
        guard isOutside, self[NetCarbs.carbs] != nil else { return self }
        return merging([NetCarbs.fiberOutsideCarbs: self[NetCarbs.fiber] ?? 0]) { $1 }
    }
}

extension Dictionary where Key == String, Value: Numeric {
    /// Sets a nutrient. Fiber outside the carbs follows the fiber.
    mutating func setNutrient(_ key: String, to value: Value) {
        self[key] = value
        if key == NetCarbs.fiber, self[NetCarbs.fiberOutsideCarbs] != nil { self[NetCarbs.fiberOutsideCarbs] = value }
    }
}
