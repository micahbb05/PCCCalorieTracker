import Foundation

// TEST VERSION. Not part of the app. The app's own engine is unchanged; see README.md for what differs and why.

/// Learns how many calories someone burns from the food they log, their weight, and their activity.
///
/// Every day it predicts the next weigh-in from food minus burned, then compares it with the scale. Most of a
/// surprise is put down to water, which fades within days. What keeps coming back moves the burn estimate.
/// (A Kalman filter over trend weight, burn, and water weight.)
enum LearnedBurnEngine {
    struct Day {
        /// Nil when the day's burn isn't known.
        var measured: (resting: Int, activity: Int)?
        /// Nil when food wasn't logged or can't be trusted.
        var intake: Int?
        var digestion = 0.0
        var pounds: Double?
        /// The scale moved for a reason other than fat, such as starting creatine.
        var isWeightShift = false
    }

    /// What body fat is estimated from. Without it, a pound counts as `caloriesPerPound`.
    struct Body {
        var heightInches: Double
        var age: Int
        var isMale: Bool
    }

    struct Estimate: Codable, Equatable {
        /// The day it was made for, using only the days before it.
        let day: String
        /// Added each day to resting burn plus the counted share of activity.
        let base: Int
        /// Average calories burned a day lately, give or take `margin`.
        let averageBurn: Int
        let margin: Int
        /// Average resting burn plus counted activity lately, so a burn set by hand can be turned into a base.
        let averageMeasured: Int
        let foodDays: Int
        let weighIns: Int
    }

    /// About 72% of the calories from extra activity show up in total burn, since the body saves some elsewhere.
    static let activityShare = 0.7
    static let caloriesPerPound = 3250.0
    static let minimumFoodDays = 14
    static let minimumWeighIns = 8

    /// Burn follows food: this share of a change in usual intake shows up in burn. About 14% is the body adapting;
    /// the rest covers food that goes unlogged, which grows with how much is eaten.
    private static let adaptation = 0.2
    private static let adaptationDays = 14.0
    /// How far to trust the body fat estimate over `caloriesPerPound`.
    private static let bodyFatTrust = 0.75
    /// The filter's own margin leaves out what it can't see, such as logging habits changing.
    private static let marginScale = 1.7

    private static let recentDays = 28
    private static let dailyBurnDrift = 7.0
    private static let startingBurnError = 300.0
    private static let waterSwing = 0.9
    private static let waterCarryover = 0.7
    private static let scaleError = 0.35
    private static let trendDrift = 0.03
    private static let unknownFoodError = 600.0
    private static let weightShiftSize = 3.0

    /// Calories spent digesting a day's food: by nutrient when most of it has them, otherwise a tenth.
    static func digestion(calories: Int, protein: Int, carbs: Int, fat: Int) -> Double {
        let calories = Double(max(calories, 0))
        let fromProtein = Double(protein) * 4, fromCarbs = Double(carbs) * 4, fromFat = Double(fat) * 9
        guard fromProtein + fromCarbs + fromFat >= calories / 2 else { return calories * 0.1 }
        return min(max(fromProtein * 0.25 + fromCarbs * 0.075 + fromFat * 0.025, calories * 0.05), calories * 0.15)
    }

    /// Calories in a pound gained or lost. Lean people lose and gain more muscle and water with their fat, so theirs
    /// holds fewer. (Body fat from BMI by Deurenberg, the fat share of weight change by Forbes.)
    static func caloriesPerPound(at pounds: Double, body: Body?) -> Double {
        guard let body, body.heightInches > 0 else { return caloriesPerPound }
        let kilograms = pounds * 0.45359237, meters = body.heightInches * 0.0254
        let percent = 1.2 * kilograms / (meters * meters) + 0.23 * Double(body.age) - (body.isMale ? 10.8 : 0) - 5.4
        let fat = min(max(percent / 100, 0.08), 0.5) * kilograms
        let lean = 10.4 / (10.4 + fat)
        let estimate = (lean * 1816 + (1 - lean) * 9441) * 0.45359237
        return (1 - bodyFatTrust) * caloriesPerPound + bodyFatTrust * estimate
    }

    /// `days` are consecutive, oldest first, ending the day before `day`. Nil until there's enough to learn from.
    static func estimate(for day: String, from days: [Day], body: Body? = nil) -> Estimate? {
        let known = days.filter { $0.measured != nil && $0.intake != nil }
        let weighIns = days.filter { $0.pounds != nil }.count
        guard known.count >= minimumFoodDays, weighIns >= minimumWeighIns,
              let first = days.firstIndex(where: { $0.pounds != nil }), let firstPounds = days[first].pounds
        else { return nil }

        // Before any weigh-ins, the best guess is a typical active person's burn.
        let start = known.prefix(14)
        var burn = average(start.map {
            Double($0.measured!.resting) * 0.4 + Double($0.measured!.activity) * (0.5 - activityShare) - $0.digestion
        })
        var weight = firstPounds, water = 0.0
        // How uncertain each one is, and how their errors move together.
        let waterVariance = waterSwing * waterSwing, scaleVariance = scaleError * scaleError
        var weightVar = waterVariance + scaleVariance, burnVar = startingBurnError * startingBurnError
        var waterVar = waterVariance
        var weightBurn = 0.0, weightWater = 0.0, burnWater = 0.0

        // Usual intake lately, compared with the first two weeks.
        let startingIntake = average(start.map { Double($0.intake!) })
        var usualIntake = startingIntake, foodDays = 0

        for (index, item) in days.enumerated() {
            defer {
                if item.measured != nil, let intake = item.intake {
                    foodDays += 1
                    if foodDays > 14 { usualIntake += (Double(intake) - usualIntake) / adaptationDays }
                }
            }
            guard index >= first else { continue }
            if item.isWeightShift { weightVar += weightShiftSize * weightShiftSize }
            if let pounds = item.pounds {
                let w = weightVar + weightWater, b = weightBurn + burnWater, u = weightWater + waterVar
                let total = w + u + scaleVariance
                // One strange weigh-in can only count for so much.
                let limit = 3 * total.squareRoot()
                let surprise = min(max(pounds - weight - water, -limit), limit)
                weight += w / total * surprise
                burn += b / total * surprise
                water += u / total * surprise
                weightVar -= w * w / total
                burnVar -= b * b / total
                waterVar -= u * u / total
                weightBurn -= w * b / total
                weightWater -= w * u / total
                burnWater -= b * u / total
            }

            let caloriesPerPound = caloriesPerPound(at: weight, body: body)
            if let measured = item.measured, let intake = item.intake {
                let adapted = adaptation * (usualIntake - startingIntake)
                weight += (Double(intake) - counted(measured) - item.digestion - burn - adapted) / caloriesPerPound
                weightVar += burnVar / (caloriesPerPound * caloriesPerPound) - 2 * weightBurn / caloriesPerPound
                weightWater = (weightWater - burnWater / caloriesPerPound) * waterCarryover
                weightBurn -= burnVar / caloriesPerPound
            } else {
                let unknown = unknownFoodError / caloriesPerPound
                weightVar += unknown * unknown
                weightWater *= waterCarryover
            }
            weightVar += trendDrift * trendDrift
            water *= waterCarryover
            burnWater *= waterCarryover
            waterVar = waterVar * waterCarryover * waterCarryover
                + waterVariance * (1 - waterCarryover * waterCarryover)
            burnVar += dailyBurnDrift * dailyBurnDrift
        }

        let recent = known.suffix(recentDays)
        let base = burn + average(recent.map(\.digestion)) + adaptation * (usualIntake - startingIntake)
        let averageMeasured = average(recent.map { counted($0.measured!) })
        return Estimate(
            day: day,
            base: Int(base.rounded()),
            averageBurn: Int((averageMeasured + base).rounded()),
            margin: Int((1.645 * marginScale * burnVar.squareRoot()).rounded()),
            averageMeasured: Int(averageMeasured.rounded()),
            foodDays: known.count,
            weighIns: weighIns
        )
    }

    private static func counted(_ measured: (resting: Int, activity: Int)) -> Double {
        Double(measured.resting) + activityShare * Double(measured.activity)
    }

    private static func average(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }
}
