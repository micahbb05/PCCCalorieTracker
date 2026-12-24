import SwiftUI

// Used by the widgets on both devices and by the watch app.

/// The gauge's number, caption and arc, by the same rules as the app's Today screen
/// (`calorieHeroDisplay` and `CanopyArcSplit`).
struct GaugeReading: Equatable {
    enum Tone { case goal, slightlyOver, wellOver }

    struct Segment: Equatable {
        let tone: Tone
        /// 0…1 of the arc.
        let start: Double
        let end: Double
    }

    let value: Int
    let caption: String
    /// Where each color stops, 0…1 of the arc.
    private let stops: [(tone: Tone, end: Double)]

    static func == (lhs: GaugeReading, rhs: GaugeReading) -> Bool {
        lhs.value == rhs.value && lhs.caption == rhs.caption && lhs.segments(gap: 0) == rhs.segments(gap: 0)
    }

    init(eaten: Int, goal: Int, burned: Int, goalType: String) {
        let goal = max(goal, 1)
        let isDeficit = goalType == "deficit"
        guard eaten > goal else {
            value = goal - eaten
            caption = "left"
            stops = eaten > 0 ? [(.goal, Double(eaten) / Double(goal))] : []
            return
        }

        // The goal is above burned on a day saved up for.
        if !isDeficit || goal > burned {
            value = eaten - goal
            caption = "over goal"
        } else if eaten <= burned {
            value = burned - eaten
            caption = "until burned"
        } else {
            value = eaten - burned
            caption = "over burned"
        }

        // Past the goal, the full arc is everything eaten.
        let slightLimit = isDeficit ? max(burned, goal) : max(burned, goal + 75)
        var stops: [(tone: Tone, end: Double)] = [(.goal, Double(goal) / Double(eaten))]
        if eaten <= slightLimit {
            stops.append((.slightlyOver, 1))
        } else {
            if slightLimit > goal { stops.append((.slightlyOver, Double(slightLimit) / Double(eaten))) }
            stops.append((.wellOver, 1))
        }
        self.stops = stops
    }

    /// The arc's segments with `gap` left between them. Later colors always keep room to show,
    /// however few calories they stand for.
    func segments(gap: Double) -> [Segment] {
        var result: [Segment] = []
        var start = 0.0
        for (index, stop) in stops.enumerated() {
            let room = 1 - gap * Double(stops.count - 1 - index)
            let end = max(min(stop.end, room), start + 0.001)
            result.append(Segment(tone: stop.tone, start: min(start, 0.999), end: min(end, 1)))
            start = end + gap
        }
        return result
    }
}

extension GaugeReading.Tone {
    /// The same in light and dark, on navy.
    var color: Color {
        switch self {
        case .goal: Color(red: 156 / 255, green: 192 / 255, blue: 1)
        case .slightlyOver: Color(red: 1, green: 180 / 255, blue: 84 / 255)
        case .wellOver: Color(red: 1, green: 138 / 255, blue: 112 / 255)
        }
    }
}

/// A half circle, filled from left to right.
struct GaugeArc: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addArc(
                center: CGPoint(x: rect.midX, y: rect.maxY),
                radius: min(rect.width / 2, rect.height),
                startAngle: .degrees(180),
                endAngle: .degrees(0),
                clockwise: false
            )
        }
    }
}
