// Calorie Tracker 2026

import SwiftUI

extension ContentView {

    private var isBlueprint: Bool { appThemeStyleRaw == AppThemeStyle.blueprint.rawValue }
    private var themeStyle: AppThemeStyle { isBlueprint ? .blueprint : .ember }

    var surfacePrimary: Color {
        if AppUI.isCanopy { return Canopy.card }
        return colorScheme == .dark
            ? AppTheme.surfaceBase(for: themeStyle)
            : Color.white
    }

    var surfaceSecondary: Color {
        if AppUI.isCanopy { return Canopy.fill }
        return colorScheme == .dark
            ? AppTheme.inputSurface(for: themeStyle)
            : (isBlueprint ? Color(red: 0.96, green: 0.97, blue: 0.99) : Color(red: 0.97, green: 0.96, blue: 0.94))
    }

    var textPrimary: Color {
        if AppUI.isCanopy { return Canopy.ink }
        return colorScheme == .dark
            ? (isBlueprint ? Color(red: 0.95, green: 0.96, blue: 0.98) : Color(red: 0.961, green: 0.941, blue: 0.902))
            : (isBlueprint ? Color(red: 0.10, green: 0.11, blue: 0.14) : Color(red: 0.12, green: 0.10, blue: 0.08))
    }

    var textSecondary: Color {
        if AppUI.isCanopy { return Canopy.secondary }
        return colorScheme == .dark
            ? AppTheme.secondaryText
            : (isBlueprint ? Color(red: 0.45, green: 0.47, blue: 0.52) : Color(red: 0.45, green: 0.42, blue: 0.38))
    }

    var accent: Color { AppTheme.accent }
    var dividerColor: Color { AppTheme.divider(for: themeStyle) }
    var inactiveControlFill: Color { AppTheme.inactiveFill(for: themeStyle) }

    var backgroundTop: Color {
        if AppUI.isCanopy { return Canopy.background }
        return colorScheme == .dark
            ? (isBlueprint ? Color(red: 0.07, green: 0.08, blue: 0.12) : Color(red: 0.059, green: 0.051, blue: 0.039))
            : (isBlueprint ? Color(red: 0.96, green: 0.97, blue: 0.99) : Color(red: 0.97, green: 0.95, blue: 0.92))
    }

    var backgroundBottom: Color {
        if AppUI.isCanopy { return Canopy.background }
        return colorScheme == .dark
            ? (isBlueprint ? Color(red: 0.10, green: 0.11, blue: 0.17) : Color(red: 0.078, green: 0.063, blue: 0.039))
            : (isBlueprint ? Color(red: 0.92, green: 0.93, blue: 0.97) : Color(red: 0.93, green: 0.90, blue: 0.86))
    }

    var centralCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }

    var todayDayIdentifier: String {
        centralDayIdentifier(for: Date())
    }

    var currentHistoryMonthTitle: String {
        displayedHistoryMonth.formatted(.dateTime.month(.wide).year())
    }

    var historyMonthDays: [Date?] {
        guard
            let monthInterval = centralCalendar.dateInterval(of: .month, for: displayedHistoryMonth),
            let firstWeekInterval = centralCalendar.dateInterval(of: .weekOfMonth, for: monthInterval.start),
            let lastDayOfMonth = centralCalendar.date(byAdding: DateComponents(day: -1), to: monthInterval.end),
            let lastWeekInterval = centralCalendar.dateInterval(of: .weekOfMonth, for: lastDayOfMonth)
        else {
            return []
        }

        var days: [Date?] = []
        var cursor = firstWeekInterval.start
        while cursor < lastWeekInterval.end {
            if monthInterval.contains(cursor) {
                days.append(cursor)
            } else {
                days.append(nil)
            }

            guard let next = centralCalendar.date(byAdding: .day, value: 1, to: cursor) else {
                break
            }
            cursor = next
        }
        return days
    }

    var deficitCalories: Int { min(max(storedDeficitCalories, 0), 2500) }
    var surplusCalories: Int { min(max(storedSurplusCalories, 0), 2500) }
    var weekendDeficitCalories: Int { min(max(storedWeekendDeficitCalories, 0), 2500) }
    var fixedGoalCalories: Int { min(max(storedFixedGoalCalories, 1), 6000) }
    var manualBMRCalories: Int { min(max(storedManualBMRCalories, 800), 4000) }

    func goalTypeForDay(_ identifier: String) -> GoalType {
        if identifier == todayDayIdentifier {
            if shouldUseSyncedPrimaryHealthSource {
                return dailyGoalTypeArchive[identifier].flatMap(GoalType.init(rawValue:)) ?? goalType
            }
            if breakPlan != nil { return .surplus }
            if caloriePlanningMode == .weightGoal {
                let weeklyChange = resolvedWeeklyWeightGoalPounds(
                    referenceWeight: weightGoalState.trendWeightPounds
                        ?? effectiveHealthProfile.map { Double($0.weightPounds) }
                        ?? 170
                )
                if weeklyChange > 0.0001 { return .surplus }
                if weeklyChange < -0.0001 { return .deficit }
                return .fixed
            }
            return goalType
        }
        if let raw = dailyGoalTypeArchive[identifier], let type = GoalType(rawValue: raw) {
            return type
        }
        return isOnBreak(identifier) ? .surplus : goalType
    }

    /// Which way a finished day counts in the balance. The goal type archive doesn't track weight-goal mode,
    /// so its current direction is used there.
    func finishedGoalType(_ identifier: String) -> GoalType {
        caloriePlanningMode == .weightGoal ? calorieGoalSettings.goalType(on: identifier) : goalTypeForDay(identifier)
    }

    func isOnBreak(_ identifier: String) -> Bool { calorieGoalSettings.isOnBreak(on: identifier) }

    /// The break today is part of.
    var breakPlan: BreakPlan? {
        guard caloriePlanningMode == .weightGoal || goalType != .fixed,
              let plan = BreakPlan(data: storedBreakPlanData), plan.contains(todayDayIdentifier) else { return nil }
        return plan
    }

    func deficitForDay(_ identifier: String) -> Int {
        if goalTypeForDay(identifier) == .fixed || isOnBreak(identifier) {
            return 0
        }
        guard useWeekendDeficit else {
            return goalTypeForDay(identifier) == .surplus ? surplusCalories : deficitCalories
        }
        guard let date = date(fromCentralDayIdentifier: identifier) else {
            return goalTypeForDay(identifier) == .surplus ? surplusCalories : deficitCalories
        }
        let weekday = centralCalendar.component(.weekday, from: date)
        return GoalDays.contains(differentGoalDays, weekday) ? weekendDeficitCalories : (goalTypeForDay(identifier) == .surplus ? surplusCalories : deficitCalories)
    }

}
