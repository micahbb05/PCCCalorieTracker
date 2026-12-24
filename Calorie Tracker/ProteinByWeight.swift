import Foundation

/// A protein goal set in grams per pound, which moves with body weight.
/// The goal it gives is saved like any other, so widgets, the Watch and past days read it the usual way.
nonisolated enum ProteinByWeight {
    /// Thousandths of a gram per pound, fine enough that turning this on keeps the goal as it was. Zero for a fixed goal.
    static let key = "proteinPerPoundThousandths"
    static let nutrientKey = "g_protein"
    static let range = 100...2500

    static func rate(goal: Int, pounds: Double) -> Int {
        guard pounds > 0 else { return range.lowerBound }
        return clamped((Double(goal) / pounds * 1000).rounded())
    }

    static func rate(gramsPerPound: Double) -> Int { clamped((gramsPerPound * 1000).rounded()) }

    static func goal(rate: Int, pounds: Double, in goals: ClosedRange<Int>) -> Int {
        min(max(Int(exact(rate, pounds).rounded()), goals.lowerBound), goals.upperBound)
    }

    /// The goal after a weigh-in. It stays put until weight has clearly moved it, so it doesn't flip
    /// between two numbers from day to day.
    static func goal(_ current: Int, following pounds: Double, rate: Int, in goals: ClosedRange<Int>) -> Int {
        let new = goal(rate: rate, pounds: pounds, in: goals)
        let isAtEdge = new == goals.lowerBound || new == goals.upperBound
        return !isAtEdge && abs(exact(rate, pounds) - Double(current)) < 0.75 ? current : new
    }

    static func text(_ rate: Int) -> String {
        "\((Double(rate) / 1000).formatted(.number.precision(.fractionLength(0...2)))) g per pound"
    }

    private static func exact(_ rate: Int, _ pounds: Double) -> Double { Double(rate) / 1000 * pounds }
    private static func clamped(_ rate: Double) -> Int { Int(min(max(rate, Double(range.lowerBound)), Double(range.upperBound))) }
}
