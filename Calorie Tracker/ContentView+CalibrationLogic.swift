// Calorie Tracker 2026

import SwiftUI

extension ContentView {

    var smartAdjustmentInsight: SmartAdjustmentInsight {
        smartAdjustmentInsight(referenceDate: Date())
    }

    var tdeeAnalyticsInsight: TDEEAnalyticsInsight {
        tdeeAnalyticsInsight(referenceDate: Date())
    }

    func tdeeAnalyticsInsight(referenceDate: Date) -> TDEEAnalyticsInsight {
        let windowDayCount = 30
        let minimumLoggedDays = 21
        let minimumWeighIns = 8
        let dayIDs = trailingDayIdentifiers(endingAt: referenceDate, count: windowDayCount, endingOffsetDays: 1)
        guard dayIDs.count == windowDayCount else {
            return tdeeAnalyticsUnavailable(reason: "Need 30 completed days.", loggedDays: 0, burnDays: 0, weighIns: 0, windowDayCount: windowDayCount)
        }

        let loggedIntakeDays = dayIDs.filter { dailyCalories(for: $0) > 0 }
        let burnValues = dayIDs.compactMap { burnedBaselineForCalibration(dayIdentifier: $0) }
        let weightByDay = Dictionary(uniqueKeysWithValues: healthWeighIns.map { ($0.dayIdentifier, $0.representativePounds) })
        let spikeExcludedDays = spikeExcludedDayIDs(orderedDayIDs: dayIDs, weightByDay: weightByDay)
        let weightPoints = dayIDs.enumerated().compactMap { index, dayID -> (day: Double, pounds: Double)? in
            guard !spikeExcludedDays.contains(dayID), let pounds = weightByDay[dayID] else { return nil }
            return (Double(index), pounds)
        }

        guard loggedIntakeDays.count >= minimumLoggedDays else {
            return tdeeAnalyticsUnavailable(
                reason: "Need at least \(minimumLoggedDays) completed food days.",
                loggedDays: loggedIntakeDays.count,
                burnDays: burnValues.count,
                weighIns: weightPoints.count,
                windowDayCount: windowDayCount
            )
        }
        guard burnValues.count >= minimumLoggedDays else {
            return tdeeAnalyticsUnavailable(
                reason: "Need at least \(minimumLoggedDays) completed burn days.",
                loggedDays: loggedIntakeDays.count,
                burnDays: burnValues.count,
                weighIns: weightPoints.count,
                windowDayCount: windowDayCount
            )
        }
        guard weightPoints.count >= minimumWeighIns else {
            return tdeeAnalyticsUnavailable(
                reason: "Need at least \(minimumWeighIns) stored weigh-ins.",
                loggedDays: loggedIntakeDays.count,
                burnDays: burnValues.count,
                weighIns: weightPoints.count,
                windowDayCount: windowDayCount
            )
        }

        let smoothedWeightPoints = smoothedWeightTrendPoints(weightPoints)
        guard let dailyWeightSlope = linearWeightSlopePerDay(points: smoothedWeightPoints) else {
            return tdeeAnalyticsUnavailable(
                reason: "Need a usable smoothed weight trend.",
                loggedDays: loggedIntakeDays.count,
                burnDays: burnValues.count,
                weighIns: weightPoints.count,
                windowDayCount: windowDayCount
            )
        }

        let averageIntake = Double(loggedIntakeDays.reduce(0) { $0 + dailyCalories(for: $1) }) / Double(loggedIntakeDays.count)
        let dailyWeightEnergy = dailyWeightSlope * 3500.0
        let tdee = max(Int((averageIntake - dailyWeightEnergy).rounded()), 1)
        let averageBMR = max(resolvedBMRCalories, 1)
        let averageRecordedBurn = max(Int((Double(burnValues.reduce(0, +)) / Double(burnValues.count)).rounded()), 1)
        let averageActive = max(averageRecordedBurn - averageBMR, 0)
        let tef = estimatedThermicEffectCalories(dayIDs: loggedIntakeDays, averageIntake: averageIntake)
        let neat = max(tdee - averageBMR - averageActive - tef, 0)

        return TDEEAnalyticsInsight(
            tdeeCalories: tdee,
            averageIntakeCalories: Int(averageIntake.rounded()),
            averageBMRCalories: averageBMR,
            averageRecordedBurnCalories: averageRecordedBurn,
            averageActiveCalories: averageActive,
            thermicEffectCalories: tef,
            neatCalories: neat,
            weightChangePounds: dailyWeightSlope * Double(windowDayCount - 1),
            dailyWeightEnergyCalories: Int(dailyWeightEnergy.rounded()),
            loggedIntakeDays: loggedIntakeDays.count,
            loggedBurnDays: burnValues.count,
            weighInCount: weightPoints.count,
            windowDayCount: windowDayCount,
            unavailableReason: nil
        )
    }

    func smartAdjustmentInsight(referenceDate: Date) -> SmartAdjustmentInsight {
        let minimumWeeklyWeighIns = 3
        let currentWeekIDs = trailingDayIdentifiers(endingAt: referenceDate, count: 7, endingOffsetDays: 1)
        let priorWeekIDs = trailingDayIdentifiers(endingAt: referenceDate, count: 7, endingOffsetDays: 8)
        guard currentWeekIDs.count == 7, priorWeekIDs.count == 7 else {
            return SmartAdjustmentInsight.unavailable
        }

        let combinedDayIDs = priorWeekIDs + currentWeekIDs
        let weightByDay = Dictionary(uniqueKeysWithValues: healthWeighIns.map { ($0.dayIdentifier, $0.representativePounds) })
        let spikeExcludedDays = spikeExcludedDayIDs(orderedDayIDs: combinedDayIDs, weightByDay: weightByDay)

        let validPriorWeights = priorWeekIDs.compactMap { dayID -> Double? in
            guard !spikeExcludedDays.contains(dayID) else { return nil }
            return weightByDay[dayID]
        }
        let validCurrentWeights = currentWeekIDs.compactMap { dayID -> Double? in
            guard !spikeExcludedDays.contains(dayID) else { return nil }
            return weightByDay[dayID]
        }

        let intakeLoggedDays = currentWeekIDs.filter { dailyCalories(for: $0) > 0 }.count
        let currentWeekBaselineBurns = currentWeekIDs.map { burnedBaselineForCalibration(dayIdentifier: $0) }
        let missingBurnDays = currentWeekBaselineBurns.filter { $0 == nil }.count

        func unavailable(_ reason: String) -> SmartAdjustmentInsight {
            SmartAdjustmentInsight(
                freshTDEECalories: nil,
                projectedOffsetCalories: nil,
                projectedOffsetStepCalories: nil,
                projectedTDEECalories: nil,
                averageIntakeCalories: nil,
                averageBaseBurnCalories: nil,
                predictedWeightChangePounds: nil,
                actualWeightChangePounds: nil,
                priorAverageWeightPounds: nil,
                currentAverageWeightPounds: nil,
                dailyErrorCalories: nil,
                intakeLoggedDays: intakeLoggedDays,
                priorWeighInCount: validPriorWeights.count,
                currentWeighInCount: validCurrentWeights.count,
                missingBurnDays: missingBurnDays,
                isProjectedAtLimit: false,
                unavailableReason: reason
            )
        }

        guard validPriorWeights.count >= minimumWeeklyWeighIns else {
            return unavailable("Need at least \(minimumWeeklyWeighIns) valid Health weigh-ins in the prior week.")
        }
        guard validCurrentWeights.count >= minimumWeeklyWeighIns else {
            return unavailable("Need at least \(minimumWeeklyWeighIns) valid Health weigh-ins in the current week.")
        }
        guard Double(intakeLoggedDays) / 7.0 >= 0.85 else {
            return unavailable("Intake logging is below 85% for the week.")
        }
        guard missingBurnDays <= 2 else {
            return unavailable("Burn baseline is missing for too many days this week.")
        }

        let wPrev = validPriorWeights.reduce(0, +) / Double(validPriorWeights.count)
        let wCurr = validCurrentWeights.reduce(0, +) / Double(validCurrentWeights.count)
        let jumpLimit = max(wPrev * 0.025, 0.01)
        guard abs(wCurr - wPrev) <= jumpLimit else {
            return unavailable("Week-over-week average weight jump exceeded 2.5%.")
        }

        let fallbackBurn = {
            let available = currentWeekBaselineBurns.compactMap { $0 }
            if available.isEmpty { return manualBMRCalories }
            let avg = Double(available.reduce(0, +)) / Double(available.count)
            return max(Int(avg.rounded()), 1)
        }()

        let averageBaseBurn = currentWeekIDs.reduce(0.0) { partial, dayID in
            partial + Double(burnedBaselineForCalibration(dayIdentifier: dayID) ?? fallbackBurn)
        } / 7.0
        let averageIntake = currentWeekIDs.reduce(0.0) { partial, dayID in
            partial + Double(dailyCalories(for: dayID))
        } / 7.0
        let predictedDeltaKcal = currentWeekIDs.reduce(0.0) { partial, dayID in
            let intake = Double(dailyCalories(for: dayID))
            let burned = Double(burnedBaselineForCalibration(dayIdentifier: dayID) ?? fallbackBurn)
            return partial + (intake - burned)
        }
        let actualDeltaKcal = (wCurr - wPrev) * 3500.0
        let dailyError = (actualDeltaKcal - predictedDeltaKcal) / 7.0

        var recentErrors = calibrationState.recentDailyErrors
        recentErrors.append(dailyError)
        if recentErrors.count > 4 {
            recentErrors = Array(recentErrors.suffix(4))
        }

        let isFastStart = calibrationState.appliedWeekCount < 3
        let adjustmentParams = calibrationAdjustmentParameters(recentErrors: recentErrors, isFastStart: isFastStart)
        let smoothedDailyError = clamp(
            weightedErrorMean(recentErrors),
            lower: -adjustmentParams.errorClamp,
            upper: adjustmentParams.errorClamp
        )
        let offsetStep = clamp(
            (-smoothedDailyError) * adjustmentParams.alpha,
            lower: -adjustmentParams.maxStep,
            upper: adjustmentParams.maxStep
        )
        let projectedOffset = Int(
            clamp(
                Double(calibrationState.calibrationOffsetCalories) + offsetStep,
                lower: -adjustmentParams.offsetLimit,
                upper: adjustmentParams.offsetLimit
            ).rounded()
        )
        let freshTDEE = max(Int((averageIntake - (actualDeltaKcal / 7.0)).rounded()), 1)
        let projectedTDEE = max(Int(averageBaseBurn.rounded()) + projectedOffset, 1)

        return SmartAdjustmentInsight(
            freshTDEECalories: freshTDEE,
            projectedOffsetCalories: projectedOffset,
            projectedOffsetStepCalories: Int(offsetStep.rounded()),
            projectedTDEECalories: projectedTDEE,
            averageIntakeCalories: Int(averageIntake.rounded()),
            averageBaseBurnCalories: Int(averageBaseBurn.rounded()),
            predictedWeightChangePounds: predictedDeltaKcal / 3500.0,
            actualWeightChangePounds: actualDeltaKcal / 3500.0,
            priorAverageWeightPounds: wPrev,
            currentAverageWeightPounds: wCurr,
            dailyErrorCalories: Int(dailyError.rounded()),
            intakeLoggedDays: intakeLoggedDays,
            priorWeighInCount: validPriorWeights.count,
            currentWeighInCount: validCurrentWeights.count,
            missingBurnDays: missingBurnDays,
            isProjectedAtLimit: abs(Double(projectedOffset)) >= adjustmentParams.offsetLimit,
            unavailableReason: nil
        )
    }

    private func tdeeAnalyticsUnavailable(
        reason: String,
        loggedDays: Int,
        burnDays: Int,
        weighIns: Int,
        windowDayCount: Int
    ) -> TDEEAnalyticsInsight {
        TDEEAnalyticsInsight(
            tdeeCalories: nil,
            averageIntakeCalories: nil,
            averageBMRCalories: resolvedBMRCalories,
            averageRecordedBurnCalories: nil,
            averageActiveCalories: nil,
            thermicEffectCalories: nil,
            neatCalories: nil,
            weightChangePounds: nil,
            dailyWeightEnergyCalories: nil,
            loggedIntakeDays: loggedDays,
            loggedBurnDays: burnDays,
            weighInCount: weighIns,
            windowDayCount: windowDayCount,
            unavailableReason: reason
        )
    }

    private func smoothedWeightTrendPoints(_ points: [(day: Double, pounds: Double)]) -> [(day: Double, pounds: Double)] {
        guard !points.isEmpty else { return [] }
        return points.indices.map { index in
            let lower = max(points.startIndex, index - 2)
            let upper = min(points.index(before: points.endIndex), index + 2)
            let neighbors = points[lower...upper].map { $0.pounds }
            let smoothed = neighbors.reduce(0, +) / Double(neighbors.count)
            return (points[index].day, smoothed)
        }
    }

    private func linearWeightSlopePerDay(points: [(day: Double, pounds: Double)]) -> Double? {
        guard points.count >= 2 else { return nil }
        let count = Double(points.count)
        let meanDay = points.reduce(0) { $0 + $1.day } / count
        let meanWeight = points.reduce(0) { $0 + $1.pounds } / count
        let numerator = points.reduce(0.0) { partial, point in
            partial + ((point.day - meanDay) * (point.pounds - meanWeight))
        }
        let denominator = points.reduce(0.0) { partial, point in
            partial + pow(point.day - meanDay, 2)
        }
        guard denominator > 0 else { return nil }
        return numerator / denominator
    }

    private func estimatedThermicEffectCalories(dayIDs: [String], averageIntake: Double) -> Int {
        let totals = dayIDs.reduce(into: [String: Int]()) { partial, dayID in
            for (key, value) in nutrientTotals(for: dayID) {
                partial[key, default: 0] += value
            }
        }
        let dayCount = max(Double(dayIDs.count), 1)
        let proteinCalories = Double(totals["g_protein"] ?? 0) / dayCount * 4.0
        let carbCalories = Double(totals["g_carbs"] ?? 0) / dayCount * 4.0
        let fatCalories = Double(totals["g_fat"] ?? 0) / dayCount * 9.0
        let macroCalories = proteinCalories + carbCalories + fatCalories
        let estimated: Double
        if averageIntake > 0, macroCalories / averageIntake >= 0.5 {
            estimated = (proteinCalories * 0.25) + (carbCalories * 0.075) + (fatCalories * 0.025)
        } else {
            estimated = averageIntake * 0.10
        }
        return Int(clamp(estimated, lower: averageIntake * 0.05, upper: averageIntake * 0.15).rounded())
    }

    func scheduleCalibrationEvaluation(force: Bool = false) {
        guard isCurrentDevicePrimaryHealthSource, healthKitService.authorizationState == .connected else { return }
        if !force, let last = lastCalibrationEvaluationAt, Date().timeIntervalSince(last) < 60 * 60 * 6 {
            return
        }

        calibrationEvaluationTask?.cancel()
        calibrationEvaluationTask = Task(priority: .utility) {
            let reducedWeights = await healthKitService.fetchReducedBodyMassHistory(days: 56)
            let history = await adjustmentHistory()
            guard !Task.isCancelled, isCurrentDevicePrimaryHealthSource else { return }
            await MainActor.run {
                lastCalibrationEvaluationAt = Date()
                keepRecentWeighIns(reducedWeights)
                applyAdjustmentHistory(history)
                evaluateWeeklyCalibrationIfNeeded(referenceDate: Date())
                evaluateAdaptiveWeightGoal(referenceDate: Date())
            }
        }
    }

    func evaluateWeeklyCalibrationIfNeeded(referenceDate: Date) {
        let minimumWeeklyWeighIns = 3
        let weekID = calibrationWeekID(for: referenceDate)
        if calibrationState.lastAppliedWeekID == weekID {
            return
        }

        let currentWeekIDs = trailingDayIdentifiers(endingAt: referenceDate, count: 7, endingOffsetDays: 1)
        let priorWeekIDs = trailingDayIdentifiers(endingAt: referenceDate, count: 7, endingOffsetDays: 8)
        guard currentWeekIDs.count == 7, priorWeekIDs.count == 7 else {
            markCalibrationSkipped(reason: "Unable to build weekly windows.")
            return
        }

        let combinedDayIDs = priorWeekIDs + currentWeekIDs
        let weightByDay = Dictionary(uniqueKeysWithValues: healthWeighIns.map { ($0.dayIdentifier, $0.representativePounds) })
        let spikeExcludedDays = spikeExcludedDayIDs(orderedDayIDs: combinedDayIDs, weightByDay: weightByDay)

        let validPriorWeights = priorWeekIDs.compactMap { dayID -> Double? in
            guard !spikeExcludedDays.contains(dayID) else { return nil }
            return weightByDay[dayID]
        }
        let validCurrentWeights = currentWeekIDs.compactMap { dayID -> Double? in
            guard !spikeExcludedDays.contains(dayID) else { return nil }
            return weightByDay[dayID]
        }
        guard validPriorWeights.count >= minimumWeeklyWeighIns else {
            markCalibrationSkipped(reason: "Need at least \(minimumWeeklyWeighIns) valid Health weigh-ins in the prior week.")
            return
        }
        guard validCurrentWeights.count >= minimumWeeklyWeighIns else {
            markCalibrationSkipped(reason: "Need at least \(minimumWeeklyWeighIns) valid Health weigh-ins in the current week.")
            return
        }

        let intakeLoggedDays = currentWeekIDs.filter { dailyCalories(for: $0) > 0 }.count
        let intakeCompleteness = Double(intakeLoggedDays) / 7.0
        guard intakeCompleteness >= 0.85 else {
            markCalibrationSkipped(reason: "Intake logging is below 85% for the week.")
            return
        }

        let currentWeekBaselineBurns = currentWeekIDs.map { burnedBaselineForCalibration(dayIdentifier: $0) }
        let missingBurnDays = currentWeekBaselineBurns.filter { $0 == nil }.count
        guard missingBurnDays <= 2 else {
            markCalibrationSkipped(reason: "Burn baseline is missing for too many days this week.")
            return
        }

        let wPrev = validPriorWeights.reduce(0, +) / Double(validPriorWeights.count)
        let wCurr = validCurrentWeights.reduce(0, +) / Double(validCurrentWeights.count)
        let jumpLimit = max(wPrev * 0.025, 0.01)
        guard abs(wCurr - wPrev) <= jumpLimit else {
            markCalibrationSkipped(reason: "Week-over-week average weight jump exceeded 2.5%.")
            return
        }

        let fallbackBurn = {
            let available = currentWeekBaselineBurns.compactMap { $0 }
            if available.isEmpty { return manualBMRCalories }
            let avg = Double(available.reduce(0, +)) / Double(available.count)
            return max(Int(avg.rounded()), 1)
        }()

        let predictedDeltaKcal = currentWeekIDs.reduce(0.0) { partial, dayID in
            let intake = Double(dailyCalories(for: dayID))
            let burned = Double(burnedBaselineForCalibration(dayIdentifier: dayID) ?? fallbackBurn)
            return partial + (intake - burned)
        }
        let actualDeltaKcal = (wCurr - wPrev) * 3500.0
        let dailyError = (actualDeltaKcal - predictedDeltaKcal) / 7.0

        var recentErrors = calibrationState.recentDailyErrors
        recentErrors.append(dailyError)
        if recentErrors.count > 4 {
            recentErrors = Array(recentErrors.suffix(4))
        }

        let isFastStart = calibrationState.appliedWeekCount < 3
        let adjustmentParams = calibrationAdjustmentParameters(recentErrors: recentErrors, isFastStart: isFastStart)
        let smoothedDailyError = clamp(
            weightedErrorMean(recentErrors),
            lower: -adjustmentParams.errorClamp,
            upper: adjustmentParams.errorClamp
        )
        // Invert correction sign: positive error implies burn was overestimated, so offset must decrease.
        let offsetStep = clamp(
            (-smoothedDailyError) * adjustmentParams.alpha,
            lower: -adjustmentParams.maxStep,
            upper: adjustmentParams.maxStep
        )
        let newOffset = Int(
            clamp(
                Double(calibrationState.calibrationOffsetCalories) + offsetStep,
                lower: -adjustmentParams.offsetLimit,
                upper: adjustmentParams.offsetLimit
            ).rounded()
        )

        calibrationState.calibrationOffsetCalories = newOffset
        calibrationState.recentDailyErrors = recentErrors
        calibrationState.appliedWeekCount += 1
        calibrationState.lastAppliedWeekID = weekID
        calibrationState.lastRunDate = Date()
        calibrationState.lastRunStatus = .applied
        calibrationState.lastSkipReason = nil
        calibrationState.dataQualityChecks += 1
        calibrationState.dataQualityPasses += 1
        saveCalibrationState()
        syncCurrentDayGoalArchive()
    }

    func markCalibrationSkipped(reason: String) {
        calibrationState.lastRunDate = Date()
        calibrationState.lastRunStatus = .skipped
        calibrationState.lastSkipReason = reason
        calibrationState.dataQualityChecks += 1
        saveCalibrationState()
    }

    func burnedBaselineForCalibration(dayIdentifier: String) -> Int? {
        if dayIdentifier == todayDayIdentifier {
            return calorieBasedBurnedBaselineToday
        }
        guard let burned = dailyBurnedCalorieArchive[dayIdentifier] else { return nil }
        let effectiveOffset = dailyCalibrationOffsetArchive[dayIdentifier]
            ?? (calibrationState.isEnabled ? calibrationState.calibrationOffsetCalories : 0)
        return max(burned - effectiveOffset, 1)
    }

    func trailingDayIdentifiers(endingAt referenceDate: Date, count: Int, endingOffsetDays: Int) -> [String] {
        guard count > 0 else { return [] }
        let referenceDay = centralCalendar.startOfDay(for: referenceDate)
        guard let endingDay = centralCalendar.date(byAdding: .day, value: -endingOffsetDays, to: referenceDay) else {
            return []
        }

        return (0..<count).compactMap { index in
            let offset = -(count - 1 - index)
            guard let day = centralCalendar.date(byAdding: .day, value: offset, to: endingDay) else { return nil }
            return centralDayIdentifier(for: day)
        }
    }

    func spikeExcludedDayIDs(orderedDayIDs: [String], weightByDay: [String: Double]) -> Set<String> {
        guard orderedDayIDs.count > 1 else { return [] }
        var excluded: Set<String> = []
        for index in 1..<orderedDayIDs.count {
            let previous = orderedDayIDs[index - 1]
            let current = orderedDayIDs[index]
            guard let previousWeight = weightByDay[previous], let currentWeight = weightByDay[current] else {
                continue
            }
            if abs(currentWeight - previousWeight) > 4.0 {
                excluded.insert(current)
            }
        }
        return excluded
    }

    func weightedErrorMean(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let trimmed = Array(values.suffix(Self.calibrationErrorWeights.count))
        let weights = Array(Self.calibrationErrorWeights.suffix(trimmed.count))
        let weightedSum = zip(trimmed, weights).reduce(0.0) { partial, element in
            partial + (element.0 * element.1)
        }
        let totalWeight = weights.reduce(0, +)
        guard totalWeight > 0 else { return 0 }
        return weightedSum / totalWeight
    }

    struct CalibrationAdjustmentParameters {
        let errorClamp: Double
        let alpha: Double
        let maxStep: Double
        let offsetLimit: Double
    }

    func calibrationAdjustmentParameters(recentErrors: [Double], isFastStart: Bool) -> CalibrationAdjustmentParameters {
        let defaultParams = CalibrationAdjustmentParameters(
            errorClamp: 100,
            alpha: isFastStart ? 0.5 : 0.2,
            maxStep: isFastStart ? 60 : 40,
            offsetLimit: 450
        )

        let trailing = Array(recentErrors.suffix(3))
        guard trailing.count == 3 else { return defaultParams }

        let signs = trailing.map { value -> Int in
            if value > 0 { return 1 }
            if value < 0 { return -1 }
            return 0
        }
        guard let firstSign = signs.first, firstSign != 0, signs.allSatisfy({ $0 == firstSign }) else {
            return defaultParams
        }

        let absErrors = trailing.map { abs($0) }
        guard absErrors.allSatisfy({ $0 >= 250 }) else { return defaultParams }

        let meanAbs = absErrors.reduce(0, +) / Double(absErrors.count)
        let intensity = clamp((meanAbs - 250) / 600 + 1, lower: 1, upper: 2)

        return CalibrationAdjustmentParameters(
            errorClamp: 100 * intensity,
            alpha: (isFastStart ? 0.5 : 0.2) + (isFastStart ? 0.1 : 0.15) * (intensity - 1),
            maxStep: (isFastStart ? 60 : 40) * intensity,
            offsetLimit: 450 + (150 * (intensity - 1))
        )
    }

    func calibrationWeekID(for date: Date) -> String {
        let components = centralCalendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        let year = components.yearForWeekOfYear ?? 0
        let week = components.weekOfYear ?? 0
        return String(format: "%04d-W%02d", year, week)
    }

    func nextCalibrationRunDate(from date: Date) -> Date? {
        let startOfDay = centralCalendar.startOfDay(for: date)
        guard let startOfWeek = centralCalendar.dateInterval(of: .weekOfYear, for: startOfDay)?.start else {
            return nil
        }
        return centralCalendar.date(byAdding: .day, value: 7, to: startOfWeek)
    }

    func clamp(_ value: Double, lower: Double, upper: Double) -> Double {
        min(max(value, lower), upper)
    }

}
