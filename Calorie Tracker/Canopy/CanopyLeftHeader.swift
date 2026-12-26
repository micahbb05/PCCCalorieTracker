import SwiftUI

/// Protein eaten today and the goal for it.
struct CanopyProteinToday: Equatable {
    let eaten: Int
    let goal: Int
}

/// What is left of the day's calories, beside what is left of its protein when that is tracked.
struct CanopyLeftHeader: View {
    /// Without what is planned. Below zero when over the goal, and nil while the goal is loading.
    let caloriesLeftNow: Int?
    let caloriesEaten: Int
    let calorieGoal: Int
    let caloriesBurned: Int
    let goalType: ContentView.GoalType
    let protein: CanopyProteinToday?
    let picked: [CanopyPortion]
    let draft: CanopyAmountDraft
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.canopyPad) private var pad

    private var planned: [CanopyPortion] { draft.applied(to: picked) }
    private var caloriesLeft: Int? { caloriesLeftNow.map { $0 - plannedCalories } }
    private var plannedCalories: Int { planned.reduce(0) { $0 + $1.calories } }
    private var plannedProtein: Int { planned.reduce(0) { $0 + ($1.nutrients["g_protein"] ?? 0) } }

    var body: some View {
        // One under the other in the panel beside the foods.
        let layout = pad?.isWide == true ? AnyLayout(VStackLayout(spacing: 30)) : AnyLayout(HStackLayout(alignment: .top, spacing: 20))
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 18) { columns }.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                layout { columns }
            }
        }
        .animation(.snappy, value: plannedCalories)
        .animation(.snappy, value: plannedProtein)
    }

    @ViewBuilder
    private var columns: some View {
        column(
            caloriesLeft.map { abs($0).formatted() } ?? "--",
            protein == nil ? (isOver ? "over" : "left") : (isOver ? "cal over" : "cal left")
        ) {
            CanopyGoalBar(
                eaten: caloriesEaten,
                planned: plannedCalories,
                goal: calorieGoal,
                split: CanopyArcSplit(
                    eaten: caloriesEaten + plannedCalories,
                    goal: caloriesLeft == nil ? nil : calorieGoal,
                    burned: caloriesBurned,
                    goalType: goalType
                )
            )
        }
        .accessibilityLabel(caloriesLeft.map { "\(abs($0).formatted()) calories \($0 < 0 ? "over goal" : "left")" } ?? "Calories left unknown")
        // Today still shows protein. Here it would push the foods off the screen.
        if let protein, !typeSize.isAccessibilitySize {
            let left = protein.goal - protein.eaten - plannedProtein
            column(left > 0 ? "\(left.formatted()) g" : "Reached", left > 0 ? "protein left" : "protein") {
                CanopyBar(
                    progress: Double(protein.eaten) / Double(max(protein.goal, 1)),
                    planned: Double(plannedProtein) / Double(max(protein.goal, 1)),
                    color: Canopy.protein,
                    track: Canopy.headTrack,
                    height: 8
                )
            }
            .accessibilityLabel(left > 0 ? "\(left) grams of protein left" : "Protein goal reached")
        }
    }

    private var isOver: Bool { (caloriesLeft ?? 0) < 0 }

    private func column(_ number: String, _ words: String, @ViewBuilder bar: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
                // Holds the full height and baseline, so both sides stay level when one shrinks.
                Text("0").font(.system(.largeTitle, weight: .semibold)).hidden()
                // One text, so both parts shrink together when space is short.
                Text("\(Text(number).font(.system(.largeTitle, weight: .semibold)).foregroundStyle(.white)) \(words)")
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(Canopy.headSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    // Only a lack of width may shrink it, never the height.
                    .fixedSize(horizontal: false, vertical: true)
            }
            bar()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
    }
}
