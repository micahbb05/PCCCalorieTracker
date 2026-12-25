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

    static func nutrient(_ key: String) -> Color {
        switch key {
        case "g_protein": return GaugeReading.Tone.goal.color
        case "g_carbs": return Color(uiColor: UIColor(hex: 0xF6CB80))
        case "g_net_carbs": return Color(uiColor: UIColor(hex: 0xE4E08A))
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
                    GaugeArc().stroke(GaugePalette.track, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    ForEach(reading.segments(gap: gap), id: \.tone) { segment in
                        GaugeArc()
                            .trim(from: segment.start, to: segment.end)
                            .stroke(segment.tone.color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    }
                    .widgetAccentable()
                }
                .frame(width: radius * 2, height: radius)

                Text(reading.value.formatted())
                    .font(.system(size: radius * 0.46, weight: .semibold))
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
