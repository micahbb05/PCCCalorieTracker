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

struct LoggedFoodIntentResult: Equatable {
    let entry: MealEntry
    let matchedFoodName: String
    let confidence: FoodResolutionResult.Confidence
    let source: FoodResolutionCandidate.Source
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

struct FoodLoggingService {
    private let defaults: UserDefaults
    private let calendar: Calendar

    init(defaults: UserDefaults = .standard, calendar: Calendar = Calendar(identifier: .gregorian)) {
        self.defaults = defaults
        var centralCalendar = calendar
        centralCalendar.timeZone = TimeZone(identifier: "America/Chicago") ?? .current
        self.calendar = centralCalendar
    }

    func logResolvedFood(_ resolved: FoodResolutionResult, at date: Date = Date()) throws -> LoggedFoodIntentResult {
        var archive = loadDailyEntryArchive()
        var quickAdds = loadQuickAddFoods()
        let food = resolved.candidate.food
        let multiplier = max(resolved.multiplier, 0.01)
        let entry = MealEntry(
            id: UUID(),
            name: food.name,
            calories: Int((Double(food.calories) * multiplier).rounded()),
            nutrientValues: food.nutrientValues.mapValues { Int((Double($0) * multiplier).rounded()) },
            loggedCount: nil,
            servingAmount: resolved.requestedAmount ?? food.servingAmount,
            servingUnit: resolved.requestedUnit ?? food.servingUnit,
            createdAt: date,
            mealGroup: resolved.mealGroup(at: date)
        )

        let day = dayIdentifier(for: date)
        archive[day, default: []].append(entry)
        saveDailyEntryArchive(archive)

        if resolved.candidate.source == .quickAdd,
           let index = quickAdds.firstIndex(where: { $0.id == food.id }) {
            quickAdds[index] = quickAdds[index].withLastUsedAt(date)
            saveQuickAddFoods(quickAdds)
        }

        return LoggedFoodIntentResult(
            entry: entry,
            matchedFoodName: food.name,
            confidence: resolved.confidence,
            source: resolved.candidate.source
        )
    }

    func loadQuickAddFoods() -> [QuickAddFood] {
        guard let json = defaults.string(forKey: "quickAddFoodsData"),
              let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([QuickAddFood].self, from: data)
        else { return [] }
        return decoded
    }

    func loadDailyEntryArchive() -> [String: [MealEntry]] {
        guard let json = defaults.string(forKey: "dailyEntryArchiveData"),
              let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String: [MealEntry]].self, from: data)
        else { return [:] }
        return decoded
    }

    func saveDailyEntryArchive(_ archive: [String: [MealEntry]]) {
        guard let data = try? JSONEncoder().encode(archive) else { return }
        defaults.set(String(decoding: data, as: UTF8.self), forKey: "dailyEntryArchiveData")
    }

    func saveQuickAddFoods(_ foods: [QuickAddFood]) {
        guard let data = try? JSONEncoder().encode(foods) else { return }
        defaults.set(String(decoding: data, as: UTF8.self), forKey: "quickAddFoodsData")
        CalorieTrackerShortcuts.updateAppShortcutParameters()
    }

    func todayEntries(at date: Date = Date()) -> [MealEntry] {
        loadDailyEntryArchive()[dayIdentifier(for: date)] ?? []
    }

    private func dayIdentifier(for date: Date) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }
}

private extension FoodResolutionResult {
    func mealGroup(at date: Date) -> MealGroup {
        requestedMealGroup ?? MealGroup.defaultForCurrentTime(date)
    }
}

extension MealGroup {
    static func defaultForCurrentTime(_ date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> MealGroup {
        var centralCalendar = calendar
        centralCalendar.timeZone = TimeZone(identifier: "America/Chicago") ?? .current
        let components = centralCalendar.dateComponents([.hour, .minute], from: date)
        let hour = components.hour ?? 0
        let minute = components.minute ?? 0
        let totalMinutes = hour * 60 + minute

        if totalMinutes >= 240 && totalMinutes < 645 { return .breakfast }
        if totalMinutes >= 645 && totalMinutes < 840 { return .lunch }
        if totalMinutes >= 840 && totalMinutes < 1005 { return .snack }
        if totalMinutes >= 1005 && totalMinutes < 1200 { return .dinner }
        return .snack
    }
}
