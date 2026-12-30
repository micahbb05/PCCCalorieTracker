import Foundation

enum MealGroup: String, Codable, CaseIterable, Identifiable {
    case breakfast
    case lunch
    case dinner
    case snack

    var id: String { rawValue }

    var title: String {
        switch self {
        case .breakfast:
            return "Breakfast"
        case .lunch:
            return "Lunch"
        case .dinner:
            return "Dinner"
        case .snack:
            return "Snack"
        }
    }

    /// "dinners", for more than one.
    var pluralTitle: String { self == .lunch ? "lunches" : title.lowercased() + "s" }

    var logSortRank: Int {
        switch self {
        case .breakfast:
            return 0
        case .lunch:
            return 1
        case .dinner:
            return 2
        case .snack:
            return 3
        }
    }

    static var logDisplayOrder: [MealGroup] {
        [breakfast, lunch, dinner, snack]
    }
}

enum BMRSex: String, Codable, CaseIterable, Identifiable {
    case male
    case female

    var id: String { rawValue }

    var title: String {
        switch self {
        case .male: return "Male"
        case .female: return "Female"
        }
    }
}

enum AIPortionMeasurementPreference: String, Codable, CaseIterable, Identifiable {
    case preferWeight
    case preferHousehold

    var id: String { rawValue }

    var title: String {
        switch self {
        case .preferWeight:
            return "Weight"
        case .preferHousehold:
            return "Cups & pieces"
        }
    }

    var promptInstruction: String {
        switch self {
        case .preferWeight:
            return "Prefer weight-based measurements like grams or ounces when a reliable weight is available. Keep edible count units for truly count-based foods."
        case .preferHousehold:
            return "Prefer household or edible-count measurements like cups, tbsp, pieces, slices, sandwiches, or servings when they are available and natural. Use weight only when it is the only reliable measurement."
        }
    }
}

struct BMRProfile: Codable, Equatable {
    var age: Int
    var sex: BMRSex
    var heightFeet: Int
    var heightInches: Int
    var weightPounds: Int

    static let empty = BMRProfile(age: 0, sex: .male, heightFeet: 0, heightInches: 0, weightPounds: 0)

    var isComplete: Bool {
        age > 0 && heightFeet > 0 && heightInches >= 0 && heightInches < 12 && weightPounds > 0
    }

    /// What to fix in typed details before they are used, so a half-typed or mistaken number never sets a goal.
    var problem: String? {
        if !(13...100).contains(age) { return "Enter an age from 13 to 100." }
        if !(3...8).contains(heightFeet) || !(0...11).contains(heightInches) {
            return "Enter a height from 3 ft to 8 ft 11 in."
        }
        if !(60...700).contains(weightPounds) { return "Enter a weight from 60 to 700 lb." }
        return nil
    }
}

/// A logged food's numbers before they were rounded, so changing its amount again starts from the true values.
struct ExactNutrition: Codable, Equatable {
    let calories: Double
    /// Only the nutrients that aren't whole numbers.
    let nutrients: [String: Double]

    /// Nil when there is nothing the rounded numbers don't already say, or when the two disagree.
    init?(calories: Double, nutrients: [String: Double], roundedCalories: Int, roundedNutrients: [String: Int]) {
        func rounds(_ exact: Double, to whole: Int) -> Bool {
            exact.isFinite && abs(exact) < 1e9 && Int(exact.rounded()) == whole
        }
        guard rounds(calories, to: roundedCalories),
              nutrients.allSatisfy({ key, exact in rounds(exact, to: roundedNutrients[key] ?? 0) }) else { return nil }
        let fractions = nutrients.filter { $0.value != $0.value.rounded() }
        guard !fractions.isEmpty || calories != calories.rounded() else { return nil }
        self.calories = calories
        self.nutrients = fractions
    }
}

struct MealEntry: Identifiable, Codable, Equatable {
    let id: UUID
    let name: String
    let calories: Int
    let protein: Int
    let nutrientValues: [String: Int]
    let loggedCount: Int?
    let servingAmount: Double?
    let servingUnit: String?
    let loggedRecipe: Recipe?
    let createdAt: Date
    let mealGroup: MealGroup
    /// Seconds from GMT where this was logged. Nil for entries logged before this was saved.
    let timeZoneOffset: Int?
    /// Nil when the rounded numbers are exact, and for entries logged before this was saved.
    let exactNutrition: ExactNutrition?
    /// Nutrients AI worked out because the food didn't list them. A recipe keeps its own by ingredient.
    var estimatedNutrients: [String]?

    private enum CodingKeys: String, CodingKey {
        case exactNutrition
        case estimatedNutrients
        case id
        case name
        case calories
        case protein
        case nutrientValues
        case loggedCount
        case servingAmount
        case servingUnit
        case loggedRecipe
        case createdAt
        case mealGroup
        case timeZoneOffset
    }

    init(
        id: UUID,
        name: String,
        calories: Int,
        nutrientValues: [String: Int],
        loggedCount: Int? = nil,
        servingAmount: Double? = nil,
        servingUnit: String? = nil,
        loggedRecipe: Recipe? = nil,
        createdAt: Date,
        mealGroup: MealGroup,
        timeZoneOffset: Int?,
        exactNutrition: ExactNutrition? = nil
    ) {
        self.id = id
        self.name = MealEntry.normalizedName(name)
        self.calories = max(0, calories)
        self.nutrientValues = nutrientValues.mapValues { max(0, $0) }
        self.protein = self.nutrientValues["g_protein"] ?? 0
        self.loggedCount = {
            guard let loggedCount, loggedCount > 1 else { return nil }
            return loggedCount
        }()
        self.servingAmount = {
            guard let servingAmount, servingAmount > 0 else { return nil }
            return servingAmount
        }()
        self.servingUnit = {
            let normalizedUnit = (servingUnit ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            return normalizedUnit.isEmpty ? nil : normalizedUnit
        }()
        self.loggedRecipe = loggedRecipe?.withoutSteps
        self.createdAt = createdAt
        self.mealGroup = mealGroup
        self.timeZoneOffset = timeZoneOffset
        self.exactNutrition = exactNutrition
    }

    /// A new entry, stamped with the phone's time zone. To rebuild an existing entry, pass its own
    /// `timeZoneOffset` instead.
    init(
        id: UUID,
        name: String,
        calories: Int,
        nutrientValues: [String: Int],
        loggedCount: Int? = nil,
        servingAmount: Double? = nil,
        servingUnit: String? = nil,
        loggedRecipe: Recipe? = nil,
        createdAt: Date,
        mealGroup: MealGroup
    ) {
        self.init(
            id: id, name: name, calories: calories, nutrientValues: nutrientValues, loggedCount: loggedCount,
            servingAmount: servingAmount, servingUnit: servingUnit, loggedRecipe: loggedRecipe,
            createdAt: createdAt, mealGroup: mealGroup,
            timeZoneOffset: TimeZone.autoupdatingCurrent.secondsFromGMT(for: createdAt)
        )
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        calories = max(0, try container.decode(Int.self, forKey: .calories))
        createdAt = try container.decode(Date.self, forKey: .createdAt)

        let decodedName = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        name = MealEntry.normalizedName(decodedName)

        var decodedNutrients = try container.decodeIfPresent([String: Int].self, forKey: .nutrientValues) ?? [:]
        let decodedProtein = max(0, try container.decodeIfPresent(Int.self, forKey: .protein) ?? 0)
        if decodedNutrients["g_protein"] == nil && decodedProtein > 0 {
            decodedNutrients["g_protein"] = decodedProtein
        }

        nutrientValues = decodedNutrients.mapValues { max(0, $0) }
        protein = nutrientValues["g_protein"] ?? decodedProtein
        loggedCount = {
            let decodedCount = try? container.decodeIfPresent(Int.self, forKey: .loggedCount)
            guard let decodedCount, decodedCount > 1 else { return nil }
            return decodedCount
        }()
        servingAmount = {
            guard let decodedAmount = try? container.decodeIfPresent(Double.self, forKey: .servingAmount),
                  decodedAmount > 0 else {
                return nil
            }
            return decodedAmount
        }()
        servingUnit = {
            let decodedUnit = ((try? container.decodeIfPresent(String.self, forKey: .servingUnit)) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            return decodedUnit.isEmpty ? nil : decodedUnit
        }()
        loggedRecipe = try container.decodeIfPresent(Recipe.self, forKey: .loggedRecipe)
        mealGroup = try container.decodeIfPresent(MealGroup.self, forKey: .mealGroup)
            ?? MealEntry.inferredMealGroup(for: createdAt)
        timeZoneOffset = try? container.decodeIfPresent(Int.self, forKey: .timeZoneOffset)
        exactNutrition = try? container.decodeIfPresent(ExactNutrition.self, forKey: .exactNutrition)
        estimatedNutrients = try? container.decodeIfPresent([String].self, forKey: .estimatedNutrients)
    }

    /// The time of day where this was logged, in minutes, or nil when its time zone wasn't saved.
    var localMinuteOfDay: Int? {
        guard let timeZoneOffset else { return nil }
        let seconds = Int(createdAt.timeIntervalSince1970.rounded(.down)) + timeZoneOffset
        return ((seconds % 86_400 + 86_400) % 86_400) / 60
    }

    static func normalizedName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Unnamed food" : trimmed
    }

    static func inferredMealGroup(for date: Date) -> MealGroup {
        MealGroup.defaultForCurrentTime(date)
    }
}

struct QuickAddFood: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    let calories: Int
    let nutrientValues: [String: Int]
    let servingAmount: Double
    let servingUnit: String
    let createdAt: Date
    /// Updated whenever this quick add is logged; drives “most recently used” ordering.
    let lastUsedAt: Date
    var describeIDs: [String]?

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case calories
        case nutrientValues
        case servingAmount
        case servingUnit
        case createdAt
        case lastUsedAt, describeIDs
    }

    init(
        id: UUID,
        name: String,
        calories: Int,
        nutrientValues: [String: Int],
        servingAmount: Double,
        servingUnit: String,
        createdAt: Date,
        lastUsedAt: Date? = nil,
        describeIDs: [String]? = nil
    ) {
        self.id = id
        self.name = MealEntry.normalizedName(name)
        self.calories = max(0, calories)
        self.nutrientValues = nutrientValues.mapValues { max(0, $0) }
        self.servingAmount = max(servingAmount, 0.01)
        let normalizedUnit = servingUnit.trimmingCharacters(in: .whitespacesAndNewlines)
        self.servingUnit = normalizedUnit.isEmpty ? "serving" : normalizedUnit.lowercased()
        self.createdAt = createdAt
        self.describeIDs = describeIDs
        self.lastUsedAt = lastUsedAt ?? createdAt
    }

    func withLastUsedAt(_ date: Date) -> QuickAddFood {
        QuickAddFood(
            id: id,
            name: name,
            calories: calories,
            nutrientValues: nutrientValues,
            servingAmount: servingAmount,
            servingUnit: servingUnit,
            createdAt: createdAt,
            lastUsedAt: date
        )
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        let decodedName = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        name = MealEntry.normalizedName(decodedName)
        calories = max(0, try container.decode(Int.self, forKey: .calories))
        nutrientValues = (try container.decodeIfPresent([String: Int].self, forKey: .nutrientValues) ?? [:]).mapValues { max(0, $0) }
        servingAmount = max(0.01, try container.decodeIfPresent(Double.self, forKey: .servingAmount) ?? 1)
        let decodedUnit = (try container.decodeIfPresent(String.self, forKey: .servingUnit) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        servingUnit = decodedUnit.isEmpty ? "serving" : decodedUnit
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        describeIDs = try container.decodeIfPresent([String].self, forKey: .describeIDs)
        lastUsedAt = try container.decodeIfPresent(Date.self, forKey: .lastUsedAt) ?? createdAt
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(calories, forKey: .calories)
        try container.encode(nutrientValues, forKey: .nutrientValues)
        try container.encode(servingAmount, forKey: .servingAmount)
        try container.encode(servingUnit, forKey: .servingUnit)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(describeIDs, forKey: .describeIDs)
        try container.encode(lastUsedAt, forKey: .lastUsedAt)
    }
}

enum ExerciseType: String, Codable, Identifiable {
    case weightLifting
    case running
    case cycling
    case swimming
    case directCalories

    var id: String { rawValue }

    static var allCases: [ExerciseType] {
        [.weightLifting, .running, .cycling, .directCalories]
    }

    var title: String {
        switch self {
        case .weightLifting: return "Weight Lifting"
        case .running: return "Running"
        case .cycling: return "Cycling"
        case .swimming: return "Swimming"
        case .directCalories: return "Custom"
        }
    }

    var iconName: String {
        switch self {
        case .weightLifting: return "dumbbell.fill"
        case .running: return "figure.run"
        case .cycling: return "bicycle"
        case .swimming: return "figure.pool.swim"
        case .directCalories: return "flame.fill"
        }
    }
}

struct ExerciseEntry: Identifiable, Codable, Equatable {
    let id: UUID
    let exerciseType: ExerciseType
    let customName: String?
    let symbolName: String?
    let durationMinutes: Int
    let distanceMiles: Double?
    let calories: Int
    let reclassifiedWalkingCalories: Int
    let createdAt: Date

    private enum CodingKeys: String, CodingKey {
        case id, exerciseType, customName, symbolName, durationMinutes, calories, createdAt
        case distanceMiles
        case reclassifiedWalkingCalories
        case intensity
    }

    init(
        id: UUID,
        exerciseType: ExerciseType,
        customName: String? = nil,
        symbolName: String? = nil,
        durationMinutes: Int,
        distanceMiles: Double? = nil,
        calories: Int,
        reclassifiedWalkingCalories: Int = 0,
        createdAt: Date
    ) {
        self.id = id
        self.exerciseType = exerciseType
        let trimmedName = customName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.customName = (trimmedName?.isEmpty == false) ? trimmedName : nil
        let trimmedSymbolName = symbolName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.symbolName = (trimmedSymbolName?.isEmpty == false) ? trimmedSymbolName : nil
        self.durationMinutes = durationMinutes
        self.distanceMiles = distanceMiles
        self.calories = calories
        self.reclassifiedWalkingCalories = max(reclassifiedWalkingCalories, 0)
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        exerciseType = try c.decode(ExerciseType.self, forKey: .exerciseType)
        let decodedCustomName = try c.decodeIfPresent(String.self, forKey: .customName)
        let trimmedName = decodedCustomName?.trimmingCharacters(in: .whitespacesAndNewlines)
        customName = (trimmedName?.isEmpty == false) ? trimmedName : nil
        let decodedSymbolName = try c.decodeIfPresent(String.self, forKey: .symbolName)
        let trimmedSymbolName = decodedSymbolName?.trimmingCharacters(in: .whitespacesAndNewlines)
        symbolName = (trimmedSymbolName?.isEmpty == false) ? trimmedSymbolName : nil
        durationMinutes = try c.decode(Int.self, forKey: .durationMinutes)
        distanceMiles = try c.decodeIfPresent(Double.self, forKey: .distanceMiles)
        calories = try c.decode(Int.self, forKey: .calories)
        reclassifiedWalkingCalories = try c.decodeIfPresent(Int.self, forKey: .reclassifiedWalkingCalories) ?? 0
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        _ = try c.decodeIfPresent(String.self, forKey: .intensity)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(exerciseType, forKey: .exerciseType)
        try c.encodeIfPresent(customName, forKey: .customName)
        try c.encodeIfPresent(symbolName, forKey: .symbolName)
        try c.encode(durationMinutes, forKey: .durationMinutes)
        try c.encodeIfPresent(distanceMiles, forKey: .distanceMiles)
        try c.encode(calories, forKey: .calories)
        try c.encode(reclassifiedWalkingCalories, forKey: .reclassifiedWalkingCalories)
        try c.encode(createdAt, forKey: .createdAt)
    }

    var displayTitle: String {
        if let customName {
            return customName
        }
        return exerciseType.title
    }

    var displayIconName: String {
        symbolName ?? exerciseType.iconName
    }

    /// For running/cycling with distance; for weight lifting/walking or legacy entries, nil.
    var displayValue: String {
        if exerciseType == .directCalories {
            return "Custom entry"
        }
        if let miles = distanceMiles, miles > 0 {
            return String(format: "%.1f mi", miles)
        }
        return "\(durationMinutes) min"
    }
}

struct NutrientDefinition: Identifiable, Hashable {
    let key: String
    let name: String
    let unit: String
    let defaultGoal: Int
    let minGoal: Int
    let maxGoal: Int
    let step: Int

    var id: String { key }
}

enum CalibrationRunStatus: String, Codable, Equatable {
    case never
    case applied
    case skipped
}

enum CaloriePlanningMode: String, Codable, CaseIterable, Identifiable {
    case calorieBased
    case weightGoal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .calorieBased: return "Calorie Based"
        case .weightGoal: return "Weight Goal"
        }
    }

    var subtitle: String {
        switch self {
        case .calorieBased:
            return "BMR + today's activity, with an optional learned correction"
        case .weightGoal:
            return "A stable calorie target learned from intake and weight trend"
        }
    }
}

enum TDEEActivityLevel: String, Codable, CaseIterable, Identifiable {
    case sedentary
    case lightlyActive
    case moderatelyActive
    case veryActive
    case extremelyActive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sedentary: return "Mostly sedentary"
        case .lightlyActive: return "Lightly active"
        case .moderatelyActive: return "Moderately active"
        case .veryActive: return "Very active"
        case .extremelyActive: return "Extremely active"
        }
    }

    var detail: String {
        switch self {
        case .sedentary: return "Desk-based day with little intentional exercise"
        case .lightlyActive: return "Some walking or exercise 1–3 days per week"
        case .moderatelyActive: return "Exercise 3–5 days per week"
        case .veryActive: return "Hard exercise most days or an active job"
        case .extremelyActive: return "Very hard training plus a highly active job"
        }
    }

    var multiplier: Double {
        switch self {
        case .sedentary: return 1.20
        case .lightlyActive: return 1.375
        case .moderatelyActive: return 1.55
        case .veryActive: return 1.725
        case .extremelyActive: return 1.90
        }
    }
}

enum AdaptiveEstimateConfidence: String, Codable, Equatable {
    case starting = "Starting"
    case low = "Low"
    case medium = "Medium"
    case high = "High"
}

struct WeightGoalState: Codable, Equatable {
    var targetWeightPounds: Double?
    /// Signed fraction of trend body weight per week.
    var weeklyRateFraction: Double
    /// Explicit signed pounds per week. Nil preserves older percentage-based saves.
    var weeklyChangePounds: Double?
    var activityLevel: TDEEActivityLevel
    var estimatedTDEECalories: Double?
    var trendWeightPounds: Double?
    var estimateConfidence: AdaptiveEstimateConfidence
    var lastEvaluationDate: Date?
    var lastAppliedWeekID: String?
    var qualifyingIntakeDays: Int
    var qualifyingWeighIns: Int
    var observationDayCount: Int
    var mostRecentSuggestedCalories: Int?
    /// The last day the learned burn moved. Nil for an estimate from an earlier version of the app.
    var burnMovedOn: String? = nil
    /// True when the activity level was picked, and false when Apple Health filled it in.
    var hasPickedActivity: Bool? = nil
    /// The average burn food and weight show, give or take the margin. Kept while smart adjustment is off.
    var learnedBurnCalories: Int? = nil
    var learnedBurnMargin: Int? = nil

    static let `default` = WeightGoalState(
        targetWeightPounds: nil,
        weeklyRateFraction: 0,
        weeklyChangePounds: 0,
        activityLevel: .moderatelyActive,
        estimatedTDEECalories: nil,
        trendWeightPounds: nil,
        estimateConfidence: .starting,
        lastEvaluationDate: nil,
        lastAppliedWeekID: nil,
        qualifyingIntakeDays: 0,
        qualifyingWeighIns: 0,
        observationDayCount: 0,
        mostRecentSuggestedCalories: nil
    )

    enum CodingKeys: String, CodingKey {
        case targetWeightPounds
        case weeklyRateFraction
        case weeklyChangePounds
        case activityLevel
        case estimatedTDEECalories
        case trendWeightPounds
        case estimateConfidence
        case lastEvaluationDate
        case lastAppliedWeekID
        case qualifyingIntakeDays
        case qualifyingWeighIns
        case observationDayCount
        case mostRecentSuggestedCalories
        case burnMovedOn
        case hasPickedActivity
        case learnedBurnCalories
        case learnedBurnMargin
    }

    init(
        targetWeightPounds: Double?,
        weeklyRateFraction: Double,
        weeklyChangePounds: Double? = nil,
        activityLevel: TDEEActivityLevel,
        estimatedTDEECalories: Double?,
        trendWeightPounds: Double?,
        estimateConfidence: AdaptiveEstimateConfidence,
        lastEvaluationDate: Date?,
        lastAppliedWeekID: String?,
        qualifyingIntakeDays: Int,
        qualifyingWeighIns: Int,
        observationDayCount: Int,
        mostRecentSuggestedCalories: Int?
    ) {
        self.targetWeightPounds = targetWeightPounds
        self.weeklyRateFraction = weeklyRateFraction
        self.weeklyChangePounds = weeklyChangePounds
        self.activityLevel = activityLevel
        self.estimatedTDEECalories = estimatedTDEECalories
        self.trendWeightPounds = trendWeightPounds
        self.estimateConfidence = estimateConfidence
        self.lastEvaluationDate = lastEvaluationDate
        self.lastAppliedWeekID = lastAppliedWeekID
        self.qualifyingIntakeDays = qualifyingIntakeDays
        self.qualifyingWeighIns = qualifyingWeighIns
        self.observationDayCount = observationDayCount
        self.mostRecentSuggestedCalories = mostRecentSuggestedCalories
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        targetWeightPounds = try container.decodeIfPresent(Double.self, forKey: .targetWeightPounds)
        weeklyRateFraction = try container.decodeIfPresent(Double.self, forKey: .weeklyRateFraction) ?? 0
        weeklyChangePounds = try container.decodeIfPresent(Double.self, forKey: .weeklyChangePounds)
        activityLevel = try container.decodeIfPresent(TDEEActivityLevel.self, forKey: .activityLevel) ?? .moderatelyActive
        estimatedTDEECalories = try container.decodeIfPresent(Double.self, forKey: .estimatedTDEECalories)
        trendWeightPounds = try container.decodeIfPresent(Double.self, forKey: .trendWeightPounds)
        estimateConfidence = try container.decodeIfPresent(AdaptiveEstimateConfidence.self, forKey: .estimateConfidence) ?? .starting
        lastEvaluationDate = try container.decodeIfPresent(Date.self, forKey: .lastEvaluationDate)
        lastAppliedWeekID = try container.decodeIfPresent(String.self, forKey: .lastAppliedWeekID)
        qualifyingIntakeDays = try container.decodeIfPresent(Int.self, forKey: .qualifyingIntakeDays) ?? 0
        qualifyingWeighIns = try container.decodeIfPresent(Int.self, forKey: .qualifyingWeighIns) ?? 0
        observationDayCount = try container.decodeIfPresent(Int.self, forKey: .observationDayCount) ?? 0
        mostRecentSuggestedCalories = try container.decodeIfPresent(Int.self, forKey: .mostRecentSuggestedCalories)
        burnMovedOn = try container.decodeIfPresent(String.self, forKey: .burnMovedOn)
        hasPickedActivity = try container.decodeIfPresent(Bool.self, forKey: .hasPickedActivity)
        learnedBurnCalories = try container.decodeIfPresent(Int.self, forKey: .learnedBurnCalories)
        learnedBurnMargin = try container.decodeIfPresent(Int.self, forKey: .learnedBurnMargin)
    }
}

struct CalibrationState: Codable, Equatable {
    var isEnabled: Bool
    var calibrationOffsetCalories: Int
    var recentDailyErrors: [Double]
    var appliedWeekCount: Int
    var lastAppliedWeekID: String?
    var lastRunDate: Date?
    var lastRunStatus: CalibrationRunStatus
    var lastSkipReason: String?
    var dataQualityPasses: Int
    var dataQualityChecks: Int

    static let `default` = CalibrationState(
        isEnabled: true,
        calibrationOffsetCalories: 0,
        recentDailyErrors: [],
        appliedWeekCount: 0,
        lastAppliedWeekID: nil,
        lastRunDate: nil,
        lastRunStatus: .never,
        lastSkipReason: nil,
        dataQualityPasses: 0,
        dataQualityChecks: 0
    )

    enum CodingKeys: String, CodingKey {
        case isEnabled
        case calibrationOffsetCalories
        case recentDailyErrors
        case appliedWeekCount
        case lastAppliedWeekID
        case lastRunDate
        case lastRunStatus
        case lastSkipReason
        case dataQualityPasses
        case dataQualityChecks
    }

    init(
        isEnabled: Bool,
        calibrationOffsetCalories: Int,
        recentDailyErrors: [Double],
        appliedWeekCount: Int,
        lastAppliedWeekID: String?,
        lastRunDate: Date?,
        lastRunStatus: CalibrationRunStatus,
        lastSkipReason: String?,
        dataQualityPasses: Int,
        dataQualityChecks: Int
    ) {
        self.isEnabled = isEnabled
        self.calibrationOffsetCalories = calibrationOffsetCalories
        self.recentDailyErrors = recentDailyErrors
        self.appliedWeekCount = appliedWeekCount
        self.lastAppliedWeekID = lastAppliedWeekID
        self.lastRunDate = lastRunDate
        self.lastRunStatus = lastRunStatus
        self.lastSkipReason = lastSkipReason
        self.dataQualityPasses = dataQualityPasses
        self.dataQualityChecks = dataQualityChecks
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.calibrationOffsetCalories = try container.decode(Int.self, forKey: .calibrationOffsetCalories)
        self.recentDailyErrors = try container.decode([Double].self, forKey: .recentDailyErrors)
        self.appliedWeekCount = try container.decode(Int.self, forKey: .appliedWeekCount)
        self.lastAppliedWeekID = try container.decodeIfPresent(String.self, forKey: .lastAppliedWeekID)
        self.lastRunDate = try container.decodeIfPresent(Date.self, forKey: .lastRunDate)
        self.lastRunStatus = try container.decode(CalibrationRunStatus.self, forKey: .lastRunStatus)
        self.lastSkipReason = try container.decodeIfPresent(String.self, forKey: .lastSkipReason)
        self.dataQualityPasses = try container.decode(Int.self, forKey: .dataQualityPasses)
        self.dataQualityChecks = try container.decode(Int.self, forKey: .dataQualityChecks)
    }
}

struct CalorieBalanceState: Codable, Equatable {
    var isEnabled: Bool
    var remainingBalanceCalories: Int
    var lastAppliedDayIdentifier: String?
    var droppedBalanceCalories: Int
    var lastObservedDayIdentifier: String?
    var lastObservedDifferenceCalories: Int
    /// While losing weight, counts calories over the goal instead of only those over what was burned.
    var countsOverGoal = false
    /// How the last finished day was counted. Fixing that day later keeps to it, so a new choice starts from today.
    var lastObservedCountsOverGoal = false
    /// What the latest finished break added.
    var breakExtra: BreakExtra?

    static let `default` = CalorieBalanceState(
        isEnabled: false,
        remainingBalanceCalories: 0,
        lastAppliedDayIdentifier: nil,
        droppedBalanceCalories: 0,
        lastObservedDayIdentifier: nil,
        lastObservedDifferenceCalories: 0
    )

    enum CodingKeys: String, CodingKey {
        case isEnabled
        case remainingBalanceCalories
        case lastAppliedDayIdentifier
        case droppedBalanceCalories
        case lastObservedDayIdentifier
        case lastObservedDifferenceCalories
        case countsOverGoal
        case lastObservedCountsOverGoal
        case breakExtra
    }

    init(
        isEnabled: Bool,
        remainingBalanceCalories: Int,
        lastAppliedDayIdentifier: String?,
        droppedBalanceCalories: Int,
        lastObservedDayIdentifier: String?,
        lastObservedDifferenceCalories: Int
    ) {
        self.isEnabled = isEnabled
        self.remainingBalanceCalories = remainingBalanceCalories
        self.lastAppliedDayIdentifier = lastAppliedDayIdentifier
        self.droppedBalanceCalories = droppedBalanceCalories
        self.lastObservedDayIdentifier = lastObservedDayIdentifier
        self.lastObservedDifferenceCalories = lastObservedDifferenceCalories
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        remainingBalanceCalories = try container.decodeIfPresent(Int.self, forKey: .remainingBalanceCalories) ?? 0
        lastAppliedDayIdentifier = try container.decodeIfPresent(String.self, forKey: .lastAppliedDayIdentifier)
        droppedBalanceCalories = try container.decodeIfPresent(Int.self, forKey: .droppedBalanceCalories) ?? 0
        lastObservedDayIdentifier = try container.decodeIfPresent(String.self, forKey: .lastObservedDayIdentifier)
        lastObservedDifferenceCalories = try container.decodeIfPresent(Int.self, forKey: .lastObservedDifferenceCalories) ?? 0
        countsOverGoal = try container.decodeIfPresent(Bool.self, forKey: .countsOverGoal) ?? false
        lastObservedCountsOverGoal = try container.decodeIfPresent(Bool.self, forKey: .lastObservedCountsOverGoal) ?? false
        breakExtra = try container.decodeIfPresent(BreakExtra.self, forKey: .breakExtra)
    }

    var dailyAdjustmentCalories: Int {
        Self.dailyAdjustment(for: remainingBalanceCalories)
    }

    var estimatedDaysRemaining: Int {
        Self.estimatedDays(for: remainingBalanceCalories)
    }

    var hasActiveBalance: Bool {
        remainingBalanceCalories != 0
    }

    static let minimumDailyAdjustment = 50
    static let maximumDailyAdjustment = 100
    static let maximumBalance = 2_100

    /// A seventh of the balance, held between the daily minimum and maximum so it gets paid off
    /// instead of shrinking forever. Balances under the minimum are tracked but not acted on.
    static func dailyAdjustment(for balance: Int) -> Int {
        guard abs(balance) >= minimumDailyAdjustment else { return 0 }
        let seventh = Int((Double(abs(balance)) / 7).rounded())
        let amount = seventh.clamped(to: minimumDailyAdjustment...maximumDailyAdjustment)
        return balance > 0 ? amount : -amount
    }

    /// Days of adjustment left if every goal is hit exactly.
    static func estimatedDays(for balance: Int) -> Int {
        plannedAdjustments(for: balance).count
    }

    /// Each day's adjustment, today first, if every goal is hit exactly.
    static func plannedAdjustments(for balance: Int) -> [Int] {
        var remaining = balance
        var adjustments: [Int] = []
        while true {
            let adjustment = dailyAdjustment(for: remaining)
            guard adjustment != 0 else { return adjustments }
            remaining -= adjustment
            adjustments.append(adjustment)
        }
    }

    /// Calories a completed day adds to the balance. On a cut, only calories eaten above burned count,
    /// or above the goal if that was chosen. Eating less is never balanced. A day saved up
    /// for can have a goal above burned, and eating up to that was already paid for.
    static func completedDayContribution(
        consumed: Int, goal: Int, burned: Int, isCutting: Bool, countsOverGoal: Bool = false
    ) -> Int {
        guard isCutting else { return consumed - goal }
        return max(consumed - (countsOverGoal ? goal : max(burned, goal)), 0)
    }

    /// Balance after a completed day, before capping. A cut never carries a
    /// credit, since undereating isn't balanced.
    static func proposedBalance(remaining: Int, appliedAdjustment: Int, contribution: Int, isCutting: Bool) -> Int {
        let carried = remaining - appliedAdjustment
        return (isCutting ? max(carried, 0) : carried) + contribution
    }

    static func cappedBalance(_ balance: Int) -> (balance: Int, dropped: Int) {
        let capped = balance.clamped(to: -maximumBalance...maximumBalance)
        return (capped, balance - capped)
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

enum HealthWeighInSelectionMethod: String, Codable, Equatable {
    case morningEarliest
    case dayMinimum
}

struct HealthWeighInSampleMetadata: Codable, Equatable {
    let timestamp: Date
    let pounds: Double
}

struct HealthWeighInDay: Codable, Equatable, Identifiable {
    let dayIdentifier: String
    let representativePounds: Double
    let selectedSampleDate: Date
    let selectionMethod: HealthWeighInSelectionMethod
    let sampleCount: Int
    let samples: [HealthWeighInSampleMetadata]

    var id: String { dayIdentifier }

    /// Typed in without Apple Health, which has no sample for it. A read of Health mustn't drop these.
    var isOnlyInApp: Bool { sampleCount == 0 }

    static func typed(_ pounds: Double, on dayIdentifier: String, at date: Date) -> HealthWeighInDay {
        HealthWeighInDay(
            dayIdentifier: dayIdentifier, representativePounds: pounds, selectedSampleDate: date,
            selectionMethod: .morningEarliest, sampleCount: 0, samples: []
        )
    }
}

extension MealGroup {
    private static func minuteOfDay(_ date: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    // Deterministic fallback for legacy records without a saved meal.
    static func defaultForCurrentTime(_ date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> MealGroup {
        switch minuteOfDay(date, calendar: calendar) {
        case 240..<660: return .breakfast    // 4:00–11:00
        case 660..<870: return .lunch        // 11:00–14:30
        case 990..<1230: return .dinner      // 16:30–20:30
        default: return .snack
        }
    }

    static func suggested(
        for date: Date,
        archive: [String: [MealEntry]],
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> MealGroup {
        let fallback = defaultForCurrentTime(date, calendar: calendar)
        guard !archive.isEmpty else { return fallback }
        let target = minuteOfDay(date, calendar: calendar)
        var votes: [MealGroup: Int] = [:]
        var days = 0

        // One vote per day, using the closest log within 45 minutes.
        // Limit to ten matching days so recent changes can replace old habits.
        // Times are compared as they were where the food was logged, so travel doesn't shift them.
        // Entries without a saved time zone are skipped, since their local time isn't known.
        for offset in 1...28 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: date) else { continue }
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            let key = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            guard let entries = archive[key] else { continue }
            var nearest: MealGroup?
            var bestDistance = 46
            for entry in entries {
                guard let minute = entry.localMinuteOfDay else { continue }
                let delta = abs(minute - target)
                let distance = min(delta, 1440 - delta)
                if distance < bestDistance {
                    bestDistance = distance
                    nearest = entry.mealGroup
                } else if distance == bestDistance && nearest != entry.mealGroup {
                    nearest = nil
                }
            }
            guard let nearest else { continue }
            votes[nearest, default: 0] += 1
            days += 1
            if days == 10 { break }
        }
        guard let winner = votes.max(by: { $0.value < $1.value }),
              winner.value >= 4, winner.value * 10 >= days * 7 else { return fallback }
        return winner.key
    }

    /// How long after a log the next food is still taken as the same meal.
    /// Shorter for a snack, so it doesn't turn the meal after it into a snack.
    var carryOverTime: TimeInterval { self == .snack ? 10 * 60 : 30 * 60 }

    /// The meal to log to: the one last logged to today if that was moments ago, or the usual one for the time.
    static func current(
        for date: Date,
        archive: [String: [MealEntry]],
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> MealGroup {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let today = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        if let last = (archive[today] ?? []).filter({ $0.createdAt <= date }).max(by: { $0.createdAt < $1.createdAt }),
           date.timeIntervalSince(last.createdAt) < last.mealGroup.carryOverTime {
            return last.mealGroup
        }
        return suggested(for: date, archive: archive, calendar: calendar)
    }
}
