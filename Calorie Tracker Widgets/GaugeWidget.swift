#if !os(watchOS)
import SwiftUI
import WidgetKit

/// The Canopy Today header as a widget: small shows calories, medium adds the tracked nutrients.
struct CalorieTrackerGaugeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CalorieTrackerGaugeWidget", provider: CalorieWidgetProvider()) { entry in
            GaugeWidgetView(snapshot: entry.snapshot)
                .redacted(reason: entry.hasData ? [] : .placeholder)
                .containerBackground(GaugePalette.head, for: .widget)
        }
        .configurationDisplayName("Gauge")
        .description("The Today gauge, with your nutrients in the medium size.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

/// Matches `Canopy` in the app, which this target can't see.
private enum GaugePalette {
    static let head = Color(uiColor: UIColor {
        $0.userInterfaceStyle == .dark ? UIColor(hex: 0x1B2747) : UIColor(hex: 0x1A2B58)
    })
    static let secondary = Color(uiColor: UIColor {
        $0.userInterfaceStyle == .dark ? UIColor(hex: 0xA9B7DA) : UIColor(hex: 0xB9C6E6)
    })
    static let track = Color.white.opacity(0.16)
    static let arc = Color(uiColor: UIColor(hex: 0x9CC0FF))
    static let slightlyOver = Color(uiColor: UIColor(hex: 0xFFB454))
    static let wellOver = Color(uiColor: UIColor(hex: 0xFF8A70))

    static func nutrient(_ key: String) -> Color {
        switch key {
        case "g_protein": return arc
        case "g_carbs": return Color(uiColor: UIColor(hex: 0xF6CB80))
        case "g_fat": return Color(uiColor: UIColor(hex: 0xF3A6B4))
        default: return Color(uiColor: UIColor(hex: 0xA8DCC4))
        }
    }
}

private extension UIColor {
    nonisolated convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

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

        if !isDeficit {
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

struct GaugeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetCalorieSnapshot

    var body: some View {
        GaugeWidgetContent(snapshot: snapshot, isMedium: family == .systemMedium)
    }
}

struct GaugeWidgetContent: View {
    let snapshot: WidgetCalorieSnapshot
    let isMedium: Bool

    var body: some View {
        GeometryReader { proxy in
            // Drawn for the 170-point widget and scaled to the others.
            let scale = min(proxy.size.height / 170, proxy.size.width / (isMedium ? 364 : 170))
            let nutrients = isMedium ? Array(snapshot.trackedNutrients.prefix(3)) : []
            HStack(spacing: 24 * scale) {
                WidgetGauge(snapshot: snapshot, radius: (isMedium ? 72 : 64) * scale, scale: scale)
                if !nutrients.isEmpty {
                    VStack(spacing: 15 * scale) {
                        ForEach(nutrients) { WidgetNutrientBar(nutrient: $0, scale: scale) }
                    }
                }
            }
            .padding(.horizontal, isMedium ? 20 * scale : 0)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

private struct WidgetGauge: View {
    let snapshot: WidgetCalorieSnapshot
    let radius: CGFloat
    let scale: CGFloat

    var body: some View {
        let reading = GaugeReading(
            eaten: snapshot.consumedCalories,
            goal: snapshot.goalCalories,
            burned: snapshot.burnedCalories,
            goalType: snapshot.goalTypeRaw
        )
        let line = 10.5 * scale
        // Each round cap reaches half a line past its end, so leave a line's width plus a sliver.
        let gap = Double((line + 2.5 * scale) / (.pi * radius))

        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                ZStack {
                    WidgetArc().stroke(GaugePalette.track, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    ForEach(reading.segments(gap: gap), id: \.tone) { segment in
                        WidgetArc()
                            .trim(from: segment.start, to: segment.end)
                            .stroke(color(segment.tone), style: StrokeStyle(lineWidth: line, lineCap: .round))
                    }
                    .widgetAccentable()
                }
                .frame(width: radius * 2, height: radius)

                Text(reading.value.formatted())
                    .font(.system(size: radius * 0.6, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: radius * 1.5)
            }
            Text(reading.caption)
                .font(.system(size: 14 * scale))
                .foregroundStyle(GaugePalette.secondary)
                .padding(.top, -2 * scale)
            Text("\(snapshot.consumedCalories.formatted()) of \(snapshot.goalCalories.formatted())")
                .font(.system(size: 12 * scale))
                .monospacedDigit()
                .foregroundStyle(GaugePalette.secondary)
                .padding(.top, 3 * scale)
        }
        .lineLimit(1)
        .fixedSize()
        .padding(line / 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(reading.value.formatted()) calories \(reading.caption)")
        .accessibilityValue("\(snapshot.consumedCalories.formatted()) of \(snapshot.goalCalories.formatted()) eaten")
    }

    private func color(_ tone: GaugeReading.Tone) -> Color {
        switch tone {
        case .goal: return GaugePalette.arc
        case .slightlyOver: return GaugePalette.slightlyOver
        case .wellOver: return GaugePalette.wellOver
        }
    }
}

/// A half circle, filled from left to right.
private struct WidgetArc: Shape {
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

private struct WidgetNutrientBar: View {
    let nutrient: WidgetCalorieSnapshot.TrackedNutrient
    let scale: CGFloat

    var body: some View {
        VStack(spacing: 5 * scale) {
            // Milligram goals can be too long to sit beside the name; the bar still shows them.
            ViewThatFits(in: .horizontal) {
                row(" / \(nutrient.goal.formatted()) \(nutrient.unit)")
                row(" \(nutrient.unit)")
            }
            .font(.system(size: 13 * scale))
            .foregroundStyle(GaugePalette.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(GaugePalette.track)
                    Capsule()
                        .fill(GaugePalette.nutrient(nutrient.key))
                        .frame(width: proxy.size.width * min(max(nutrient.progress, 0), 1))
                        .widgetAccentable()
                }
            }
            .frame(height: 5 * scale)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(nutrient.name)
        .accessibilityValue("\(nutrient.total) of \(nutrient.goal) \(nutrient.unit)")
    }

    private func row(_ suffix: String) -> some View {
        HStack(spacing: 6 * scale) {
            Text(nutrient.name)
            Spacer(minLength: 0)
            Text("\(Text(nutrient.total.formatted()).foregroundStyle(.white).fontWeight(.semibold))\(suffix)")
                .monospacedDigit()
                .layoutPriority(1)
        }
    }
}
#endif
