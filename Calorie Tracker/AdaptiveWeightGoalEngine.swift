import Foundation

struct AdaptiveWeightObservation {
    let day: Double
    let weightPounds: Double
}

struct AdaptiveExpenditureResult {
    let tdeeCalories: Double
    let trendWeightPounds: Double
    let weeklyWeightChangePounds: Double
    let confidence: AdaptiveEstimateConfidence
    let loggedIntakeDays: Int
    let weighInCount: Int
    let observationDayCount: Int
}

struct AdaptiveWeightGoalEngine {
    static let maximumWeeklyChangePounds = 2.0

    static func initialTDEE(bmrCalories: Int, activityLevel: TDEEActivityLevel) -> Double {
        max(Double(bmrCalories) * activityLevel.multiplier, 1)
    }

    static func estimateExpenditure(
        dayIDs: [String],
        intakeByDay: [String: Int],
        weightByDay: [String: Double],
        priorTDEE: Double
    ) -> AdaptiveExpenditureResult? {
        guard dayIDs.count >= 14 else { return nil }

        let loggedIDs = dayIDs.filter { (intakeByDay[$0] ?? 0) > 0 }
        let weightPoints = dayIDs.enumerated().compactMap { index, dayID -> AdaptiveWeightObservation? in
            guard let weight = weightByDay[dayID], weight.isFinite, weight > 0 else { return nil }
            return AdaptiveWeightObservation(day: Double(index), weightPounds: weight)
        }
        guard loggedIDs.count >= 10, weightPoints.count >= 5 else { return nil }
        guard let trend = robustTrend(points: weightPoints) else { return nil }

        let averageIntake = Double(loggedIDs.reduce(0) { $0 + (intakeByDay[$1] ?? 0) }) / Double(loggedIDs.count)
        let trendWeight = max(trend.intercept + trend.slope * Double(dayIDs.count - 1), 1)
        let energyDensity = dynamicEnergyDensityCaloriesPerPound(weightPounds: trendWeight)
        let observedTDEE = averageIntake - trend.slope * energyDensity

        let completeness = Double(loggedIDs.count) / Double(dayIDs.count)
        let weighInDensity = Double(weightPoints.count) / Double(dayIDs.count)
        let confidence: AdaptiveEstimateConfidence
        if dayIDs.count >= 35, completeness >= 0.85, weightPoints.count >= 14, weighInDensity >= 0.35 {
            confidence = .high
        } else if dayIDs.count >= 21, completeness >= 0.70, weightPoints.count >= 8 {
            confidence = .medium
        } else {
            confidence = .low
        }

        // Bayesian-style shrinkage protects the estimate from short-window water
        // shifts and logging noise. As evidence improves, observations dominate.
        let evidenceWeight: Double
        switch confidence {
        case .high: evidenceWeight = 0.85
        case .medium: evidenceWeight = 0.65
        case .low: evidenceWeight = 0.40
        case .starting: evidenceWeight = 0.25
        }
        let boundedObserved = clamp(observedTDEE, lower: priorTDEE * 0.55, upper: priorTDEE * 1.55)
        let blended = priorTDEE * (1 - evidenceWeight) + boundedObserved * evidenceWeight

        return AdaptiveExpenditureResult(
            tdeeCalories: max(blended, 1),
            trendWeightPounds: trendWeight,
            weeklyWeightChangePounds: trend.slope * 7,
            confidence: confidence,
            loggedIntakeDays: loggedIDs.count,
            weighInCount: weightPoints.count,
            observationDayCount: dayIDs.count
        )
    }

    static func suggestedCalories(
        tdeeCalories: Double,
        trendWeightPounds: Double,
        requestedWeeklyChangePounds: Double,
        bmrCalories: Int
    ) -> Int {
        let weeklyPounds = clamp(
            requestedWeeklyChangePounds,
            lower: -maximumWeeklyChangePounds,
            upper: maximumWeeklyChangePounds
        )
        let energyDensity = dynamicEnergyDensityCaloriesPerPound(weightPounds: trendWeightPounds)
        let dailyEnergyChange = weeklyPounds * energyDensity / 7
        let rawTarget = tdeeCalories + dailyEnergyChange

        // Avoid very-low-energy prescriptions. This is a product safety guard, not
        // a diagnosis or a substitute for clinician-supervised nutrition therapy.
        let minimumTarget = max(1_200.0, Double(bmrCalories) * 0.80)
        let maximumTarget = max(tdeeCalories + 1_000, minimumTarget)
        return Int(clamp(rawTarget, lower: minimumTarget, upper: maximumTarget).rounded())
    }

    /// Uses a Forbes/Hall-style changing partition of fat and lean tissue rather
    /// than treating every pound as exactly 3,500 kcal. In the absence of measured
    /// body composition, fat mass is approximated conservatively from body weight.
    static func dynamicEnergyDensityCaloriesPerPound(weightPounds: Double) -> Double {
        let weightKg = max(weightPounds * 0.45359237, 30)
        let estimatedFatMassKg = clamp(weightKg * 0.30, lower: 5, upper: weightKg * 0.60)
        let leanFraction = 10.4 / (10.4 + estimatedFatMassKg)
        let fatFraction = 1 - leanFraction
        let kcalPerKg = fatFraction * 9_500 + leanFraction * 1_100
        return kcalPerKg * 0.45359237
    }

    static func robustTrend(points: [AdaptiveWeightObservation]) -> (slope: Double, intercept: Double)? {
        guard points.count >= 2 else { return nil }
        var weights = points.map { point in
            // Half-life of roughly 14 days: recent measurements matter more while
            // older observations still stabilize the estimate.
            pow(0.5, (points.last!.day - point.day) / 14)
        }

        var fit: (slope: Double, intercept: Double)?
        for _ in 0..<4 {
            guard let current = weightedLinearRegression(points: points, weights: weights) else { return nil }
            fit = current
            let residuals = points.map { $0.weightPounds - (current.intercept + current.slope * $0.day) }
            let scale = max(median(residuals.map(abs)) * 1.4826, 0.25)
            weights = zip(points, residuals).map { point, residual in
                let recency = pow(0.5, (points.last!.day - point.day) / 14)
                let normalized = abs(residual) / (1.5 * scale)
                let huber = normalized <= 1 ? 1 : 1 / normalized
                return recency * huber
            }
        }
        return fit
    }

    private static func weightedLinearRegression(
        points: [AdaptiveWeightObservation],
        weights: [Double]
    ) -> (slope: Double, intercept: Double)? {
        let totalWeight = weights.reduce(0, +)
        guard totalWeight > 0, points.count == weights.count else { return nil }
        let meanX = zip(points, weights).reduce(0.0) { $0 + $1.0.day * $1.1 } / totalWeight
        let meanY = zip(points, weights).reduce(0.0) { $0 + $1.0.weightPounds * $1.1 } / totalWeight
        let numerator = zip(points, weights).reduce(0.0) {
            $0 + $1.1 * ($1.0.day - meanX) * ($1.0.weightPounds - meanY)
        }
        let denominator = zip(points, weights).reduce(0.0) {
            $0 + $1.1 * pow($1.0.day - meanX, 2)
        }
        guard denominator > 0 else { return nil }
        let slope = numerator / denominator
        return (slope, meanY - slope * meanX)
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }

    private static func clamp(_ value: Double, lower: Double, upper: Double) -> Double {
        min(max(value, lower), upper)
    }
}
