import Foundation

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

        func moved(to base: Int) -> Estimate {
            Estimate(
                day: day, base: base, averageBurn: averageMeasured + base, margin: margin,
                averageMeasured: averageMeasured, foodDays: foodDays, weighIns: weighIns
            )
        }
    }

    /// About 72% of the calories from extra activity show up in total burn, since the body saves some elsewhere.
    static let activityShare = 0.7
    static let caloriesPerPound = 3250.0
    /// What a typical person burns beyond resting, as a share of resting: digestion and everyday movement.
    static let startingRestShare = 0.4
    /// Movement above covers part of what steps and workouts say.
    static let startingActivityShare = 0.5

    private static let recentDays = 28
    private static let dailyBurnDrift = 7.0
    private static let startingBurnError = 250.0
    /// A number weigh-ins have already shaped is held more firmly.
    private static let carriedBurnError = 150.0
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

    /// The estimate for someone whose weight hasn't said anything yet.
    static func startingAdjustment(resting: Int) -> BurnAdjustment {
        BurnAdjustment(base: Int((Double(resting) * startingRestShare).rounded()), activityShare: startingActivityShare)
    }

    /// A number from before Learned, which it goes on from.
    struct Start {
        /// The first day to learn from.
        let index: Int
        let base: Int
    }

    /// `days` are consecutive, oldest first, ending the day before `day`. Nil without any food and weight to learn from.
    static func estimate(for day: String, from days: [Day], startingAt carried: Start? = nil) -> Estimate? {
        let counts = days[min(carried?.index ?? 0, days.count)...]
        let known = days.filter { $0.measured != nil && $0.intake != nil }
        let weighIns = counts.filter { $0.pounds != nil }.count
        let first = counts.firstIndex { $0.pounds != nil }
        guard !known.isEmpty, first != nil || carried != nil else { return nil }

        var burn = startingBurn(known)
        if let carried {
            let before = days[..<counts.startIndex].filter { $0.measured != nil && $0.intake != nil }.suffix(recentDays)
            burn = Double(carried.base) - average((before.isEmpty ? known.prefix(recentDays) : before).map(\.digestion))
        }
        let learned = learn(
            from: first.map { days[$0...] } ?? [], burn: burn,
            burnError: carried == nil ? startingBurnError : carriedBurnError
        )

        let recent = known.suffix(recentDays)
        let base = learned.burn + average(recent.map(\.digestion))
        let averageMeasured = average(recent.map { counted($0.measured!) })
        return Estimate(
            day: day,
            base: Int(base.rounded()),
            averageBurn: Int((averageMeasured + base).rounded()),
            margin: Int((1.645 * learned.burnVar.squareRoot()).rounded()),
            averageMeasured: Int(averageMeasured.rounded()),
            foodDays: counts.filter { $0.measured != nil && $0.intake != nil }.count,
            weighIns: weighIns
        )
    }

    /// What all the weigh-ins and food together say about weight.
    struct WeightHistory {
        /// Each morning's weight without the water, after that day's weigh-in. Nil before the first one.
        let weights: [Double?]
        /// Pounds each day's food should add, with the burn as it's known now. Nil when food or burn isn't known.
        let changes: [Double?]
    }

    /// `days` are consecutive, oldest first, ending today, which has only a weight. Nil without any food and weight.
    ///
    /// A burn carried over from Weekly is left out: it starts too late to say anything about the days before it.
    static func weightHistory(from days: [Day]) -> WeightHistory? {
        let known = days.filter { $0.measured != nil && $0.intake != nil }
        guard !known.isEmpty, let first = days.firstIndex(where: { $0.pounds != nil }) else { return nil }
        let learned = learn(from: days[first...], burn: startingBurn(known), burnError: startingBurnError)
        return WeightHistory(
            weights: Array(repeating: nil, count: first) + learned.weights.map(Optional.some),
            // Today's weigh-in is what these are compared with, so it has no say in them.
            changes: days.map { poundsAdded(on: $0, burn: learned.burnBeforeLast) }
        )
    }

    /// Before any weigh-ins, the best guess is a typical active person's burn.
    private static func startingBurn(_ known: [Day]) -> Double {
        average(known.prefix(14).map {
            Double($0.measured!.resting) * startingRestShare
                + Double($0.measured!.activity) * (startingActivityShare - activityShare) - $0.digestion
        })
    }

    private static func poundsAdded(on day: Day, burn: Double, caloriesPerPound: Double = caloriesPerPound) -> Double? {
        guard let measured = day.measured, let intake = day.intake else { return nil }
        return (Double(intake) - counted(measured) - day.digestion - burn) / caloriesPerPound
    }

    /// Goes through `days`, which start with a weigh-in.
    private static func learn(
        from days: ArraySlice<Day>, burn startingBurn: Double, burnError: Double, body: Body? = nil
    ) -> (burn: Double, burnVar: Double, burnBeforeLast: Double, weights: [Double]) {
        var burn = startingBurn, burnBeforeLast = startingBurn
        var weights: [Double] = []
        weights.reserveCapacity(days.count)
        var weight = days.first?.pounds ?? 0, water = 0.0
        // How uncertain each one is, and how their errors move together.
        let waterVariance = waterSwing * waterSwing, scaleVariance = scaleError * scaleError
        var weightVar = waterVariance + scaleVariance, burnVar = burnError * burnError
        var waterVar = waterVariance
        var weightBurn = 0.0, weightWater = 0.0, burnWater = 0.0

        for item in days {
            burnBeforeLast = burn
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

            weights.append(weight)

            let caloriesPerPound = caloriesPerPound(at: weight, body: body)
            if let change = poundsAdded(on: item, burn: burn, caloriesPerPound: caloriesPerPound) {
                weight += change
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

        return (burn, burnVar, burnBeforeLast, weights)
    }

    // MARK: - The same goal every day

    /// What body fat is estimated from. Without it, a pound counts as `caloriesPerPound`.
    struct Body {
        var heightInches: Double
        var age: Int
        var isMale: Bool
    }

    struct Steady: Equatable {
        /// Calories burned on an average day, give or take `margin`.
        let averageBurn: Int
        let margin: Int
        /// Weight without the water.
        let pounds: Double
        let foodDays: Int
        let weighIns: Int
    }

    /// Burn follows food: this share of a change in usual intake shows up in burn. About 14% is the body adapting;
    /// the rest covers food that goes unlogged, which grows with how much is eaten.
    private static let adaptation = 0.2
    private static let adaptationDays = 14.0
    /// How far to trust the body fat estimate over `caloriesPerPound`.
    private static let bodyFatTrust = 0.75
    private static let steadyBurnError = 300.0
    /// The filter's own margin leaves out what it can't see, such as logging habits changing.
    private static let steadyMarginScale = 1.7

    /// The average burn for a goal that stays the same, from food and weight alone, starting from `level` times resting.
    ///
    /// Activity is left out on purpose. Weight already shows what usual activity adds, and measured activity made
    /// the average no more accurate in testing. See `scripts/learned_burn_lab/README.md`.
    /// `days` are consecutive, oldest first, ending yesterday. Nil without any food and weight to learn from.
    static func steady(from days: [Day], level: Double, body: Body?) -> Steady? {
        var days = days
        for index in days.indices { days[index].measured?.activity = 0 }
        let known = days.filter { $0.measured != nil && $0.intake != nil }
        guard !known.isEmpty, let first = days.firstIndex(where: { $0.pounds != nil }) else { return nil }

        let start = known.prefix(14)
        let burn = average(start.map { Double($0.measured!.resting) * (level - 1) - $0.digestion })
        let recent = known.suffix(recentDays)
        let digestion = average(recent.map(\.digestion))

        // Usual intake lately, compared with the first two weeks.
        let startingIntake = average(start.map { Double($0.intake!) })
        var usualIntake = startingIntake, foodDays = 0
        for index in days.indices {
            guard days[index].measured != nil, let intake = days[index].intake else { continue }
            days[index].digestion += adaptation * (usualIntake - startingIntake)
            foodDays += 1
            if foodDays > 14 { usualIntake += (Double(intake) - usualIntake) / adaptationDays }
        }

        let learned = learn(from: days[first...], burn: burn, burnError: steadyBurnError, body: body)
        let total = average(recent.map { Double($0.measured!.resting) }) + learned.burn + digestion
            + adaptation * (usualIntake - startingIntake)
        return Steady(
            averageBurn: Int(total.rounded()),
            margin: Int((1.645 * steadyMarginScale * learned.burnVar.squareRoot()).rounded()),
            pounds: learned.weights.last ?? days[first].pounds!,
            foodDays: known.count,
            weighIns: days.filter { $0.pounds != nil }.count
        )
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

    private static func counted(_ measured: (resting: Int, activity: Int)) -> Double {
        Double(measured.resting) + activityShare * Double(measured.activity)
    }

    private static func average(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }
}
