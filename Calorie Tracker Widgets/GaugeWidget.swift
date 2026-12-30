#if !os(watchOS)
import SwiftUI
import WidgetKit

/// The Canopy Today header as a widget: small shows calories, medium adds the tracked nutrients.
struct CalorieTrackerGaugeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CalorieTrackerGaugeWidget", provider: CalorieWidgetProvider()) { entry in
            GaugeWidgetView(snapshot: entry.snapshot)
                .redacted(reason: entry.hasData ? [] : .placeholder)
                .containerBackground(Canopy.head, for: .widget)
        }
        .configurationDisplayName("Gauge")
        .description("The Today gauge, with your nutrients in the medium size.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

#if APP_UI_canopy
/// Canopy's widgets keep the original ones' kinds, so a widget already on someone's Home Screen
/// changes to the new look instead of going blank.
struct CanopyCaloriesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CalorieWidgetData.kind, provider: CalorieWidgetProvider()) { entry in
            CanopyCaloriesWidgetView(entry: entry)
                .redacted(reason: entry.hasData ? [] : .placeholder)
        }
        .configurationDisplayName("Calories")
        .description("See the calories you have left today.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct CanopyNutrientsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CalorieWidgetData.dashboardKind, provider: CalorieWidgetProvider()) { entry in
            GaugeWidgetView(snapshot: entry.snapshot)
                .redacted(reason: entry.hasData ? [] : .placeholder)
                .containerBackground(Canopy.head, for: .widget)
        }
        .configurationDisplayName("Calories and nutrients")
        .description("See the calories you have left today, with your nutrients.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

/// The gauge on the Home Screen, and the Watch's version of it on the Lock Screen.
private struct CanopyCaloriesWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CalorieWidgetEntry

    var body: some View {
        if family == .systemSmall {
            GaugeWidgetView(snapshot: entry.snapshot)
                .containerBackground(Canopy.head, for: .widget)
        } else {
            GaugeComplication(snapshot: entry.snapshot, family: family)
                .containerBackground(.clear, for: .widget)
        }
    }
}
#endif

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
        // Without a goal there is nothing to be left or over, so the arc stays empty.
        let isKnown = snapshot.isGoalKnown
        let caption = isKnown ? reading.caption : "left"
        let line = 10.5 * scale
        // Each round cap reaches half a line past its end, so leave a line's width plus a sliver.
        let gap = Double((line + 2.5 * scale) / (.pi * radius))

        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                ZStack {
                    GaugeArc().stroke(Canopy.headTrack, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    ForEach(isKnown ? reading.segments(gap: gap) : [], id: \.tone) { segment in
                        GaugeArc()
                            .trim(from: segment.start, to: segment.end)
                            .stroke(segment.tone.color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    }
                    .widgetAccentable()
                }
                .frame(width: radius * 2, height: radius)

                Text(isKnown ? reading.value.formatted() : "—")
                    .font(.system(size: radius * 0.46, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: radius * 1.5)
            }
            Text(caption)
                .font(.system(size: 14 * scale))
                .foregroundStyle(Canopy.headSecondary)
                .padding(.top, -2 * scale)
            Text("\(snapshot.consumedCalories.formatted()) of \(snapshot.goalText)")
                .font(.system(size: 12 * scale))
                .monospacedDigit()
                .foregroundStyle(Canopy.headSecondary)
                .padding(.top, 3 * scale)
        }
        .lineLimit(1)
        .fixedSize()
        .padding(line / 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isKnown ? "\(reading.value.formatted()) calories \(caption)" : "Waiting for today's goal from your primary device")
        .accessibilityValue(isKnown ? "\(snapshot.consumedCalories.formatted()) of \(snapshot.goalText) eaten" : "\(snapshot.consumedCalories.formatted()) eaten")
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
            .foregroundStyle(Canopy.headSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Canopy.headTrack)
                    Capsule()
                        .fill(Canopy.nutrient(nutrient.key))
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
