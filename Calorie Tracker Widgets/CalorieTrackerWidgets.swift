import WidgetKit
import SwiftUI
#if os(iOS)
import ActivityKit
#endif

struct WidgetCalorieSnapshot: Codable, Equatable {
    struct TrackedNutrient: Codable, Equatable, Identifiable {
        let key: String
        let name: String
        let unit: String
        let total: Int
        let goal: Int
        let progress: Double

        var id: String { key }
    }

    let updatedAt: Date
    let consumedCalories: Int
    let goalCalories: Int
    let burnedCalories: Int
    let caloriesLeft: Int
    let progress: Double
    let goalTypeRaw: String
    let selectedAppIconChoiceRaw: String
    let trackedNutrients: [TrackedNutrient]
    let nextDayGoalCalories: Int?
    let nextDayBurnedCalories: Int?
    /// False on a secondary device until its primary has sent today's goal; the goal above is then only a stand-in.
    let isGoalKnown: Bool
    /// True on a secondary device, which can't work out a new day's goal itself.
    let followsPrimaryDevice: Bool

    private enum CodingKeys: String, CodingKey {
        case updatedAt
        case consumedCalories
        case goalCalories
        case burnedCalories
        case caloriesLeft
        case progress
        case goalTypeRaw
        case selectedAppIconChoiceRaw
        case trackedNutrients
        case nextDayGoalCalories
        case nextDayBurnedCalories
        case isGoalKnown
        case followsPrimaryDevice
    }

    init(
        updatedAt: Date,
        consumedCalories: Int,
        goalCalories: Int,
        burnedCalories: Int,
        caloriesLeft: Int,
        progress: Double,
        goalTypeRaw: String,
        selectedAppIconChoiceRaw: String,
        trackedNutrients: [TrackedNutrient],
        nextDayGoalCalories: Int? = nil,
        nextDayBurnedCalories: Int? = nil,
        isGoalKnown: Bool = true,
        followsPrimaryDevice: Bool = false
    ) {
        self.updatedAt = updatedAt
        self.consumedCalories = consumedCalories
        self.goalCalories = goalCalories
        self.burnedCalories = burnedCalories
        self.caloriesLeft = caloriesLeft
        self.progress = progress
        self.goalTypeRaw = goalTypeRaw
        self.selectedAppIconChoiceRaw = selectedAppIconChoiceRaw
        self.trackedNutrients = trackedNutrients
        self.nextDayGoalCalories = nextDayGoalCalories
        self.nextDayBurnedCalories = nextDayBurnedCalories
        self.isGoalKnown = isGoalKnown
        self.followsPrimaryDevice = followsPrimaryDevice
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        consumedCalories = try container.decode(Int.self, forKey: .consumedCalories)
        goalCalories = try container.decode(Int.self, forKey: .goalCalories)
        burnedCalories = try container.decode(Int.self, forKey: .burnedCalories)
        caloriesLeft = try container.decode(Int.self, forKey: .caloriesLeft)
        progress = try container.decode(Double.self, forKey: .progress)
        goalTypeRaw = try container.decodeIfPresent(String.self, forKey: .goalTypeRaw)
            ?? Self.inferredGoalTypeRaw(goalCalories: goalCalories, burnedCalories: burnedCalories)
        selectedAppIconChoiceRaw = try container.decodeIfPresent(String.self, forKey: .selectedAppIconChoiceRaw) ?? "standard"
        trackedNutrients = try container.decodeIfPresent([TrackedNutrient].self, forKey: .trackedNutrients) ?? []
        nextDayGoalCalories = try container.decodeIfPresent(Int.self, forKey: .nextDayGoalCalories)
        nextDayBurnedCalories = try container.decodeIfPresent(Int.self, forKey: .nextDayBurnedCalories)
        isGoalKnown = try container.decodeIfPresent(Bool.self, forKey: .isGoalKnown) ?? true
        followsPrimaryDevice = try container.decodeIfPresent(Bool.self, forKey: .followsPrimaryDevice) ?? false
    }

    private static func inferredGoalTypeRaw(goalCalories: Int, burnedCalories: Int) -> String {
        if goalCalories > burnedCalories { return "surplus" }
        if goalCalories == burnedCalories { return "fixed" }
        return "deficit"
    }
}

enum WidgetSnapshotStore {
    static let appGroupID = "group.Micah.Calorie-Tracker"
    private static let snapshotKey = "widget.calorieSnapshot"

    static func load() -> WidgetCalorieSnapshot? {
        guard let data = UserDefaults(suiteName: appGroupID)?.data(forKey: snapshotKey) else { return nil }
        return try? JSONDecoder().decode(WidgetCalorieSnapshot.self, from: data)
    }
}

extension WidgetCalorieSnapshot {
    /// This snapshot as it should read on `date`: unchanged the same day, otherwise a new day with
    /// nothing eaten and the starting goal the app worked out in advance. A secondary device has to wait for its primary.
    func resolved(on date: Date) -> WidgetCalorieSnapshot {
        if Calendar.autoupdatingCurrent.isDate(updatedAt, inSameDayAs: date) { return self }
        let goal = max(nextDayGoalCalories ?? goalCalories, 1)
        return WidgetCalorieSnapshot(
            updatedAt: date,
            consumedCalories: 0,
            goalCalories: goal,
            burnedCalories: max(nextDayBurnedCalories ?? burnedCalories, 0),
            caloriesLeft: goal,
            progress: 0,
            goalTypeRaw: goalTypeRaw,
            selectedAppIconChoiceRaw: selectedAppIconChoiceRaw,
            trackedNutrients: trackedNutrients.map {
                .init(key: $0.key, name: $0.name, unit: $0.unit, total: 0, goal: max($0.goal, 1), progress: 0)
            },
            isGoalKnown: !followsPrimaryDevice,
            followsPrimaryDevice: followsPrimaryDevice
        )
    }
}

enum CalorieWidgetData {
    static let kind = "CalorieTrackerCalorieWidget"
    static let dashboardKind = "CalorieTrackerDashboardWidget"
}

struct CalorieWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetCalorieSnapshot
    /// False when nothing could be read; the numbers are then hidden rather than made up.
    var hasData = true
}

struct CalorieWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> CalorieWidgetEntry {
        CalorieWidgetEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (CalorieWidgetEntry) -> Void) {
        let now = Date()
        if let snapshot = WidgetSnapshotStore.load() {
            completion(CalorieWidgetEntry(date: now, snapshot: snapshot.resolved(on: now)))
        } else {
            // Sample numbers belong only in the widget gallery.
            completion(CalorieWidgetEntry(date: now, snapshot: .placeholder, hasData: context.isPreview))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CalorieWidgetEntry>) -> Void) {
        let now = Date()
        // The app reloads the widget when numbers change; this is only a backstop. Asking more often
        // spends the daily reload budget and makes iOS drop the reloads that matter.
        let refresh = now.addingTimeInterval(30 * 60)
        guard let snapshot = WidgetSnapshotStore.load() else {
            let entry = CalorieWidgetEntry(date: now, snapshot: .placeholder, hasData: false)
            completion(Timeline(entries: [entry], policy: .after(refresh)))
            return
        }

        var entries = [CalorieWidgetEntry(date: now, snapshot: snapshot.resolved(on: now))]
        let calendar = Calendar.autoupdatingCurrent
        if let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) {
            entries.append(CalorieWidgetEntry(date: midnight, snapshot: snapshot.resolved(on: midnight)))
        }
        completion(Timeline(entries: entries, policy: .after(refresh)))
    }
}

extension WidgetCalorieSnapshot {
    static let placeholder = WidgetCalorieSnapshot(
        updatedAt: Date(),
        consumedCalories: 1320,
        goalCalories: 2200,
        burnedCalories: 2480,
        caloriesLeft: 880,
        progress: 1320.0 / 2200.0,
        goalTypeRaw: "deficit",
        selectedAppIconChoiceRaw: "standard",
        trackedNutrients: [
            .init(key: "g_protein", name: "Protein", unit: "g", total: 123, goal: 150, progress: 0.82),
            .init(key: "g_fat", name: "Fat", unit: "g", total: 56, goal: 75, progress: 0.74)
        ]
    )

    var nonNegativeProgress: Double {
        isGoalKnown ? max(progress, 0) : 0
    }

    var caloriesLeftText: String { isGoalKnown ? caloriesLeft.formatted() : "—" }
    var goalText: String { isGoalKnown ? goalCalories.formatted() : "—" }

    var clampedProgress: Double {
        min(nonNegativeProgress, 1)
    }

}

private enum WidgetRingColor {
    private static let green = Color(red: 0.22, green: 0.78, blue: 0.35)
    private static let pink = Color(red: 0.94, green: 0.30, blue: 0.64)

    private static func successColor(for snapshot: WidgetCalorieSnapshot) -> Color {
        snapshot.selectedAppIconChoiceRaw == "pink" ? pink : green
    }

    static func forSnapshot(_ snapshot: WidgetCalorieSnapshot) -> Color {
        let consumed = max(snapshot.consumedCalories, 0)
        let goal = max(snapshot.goalCalories, 1)
        let burned = max(snapshot.burnedCalories, 1)
        let goalTypeRaw = snapshot.goalTypeRaw

        if goalTypeRaw == "fixed" {
            if consumed <= goal { return successColor(for: snapshot) }
            if consumed < burned { return Color(red: 1.0, green: 0.76, blue: 0.12) }
            return Color(red: 0.95, green: 0.26, blue: 0.21)
        }

        let isSurplus = goalTypeRaw == "surplus" || goal > burned
        if isSurplus {
            if consumed < burned { return Color(red: 1.0, green: 0.76, blue: 0.12) }
            if consumed <= goal { return successColor(for: snapshot) }
            return Color(red: 0.95, green: 0.26, blue: 0.21)
        }
        if consumed > burned { return Color(red: 0.95, green: 0.26, blue: 0.21) }
        if consumed <= goal { return successColor(for: snapshot) }
        return Color(red: 1.0, green: 0.76, blue: 0.12)
    }
}

private struct DashboardLeftRingCore: View {
    let snapshot: WidgetCalorieSnapshot
    let ringColor: Color

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.20), lineWidth: 10)

            Circle()
                .trim(from: 0, to: snapshot.clampedProgress)
                .stroke(
                    ringColor,
                    style: StrokeStyle(lineWidth: 10, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            VStack(spacing: 0) {
                Text(snapshot.caloriesLeftText)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(.white)
                Text("Left")
                    .font(.system(size: 8, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.72))
            }
        }
    }
}

struct CalorieWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CalorieWidgetEntry

    var body: some View {
        widgetContent
            .containerBackground(for: .widget) {
                #if os(watchOS)
                Color.clear
                #else
                switch family {
                case .systemSmall:
                    cardBackground(size: CGSize(width: 170, height: 170), family: .systemSmall)
                case .systemMedium:
                    cardBackground(size: CGSize(width: 360, height: 170), family: .systemMedium)
                default:
                    Color.clear
                }
                #endif
            }
    }

    @ViewBuilder
    private var widgetContent: some View {
        #if os(watchOS)
        GaugeComplication(snapshot: entry.snapshot, family: family)
        #else
        switch family {
        case .systemSmall:
            smallWidget
        case .accessoryCircular:
            accessoryCircularWidget
        case .accessoryRectangular:
            accessoryRectangularWidget
        case .accessoryInline:
            accessoryInlineWidget
        default:
            mediumWidget
        }
        #endif
    }

    private var barColor: Color {
        WidgetRingColor.forSnapshot(entry.snapshot)
    }

    #if !os(watchOS)
    private func cardBackground(size: CGSize, family: WidgetFamily) -> some View {
        if family == .systemSmall {
            return AnyView(
                Color.black
            )
        }

        let orbSize: CGFloat = family == .systemSmall ? min(size.width, size.height) * 0.92 : max(size.height * 1.35, 180)
        let orbOffsetX: CGFloat = family == .systemSmall ? size.width * 0.20 : size.width * 0.18
        let orbOffsetY: CGFloat = family == .systemSmall ? -size.height * 0.13 : -size.height * 0.14
        return AnyView(
            ZStack(alignment: .topTrailing) {
                LinearGradient(
                    colors: [
                        Color(red: 0.02, green: 0.07, blue: 0.23),
                        Color(red: 0.03, green: 0.09, blue: 0.25)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                Circle()
                    .fill(Color(red: 0.20, green: 0.23, blue: 0.48).opacity(0.28))
                    .frame(width: orbSize, height: orbSize)
                    .offset(x: orbOffsetX, y: orbOffsetY)
            }
        )
    }
    #endif

    #if !os(watchOS)
    private var smallWidget: some View {
        DashboardLeftRingCore(snapshot: entry.snapshot, ringColor: barColor)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(width: 112, height: 112)
    }

    private var mediumWidget: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let scale = max(0.62, min(size.height / 248, size.width / 360))

            VStack(alignment: .leading, spacing: 18 * scale) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2 * scale) {
                        Text(entry.snapshot.caloriesLeftText)
                            .font(.system(size: 56 * scale, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                            .foregroundStyle(.white)
                        Text("Calories Left")
                            .font(.system(size: 20 * scale, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.white.opacity(0.70))
                    }

                    Spacer()

                    Image(systemName: "flame")
                        .font(.system(size: 34 * scale, weight: .regular))
                        .foregroundStyle(Color.orange)
                        .padding(.top, 10 * scale)
                }

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.10))
                    GeometryReader { barProxy in
                        Capsule()
                            .fill(barColor)
                            .frame(width: max(barProxy.size.width * entry.snapshot.clampedProgress, entry.snapshot.clampedProgress > 0 ? 8 : 0))
                    }
                }
                .frame(height: 20 * scale)

                HStack {
                    Text("Consumed: \(entry.snapshot.consumedCalories)")
                        .font(.system(size: 18 * scale, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .foregroundStyle(Color.white.opacity(0.72))
                    Spacer(minLength: 8 * scale)
                    Text("Goal: \(entry.snapshot.goalText)")
                        .font(.system(size: 18 * scale, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .foregroundStyle(Color.white.opacity(0.72))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(24 * scale)
        }
    }
    #endif

    private var accessoryCircularWidget: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.20), lineWidth: 6)

            Circle()
                .trim(from: 0, to: entry.snapshot.clampedProgress)
                .stroke(
                    barColor,
                    style: StrokeStyle(lineWidth: 6, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            Text(entry.snapshot.isGoalKnown ? "\(Int((entry.snapshot.clampedProgress * 100).rounded()))%" : "—")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .allowsTightening(true)
        }
        .padding(4)
    }

    private var accessoryRectangularWidget: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Calories Left")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .foregroundStyle(.secondary)

            Text(entry.snapshot.caloriesLeftText)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            ProgressView(value: entry.snapshot.clampedProgress)
                .tint(barColor)
                .scaleEffect(x: 1, y: 1.18, anchor: .center)
        }
        .frame(maxHeight: .infinity, alignment: .center)
        .padding(.vertical, 1)
    }

    private var accessoryInlineWidget: some View {
        Text("Left \(entry.snapshot.caloriesLeftText) • Goal \(entry.snapshot.goalText)")
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
    }
}

#if os(watchOS) || APP_UI_canopy
/// The app's gauge on a watch face or the Lock Screen, with the same number and colors.
struct GaugeComplication: View {
    let snapshot: WidgetCalorieSnapshot
    let family: WidgetFamily
    /// The Lock Screen's circle is larger than a watch face's.
    #if os(watchOS)
    private let circleScale: CGFloat = 1
    #else
    private let circleScale: CGFloat = 1.4
    #endif

    private var reading: GaugeReading {
        GaugeReading(
            eaten: snapshot.consumedCalories, goal: snapshot.goalCalories,
            burned: snapshot.burnedCalories, goalType: snapshot.goalTypeRaw
        )
    }

    var body: some View {
        switch family {
        case .accessoryCircular:
            VStack(spacing: 0) {
                arc(radius: 19 * circleScale, line: 5 * circleScale)
                    .overlay(alignment: .bottom) {
                        Text(reading.value.formatted())
                            .font(.system(size: 13 * circleScale, weight: .semibold))
                            .minimumScaleFactor(0.6)
                            .frame(width: 29 * circleScale)
                            .offset(y: 5 * circleScale)
                    }
                Text(reading.caption.split(separator: " ").first.map(String.init) ?? "")
                    .font(.system(size: 9 * circleScale, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 5 * circleScale)
            }
            .monospacedDigit()
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(reading.value.formatted()) calories \(reading.caption)")
        case .accessoryInline:
            Text("\(reading.value.formatted()) cal \(reading.caption)")
        default:
            HStack(spacing: 12) {
                arc(radius: 30, line: 7)
                VStack(alignment: .leading, spacing: 0) {
                    Text(reading.value.formatted())
                        .font(.system(size: 24, weight: .semibold))
                    Text(reading.caption)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            #if !os(watchOS)
            // The Lock Screen cuts off anything past its edge, such as the arc's round end.
            .padding(.leading, 4)
            #endif
            .frame(maxHeight: .infinity)
            .accessibilityElement(children: .combine)
        }
    }

    private func arc(radius: CGFloat, line: CGFloat) -> some View {
        ZStack {
            GaugeArc().stroke(.white.opacity(0.2), style: StrokeStyle(lineWidth: line, lineCap: .round))
            ForEach(reading.segments(gap: Double((line + 1.5) / (.pi * radius))), id: \.tone) { segment in
                GaugeArc()
                    .trim(from: segment.start, to: segment.end)
                    .stroke(segment.tone.color, style: StrokeStyle(lineWidth: line, lineCap: .round))
            }
            .widgetAccentable()
        }
        .frame(width: radius * 2, height: radius)
    }
}
#endif

private enum WidgetDeepLink {
    static let pccMenu = URL(string: "calorietracker://open?dest=pcc-menu")!
    static let barcode = URL(string: "calorietracker://open?dest=barcode")!
    static let aiMode = URL(string: "calorietracker://open?dest=ai")!
}

#if os(iOS)
struct SmartLogLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SmartLogLiveActivityAttributes.self) { context in
            SmartLogLiveActivityLockScreenView(state: context.state)
                .activityBackgroundTint(Color(red: 0.08, green: 0.08, blue: 0.09))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(WidgetDeepLink.aiMode)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    SmartLogLiveActivityAIMark(size: 24)
                }

                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Smart Log")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(context.state.isLoading ? context.state.phaseTitle : context.state.compactStatusTitle)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    SmartLogLiveActivityStatusBadge(state: context.state, showsText: true)
                }
            } compactLeading: {
                SmartLogLiveActivityAIMark(size: 18)
            } compactTrailing: {
                SmartLogLiveActivityStatusGlyph(state: context.state)
            } minimal: {
                SmartLogLiveActivityStatusGlyph(state: context.state)
            }
            .widgetURL(WidgetDeepLink.aiMode)
        }
    }
}

private struct SmartLogLiveActivityLockScreenView: View {
    let state: SmartLogLiveActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 11) {
            SmartLogLiveActivityAIMark(size: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text("Smart Log")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(state.detailText)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 8)

            SmartLogLiveActivityStatusBadge(state: state, showsText: true)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
    }
}

private struct SmartLogLiveActivityAIMark: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.white.opacity(0.12))
            Image(systemName: "sparkles")
                .font(.system(size: size * 0.46, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

private struct SmartLogLiveActivityStatusBadge: View {
    let state: SmartLogLiveActivityAttributes.ContentState
    let showsText: Bool

    var body: some View {
        HStack(spacing: 5) {
            SmartLogLiveActivityStatusGlyph(state: state)

            if showsText {
                Text(state.compactStatusTitle)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(state.statusColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .padding(.horizontal, showsText ? 8 : 0)
        .padding(.vertical, showsText ? 5 : 0)
        .background {
            if showsText {
                Capsule()
                    .fill(state.statusColor.opacity(0.13))
            }
        }
    }
}

private struct SmartLogLiveActivityStatusGlyph: View {
    let state: SmartLogLiveActivityAttributes.ContentState

    var body: some View {
        Group {
            switch state.status {
            case .loading:
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(state.statusColor)
                    .controlSize(.mini)
            case .ready:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(state.statusColor)
            case .failed:
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(state.statusColor)
            }
        }
        .frame(width: 18, height: 18)
    }
}

private extension SmartLogLiveActivityAttributes.ContentState {
    var isLoading: Bool {
        status == .loading
    }

    var compactStatusTitle: String {
        switch status {
        case .loading: return "Loading"
        case .ready: return "Ready"
        case .failed: return "Failed"
        }
    }

    var detailText: String {
        if isLoading {
            if let detail, !detail.isEmpty {
                return detail
            }
            return phaseTitle
        }
        if let detail, !detail.isEmpty {
            return detail
        }
        return "Tap to open Smart Log"
    }

    var statusColor: Color {
        switch status {
        case .loading: return Color(red: 0.98, green: 0.78, blue: 0.35)
        case .ready: return Color(red: 0.34, green: 0.92, blue: 0.58)
        case .failed: return Color(red: 1.0, green: 0.42, blue: 0.40)
        }
    }
}
#endif

struct CalorieDashboardWidgetView: View {
    let entry: CalorieWidgetEntry

    private var ringColor: Color {
        WidgetRingColor.forSnapshot(entry.snapshot)
    }

    private var nutrientRows: [WidgetCalorieSnapshot.TrackedNutrient] {
        if entry.snapshot.trackedNutrients.isEmpty {
            return [
                .init(key: "g_protein", name: "Protein", unit: "g", total: 0, goal: 150, progress: 0),
                .init(key: "g_fat", name: "Fat", unit: "g", total: 0, goal: 70, progress: 0)
            ]
        }
        return Array(entry.snapshot.trackedNutrients.prefix(3))
    }

    private var hasThreeNutrients: Bool {
        nutrientRows.count >= 3
    }

    var body: some View {
        HStack(spacing: 14) {
            leftRing
                .frame(width: 112, height: 112)
                .padding(.leading, 4)

            rightNutrients
                .frame(maxWidth: .infinity, alignment: .leading)

            actionButtons
                .frame(width: 46)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .containerBackground(for: .widget) { Color.black }
    }

    private var leftRing: some View {
        DashboardLeftRingCore(snapshot: entry.snapshot, ringColor: ringColor)
    }

    private var rightNutrients: some View {
        VStack(alignment: .leading, spacing: hasThreeNutrients ? 4 : 8) {
            ForEach(nutrientRows) { nutrient in
                VStack(alignment: .leading, spacing: 1) {
                    Text(nutrient.name)
                        .font(.system(size: hasThreeNutrients ? 10 : 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                    Text("\(Int((nutrient.progress * 100).rounded()))% • \(nutrient.total.formatted()) \(nutrient.unit)")
                        .font(.system(size: hasThreeNutrients ? 12 : 13, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
            }
        }
        .padding(.leading, 6)
    }

    private var actionButtons: some View {
        VStack(spacing: 0) {
            actionButton(icon: "fork.knife", url: WidgetDeepLink.pccMenu)
            divider
            actionButton(icon: "barcode.viewfinder", url: WidgetDeepLink.barcode)
            divider
            actionButton(icon: "sparkles", url: WidgetDeepLink.aiMode)
        }
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(0.12))
        )
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(height: 1)
            .padding(.horizontal, 8)
    }

    private func actionButton(icon: String, url: URL) -> some View {
        Link(destination: url) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white.opacity(0.90))
                .frame(maxWidth: .infinity)
                .frame(height: 36)
        }
        .buttonStyle(.plain)
    }
}

struct CalorieTrackerCalorieWidget: Widget {
    let kind: String = CalorieWidgetData.kind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: CalorieWidgetProvider()) { entry in
            CalorieWidgetView(entry: entry)
                .redacted(reason: entry.hasData ? [] : .placeholder)
        }
        .configurationDisplayName("Calories")
        .description("Track your daily calories with a compact progress view.")
        #if os(watchOS)
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
        #else
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
        #endif
        .contentMarginsDisabled()
        .containerBackgroundRemovable(false)
    }
}

#if !os(watchOS)
struct CalorieTrackerDashboardWidget: Widget {
    let kind: String = CalorieWidgetData.dashboardKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: CalorieWidgetProvider()) { entry in
            CalorieDashboardWidgetView(entry: entry)
                .redacted(reason: entry.hasData ? [] : .placeholder)
        }
        .configurationDisplayName("Calories Dashboard")
        .description("Ring, calories left, nutrient percentages, and quick actions.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
        .containerBackgroundRemovable(false)
    }
}
#endif

@main
struct CalorieTrackerWidgets: WidgetBundle {
    var body: some Widget {
        #if os(iOS) && APP_UI_canopy
        CanopyCaloriesWidget()
        CanopyNutrientsWidget()
        #else
        CalorieTrackerCalorieWidget()
        #if !os(watchOS)
        CalorieTrackerDashboardWidget()
        CalorieTrackerGaugeWidget()
        #endif
        #endif
        #if os(iOS)
        SmartLogLiveActivityWidget()
        CookTimerLiveActivityWidget()
        #endif
    }
}
