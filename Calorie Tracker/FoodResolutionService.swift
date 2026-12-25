import AppIntents
import Foundation

struct FoodResolutionRequest: Equatable {
    var query: String
    var amount: Double?
    var unit: String?
    var mealGroup: MealGroup?

    init(query: String, amount: Double? = nil, unit: String? = nil, mealGroup: MealGroup? = nil) {
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.amount = amount
        self.unit = unit?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.mealGroup = mealGroup
    }
}

struct FoodResolutionCandidate: Identifiable, Equatable {
    enum Source: String, Codable {
        case quickAdd
        case recentLog
        case recipe
        case database
        case estimated
    }

    let id: UUID
    let source: Source
    let food: QuickAddFood
    let score: Double
    let reason: String
}

struct FoodResolutionResult: Equatable {
    enum Confidence: String {
        case high
        case medium
        case low
    }

    let candidate: FoodResolutionCandidate
    let confidence: Confidence
    let requestedAmount: Double?
    let requestedUnit: String?
    let requestedMealGroup: MealGroup?
    let multiplier: Double

    var shouldAutoLog: Bool {
        confidence == .high && candidate.source == .quickAdd
    }
}

struct FoodResolutionService {
    private let foundationMatcher = FoundationFoodMatcher()

    func resolve(
        request: FoodResolutionRequest,
        quickAddFoods: [QuickAddFood],
        recentEntries: [MealEntry] = []
    ) async -> FoodResolutionResult? {
        let parsed = Self.parsedRequest(from: request)
        let quickAddCandidates = quickAddFoods.map { item in
            candidate(for: item, source: .quickAdd, query: parsed.query, recency: item.lastUsedAt)
        }

        let recentCandidates = recentEntries.map { entry in
            candidate(
                for: QuickAddFood(
                    id: entry.id,
                    name: entry.name,
                    calories: entry.calories,
                    nutrientValues: entry.nutrientValues,
                    servingAmount: entry.servingAmount ?? 1,
                    servingUnit: entry.servingUnit ?? "serving",
                    createdAt: entry.createdAt,
                    lastUsedAt: entry.createdAt
                ),
                source: .recentLog,
                query: parsed.query,
                recency: entry.createdAt
            )
        }

        let ranked = (quickAddCandidates + recentCandidates)
            .filter { $0.score > 0.18 }
            .sorted {
                if abs($0.score - $1.score) > 0.001 { return $0.score > $1.score }
                return $0.food.lastUsedAt > $1.food.lastUsedAt
            }

        guard let best = ranked.first else { return nil }
        let bestCandidate = await foundationAdjustedBestCandidate(
            query: parsed.query,
            ranked: Array(ranked.prefix(8))
        ) ?? best

        let confidence = confidence(for: bestCandidate.score)
        return FoodResolutionResult(
            candidate: bestCandidate,
            confidence: confidence,
            requestedAmount: parsed.amount,
            requestedUnit: parsed.unit,
            requestedMealGroup: parsed.mealGroup,
            multiplier: multiplier(for: bestCandidate.food, amount: parsed.amount, unit: parsed.unit)
        )
    }

    private func foundationAdjustedBestCandidate(
        query: String,
        ranked: [FoodResolutionCandidate]
    ) async -> FoodResolutionCandidate? {
        guard let decision = await foundationMatcher.rerank(query: query, candidates: ranked),
              decision.confidence != .low,
              let id = decision.selectedID
        else {
            return nil
        }
        return ranked.first { $0.id == id }
    }

    private func candidate(
        for item: QuickAddFood,
        source: FoodResolutionCandidate.Source,
        query: String,
        recency: Date
    ) -> FoodResolutionCandidate {
        let queryTokens = Self.tokens(in: query)
        let nameTokens = Self.tokens(in: item.name)
        let overlap = Double(queryTokens.intersection(nameTokens).count) / Double(max(queryTokens.count, 1))
        let nameContainment = Self.normalized(item.name).contains(Self.normalized(query)) ? 0.30 : 0
        let edit = Self.similarity(Self.normalized(query), Self.normalized(item.name))
        let recencyBoost = min(max(Date().timeIntervalSince(recency), 0), 60 * 60 * 24 * 45)
        let recencyScore = 0.10 * (1 - recencyBoost / (60 * 60 * 24 * 45))
        let sourceBoost = source == .quickAdd ? 0.10 : 0.02
        let score = min(1.0, overlap * 0.48 + edit * 0.30 + nameContainment + recencyScore + sourceBoost)

        return FoodResolutionCandidate(
            id: item.id,
            source: source,
            food: item,
            score: score,
            reason: "name \(Int(edit * 100))%, tokens \(Int(overlap * 100))%"
        )
    }

    private func confidence(for score: Double) -> FoodResolutionResult.Confidence {
        if score >= 0.74 { return .high }
        if score >= 0.48 { return .medium }
        return .low
    }

    private func multiplier(for item: QuickAddFood, amount: Double?, unit: String?) -> Double {
        guard let amount, amount > 0 else { return 1 }
        let requestedUnit = Self.normalizedUnit(unit)
        let savedUnit = Self.normalizedUnit(item.servingUnit)
        guard requestedUnit == savedUnit else {
            if requestedUnit == "g", savedUnit == "oz" {
                return amount / max(item.servingAmount * 28.3495, 0.01)
            }
            if requestedUnit == "oz", savedUnit == "g" {
                return (amount * 28.3495) / max(item.servingAmount, 0.01)
            }
            return 1
        }
        return amount / max(item.servingAmount, 0.01)
    }

    static func parsedRequest(from request: FoodResolutionRequest) -> FoodResolutionRequest {
        guard request.amount == nil || request.unit == nil else { return request }
        let raw = cleanedQuery(request.query)
        let pattern = #"(?i)\b(\d+(?:\.\d+)?)\s*(g|gram|grams|oz|ounce|ounces|serving|servings|cup|cups|tbsp|tablespoon|tablespoons|tsp|teaspoon|teaspoons)\s+(?:of\s+)?(.+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
              match.numberOfRanges >= 4,
              let amountRange = Range(match.range(at: 1), in: raw),
              let unitRange = Range(match.range(at: 2), in: raw),
              let queryRange = Range(match.range(at: 3), in: raw),
              let amount = Double(raw[amountRange])
        else {
            return request
        }
        return FoodResolutionRequest(
            query: String(raw[queryRange]),
            amount: request.amount ?? amount,
            unit: request.unit ?? String(raw[unitRange]),
            mealGroup: request.mealGroup
        )
    }

    static func cleanedQuery(_ value: String) -> String {
        value
            .replacingOccurrences(
                of: #"(?i)^\s*(?:please\s+)?(?:i\s+just\s+ate|i\s+ate|i\s+had|just\s+ate|ate|had|log|add|track)\s+"#,
                with: "",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: #"(?i)\s+(?:in|with)\s+calorie\s+tracker\s*$"#,
                with: "",
                options: .regularExpression
            )
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func normalized(_ value: String) -> String {
        cleanedQuery(value)
            .lowercased()
            .replacingOccurrences(of: "per cent", with: " percent ")
            .replacingOccurrences(of: "percent", with: " percent ")
            .replacingOccurrences(of: "%", with: " percent ")
            .replacingOccurrences(of: #"[^a-z0-9%]+"#, with: " ", options: .regularExpression)
            .split(separator: " ")
            .joined(separator: " ")
    }

    static func normalizedUnit(_ value: String?) -> String {
        switch normalized(value ?? "") {
        case "gram", "grams": return "g"
        case "ounce", "ounces": return "oz"
        case "servings": return "serving"
        case "cups": return "cup"
        case "tablespoon", "tablespoons": return "tbsp"
        case "teaspoon", "teaspoons": return "tsp"
        default: return normalized(value ?? "")
        }
    }

    static func tokens(in value: String) -> Set<String> {
        Set(normalized(value).split(separator: " ").map(String.init))
    }

    static func similarity(_ lhs: String, _ rhs: String) -> Double {
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        if lhs == rhs { return 1 }
        let distance = levenshtein(lhs, rhs)
        return 1 - Double(distance) / Double(max(lhs.count, rhs.count))
    }

    static func levenshtein(_ lhs: String, _ rhs: String) -> Int {
        let a = Array(lhs)
        let b = Array(rhs)
        var previous = Array(0...b.count)
        var current = Array(repeating: 0, count: b.count + 1)

        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}

/// Tells the app that Siri or Shortcuts saved something, whether it's open now or opens later.
enum ShortcutLogSignal {
    static let notification = Notification.Name("CalorieTrackerShortcutLogged")
    private static let key = "hasUnseenShortcutLog"

    static func send(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: key)
        NotificationCenter.default.post(name: notification, object: nil)
    }

    static func consume(defaults: UserDefaults = .standard) -> Bool {
        guard defaults.bool(forKey: key) else { return false }
        defaults.removeObject(forKey: key)
        return true
    }
}

enum ShortcutLogError: Error, CustomLocalizedStringResourceConvertible {
    case unreadableHistory

    var localizedStringResource: LocalizedStringResource {
        "That wasn't logged, because part of your history couldn't be read. Open Calorie Tracker, then try again."
    }
}

struct FoodLoggingService {
    private let defaults: UserDefaults
    private let calendar: Calendar

    init(defaults: UserDefaults = .standard, calendar: Calendar = Calendar(identifier: .gregorian)) {
        self.defaults = defaults
        self.calendar = calendar
    }

    /// The food log, or an error when saving over it would lose something. Opening the app repairs it.
    private func readableArchive() throws -> [String: [MealEntry]] {
        // Before the first unlock after a restart, everything reads as empty.
        guard defaults.bool(forKey: "hasCompletedOnboarding") else { throw ShortcutLogError.unreadableHistory }
        let raw = defaults.string(forKey: DayArchive.foodKey) ?? ""
        let reading = DayArchive.read(raw, as: MealEntry.self)
        guard raw.isEmpty || reading?.isDamaged == false else { throw ShortcutLogError.unreadableHistory }
        return reading?.days ?? [:]
    }

    /// The same foods and usual amounts the plus tab has.
    func foods() throws -> [CanopyFood] {
        let history = try readableArchive().values.flatMap { $0 }.sorted { $0.createdAt > $1.createdAt }
        return CanopyFoodLibrary.gather(recipes: loadRecipes(), saved: loadQuickAddFoods(), history: history).foods
    }

    @discardableResult
    func log(_ portion: CanopyPortion, to meal: MealGroup?, at date: Date = Date()) throws -> MealEntry {
        var archive = try readableArchive()
        let entry = portion.entry(
            meal: meal ?? MealGroup.suggested(for: date, archive: archive, calendar: calendar),
            date: date,
            timeZoneOffset: TimeZone.autoupdatingCurrent.secondsFromGMT(for: date)
        )
        archive[dayIdentifier(for: date), default: []].append(entry)
        saveDailyEntryArchive(archive)
        SmartMealReminderService.shared.mealWasLogged(entry.mealGroup, on: dayIdentifier(for: date))

        if case let .saved(id) = portion.food.origin {
            var quickAdds = loadQuickAddFoods()
            if let index = quickAdds.firstIndex(where: { $0.id == id }) {
                quickAdds[index] = quickAdds[index].withLastUsedAt(date)
                saveQuickAddFoods(quickAdds)
            }
        }
        ShortcutLogSignal.send(defaults: defaults)
        return entry
    }

    func loadRecipes() -> [Recipe] {
        guard let json = defaults.string(forKey: "recipesData") else { return [] }
        return (try? JSONDecoder().decode([Recipe].self, from: Data(json.utf8))) ?? []
    }

    func loadQuickAddFoods() -> [QuickAddFood] {
        guard let json = defaults.string(forKey: "quickAddFoodsData"),
              let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([QuickAddFood].self, from: data)
        else { return [] }
        return decoded
    }

    func loadDailyEntryArchive() -> [String: [MealEntry]] {
        DayArchive.read(defaults.string(forKey: DayArchive.foodKey) ?? "")?.days ?? [:]
    }

    func saveDailyEntryArchive(_ archive: [String: [MealEntry]]) {
        guard let json = StableJSON.string(archive) else { return }
        defaults.set(json, forKey: "dailyEntryArchiveData")
    }

    func saveQuickAddFoods(_ foods: [QuickAddFood]) {
        guard let json = StableJSON.string(foods) else { return }
        defaults.set(json, forKey: "quickAddFoodsData")
        CalorieTrackerShortcuts.updateAppShortcutParameters()
    }

    func todayEntries(at date: Date = Date()) -> [MealEntry] {
        let day = dayIdentifier(for: date)
        // With food logged on the Watch that isn't in the log yet.
        return WatchFoodStore(defaults: defaults).withWaiting(loadDailyEntryArchive()[day] ?? [], on: day)
    }

    private func dayIdentifier(for date: Date) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }
}
