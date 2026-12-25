import Foundation

/// Everything logged as a table for Numbers or Excel, with one row for each food.
enum FoodSpreadsheet {
    /// - Parameter tracked: The nutrients to put first. Any others that foods have come after.
    static func csv(_ log: [String: [MealEntry]], tracked: [String]) -> String {
        var used = Set(log.values.joined().flatMap(\.nutrientValues.keys)).subtracting([NetCarbs.fiberOutsideCarbs])
        // Worked out from carbs, never saved with a food.
        if tracked.contains(NetCarbs.key), used.contains(NetCarbs.carbs) { used.insert(NetCarbs.key) }
        let others = used.subtracting(tracked).map { NutrientCatalog.definition(for: $0) }.sorted { $0.name < $1.name }
        var seen = Set<String>()
        let nutrients = tracked.filter { used.contains($0) && seen.insert($0).inserted }.map { NutrientCatalog.definition(for: $0) } + others

        var rows = [["Date", "Time", "Meal", "Food", "Amount", "Unit", "Calories"] + nutrients.map { "\($0.name) (\($0.unit))" }]
        for day in log.keys.sorted() {
            for entry in (log[day] ?? []).sorted(by: { $0.createdAt < $1.createdAt }) {
                let amount = entry.loggedRecipe?.servingAmount ?? entry.servingAmount
                rows.append([
                    day, time(of: entry), entry.mealGroup.title, entry.name, amount.map(number) ?? "",
                    amount == nil ? "" : entry.loggedRecipe?.servingUnit ?? entry.servingUnit ?? "", String(entry.calories),
                ] + nutrients.map { nutrient in entry.nutrientValues.nutrient(nutrient.key).map { String($0) } ?? "" })
            }
        }
        return rows.map { $0.map(field).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    /// Excel only reads accents correctly when the file starts with this mark.
    static func data(_ log: [String: [MealEntry]], tracked: [String]) -> Data {
        Data([0xEF, 0xBB, 0xBF]) + Data(csv(log, tracked: tracked).utf8)
    }

    /// The time on the clock where it was logged.
    private static func time(of entry: MealEntry) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = entry.timeZoneOffset.flatMap { TimeZone(secondsFromGMT: $0) } ?? .autoupdatingCurrent
        let parts = calendar.dateComponents([.hour, .minute], from: entry.createdAt)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    private static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }

    private static func field(_ text: String) -> String {
        var text = text
        // A name starting like this would be run as a formula.
        if let first = text.first, "=+-@\t\r".contains(first) { text = "'" + text }
        guard text.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
