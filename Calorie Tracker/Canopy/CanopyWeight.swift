import SwiftUI

/// What the weigh-ins and food together say about weight, by day identifier.
struct CanopyLearnedWeights {
    /// Weight without the water, for each day since the first weigh-in.
    let weights: [String: Double]
    /// Pounds each day's food should have added. Days without food, or with food marked wrong, are left out.
    let changes: [String: Double]

    /// Everything they are worked out from.
    struct Source: Equatable {
        let today: String
        let weighIns: [HealthWeighInDay]
        let food: [String: [MealEntry]]
        let burned: [String: AdjustmentLedger.Day]
        let wrongFoodDays: [String]
        let weightShiftDays: [String]
    }

    /// The last answer, until something it came from changes.
    final class Memory {
        private var source: Source?
        private var saved: CanopyLearnedWeights?

        func value(for source: Source, workOut: () -> CanopyLearnedWeights?) -> CanopyLearnedWeights? {
            if self.source != source {
                saved = workOut()
                self.source = source
            }
            return saved
        }
    }
}

/// Weight with the day-to-day swings smoothed out, beside what the food log predicts.
struct CanopyWeightTrend {
    struct Point: Equatable {
        let date: Date
        /// Smoothed.
        let pounds: Double
        /// What the scale said.
        let scale: Double
    }

    struct Place: Equatable {
        let date: Date
        let pounds: Double
    }

    let start: Date
    let end: Date
    /// The weigh-ins in range.
    let points: [Point]
    /// The smoothed weight across the range, from its first day when that is known.
    let line: [Place]
    let expected: [Place]
    /// Whether `expected` uses the burn learned from weigh-ins, so it stays close to the scale.
    let isLearned: Bool
    /// Pounds the last three days of food should have added. Nil unless all three are known.
    let recentFood: Double?
    let latest: Point?
    /// Nil without two weights to compare.
    let change: Double?
    /// Where `change` is counted from, when weigh-ins began after the range did.
    let changeStart: Date?
    /// Pounds a week over the last 30 days. Nil until there are two weeks to go by.
    let pace: Double?

    private static let day: TimeInterval = 86_400

    /// - Parameters:
    ///   - learned: Used in place of plain smoothing.
    ///   - expected: Weight change predicted from food, added up by day since `start`.
    init(
        weighIns: [HealthWeighInDay], start: Date, end: Date,
        learned: CanopyLearnedWeights? = nil, expected: [ContentView.WeightChangePoint] = []
    ) {
        let all = Self.smoothed(weighIns, learned: learned)
        isLearned = learned != nil
        let lastDays = expected.suffix(3).map { CalorieModelEngine.dayIdentifier(for: $0.date) }
        let recent = lastDays.compactMap { learned?.changes[$0] }
        recentFood = recent.count == 3 ? recent.reduce(0, +) : nil
        self.start = start
        self.end = end
        points = all.filter { $0.date >= start && $0.date <= end }
        latest = all.last

        let atStart = Self.pounds(at: start, in: all)
        let isKnownAtStart = atStart != nil && !points.isEmpty
        line = (isKnownAtStart ? [Place(date: start, pounds: atStart!)] : []) + points.map { Place(date: $0.date, pounds: $0.pounds) }
        change = line.count > 1 ? line[line.count - 1].pounds - line[0].pounds : nil
        changeStart = isKnownAtStart ? nil : points.first?.date

        // Until food was logged there is nothing to expect, so the line waits for the first day of it.
        let logged = expected.drop { $0.change == 0 }
        let from = line.first.flatMap { first -> Place? in
            guard let foodStart = logged.first?.date, foodStart > first.date else { return first }
            return Self.pounds(at: foodStart, in: all).map { Place(date: foodStart, pounds: $0) }
        }
        if let first = from, !logged.isEmpty {
            // A day's food shows on the scale the next morning.
            let calendar = CalorieModelEngine.calendar
            let steps = logged.map { point in
                Place(date: calendar.date(byAdding: .day, value: 1, to: point.date) ?? point.date, pounds: point.change)
            }
            let before = steps.last { $0.date <= first.date }?.pounds ?? 0
            self.expected = [first] + steps.filter { $0.date > first.date }
                .map { Place(date: $0.date, pounds: first.pounds + $0.pounds - before) }
        } else {
            self.expected = []
        }

        pace = all.last.flatMap { last in
            guard end.timeIntervalSince(last.date) < 14 * Self.day else { return nil }
            let monthAgo = last.date.addingTimeInterval(-30 * Self.day)
            let from = Self.pounds(at: monthAgo, in: all).map { Place(date: monthAgo, pounds: $0) }
                ?? Place(date: all[0].date, pounds: all[0].pounds)
            let days = last.date.timeIntervalSince(from.date) / Self.day
            return days >= 14 ? (last.pounds - from.pounds) / days * 7 : nil
        }
    }

    /// Each weigh-in moves the trend 16% of the way to it, and further after days without one.
    /// Days in `learned` use its weight instead.
    static func smoothed(_ weighIns: [HealthWeighInDay], learned: CanopyLearnedWeights? = nil) -> [Point] {
        var points: [Point] = []
        for weighIn in weighIns.sorted(by: { $0.selectedSampleDate < $1.selectedSampleDate }) {
            let scale = weighIn.representativePounds, date = weighIn.selectedSampleDate
            let pounds = points.last.map { last in
                last.pounds + (scale - last.pounds) * (1 - pow(0.84, max(date.timeIntervalSince(last.date) / day, 0)))
            }
            points.append(Point(date: date, pounds: learned?.weights[weighIn.dayIdentifier] ?? pounds ?? scale, scale: scale))
        }
        return points
    }

    /// Between weigh-ins, a straight line from one to the next. Nil outside them.
    private static func pounds(at date: Date, in points: [Point]) -> Double? {
        guard let next = points.firstIndex(where: { $0.date >= date }), next > 0 else { return nil }
        let (a, b) = (points[next - 1], points[next])
        let part = date.timeIntervalSince(a.date) / max(b.date.timeIntervalSince(a.date), 1)
        return a.pounds + (b.pounds - a.pounds) * part
    }

    /// What food predicted for the morning of `date`.
    func predicted(on date: Date) -> Double? { expected.last { $0.date <= date }?.pounds }

    /// Nil until a day of food says something about today.
    var expectedToday: Double? {
        expected.count > 1 ? expected.last.flatMap { CalorieModelEngine.calendar.isDate($0.date, inSameDayAs: end) ? $0.pounds : nil } : nil
    }

    /// The latest weigh-in, when it's from today.
    var today: Point? { latest.flatMap { CalorieModelEngine.calendar.isDate($0.date, inSameDayAs: end) ? $0 : nil } }

    /// Further above what was expected than ordinary days go. Food alone can't add that much overnight.
    static let unusualGain = 1.7

    func nearest(to date: Date) -> Int? {
        points.indices.min { abs(points[$0].date.timeIntervalSince(date)) < abs(points[$1].date.timeIntervalSince(date)) }
    }

    /// Such as "Down 2.6 lb in 30 days".
    func changeText(_ range: ContentView.NetHistoryRange) -> String? {
        change.map { change in
            let when = changeStart.map { "since \($0.formatted(.dateTime.month(.abbreviated).day()))" } ?? range.phrase
            let pounds = Self.text(abs(change))
            return pounds == "0.0" ? "No change \(when)" : "\(change < 0 ? "Down" : "Up") \(pounds) lb \(when)"
        }
    }

    static func text(_ pounds: Double) -> String { pounds.formatted(.number.precision(.fractionLength(1))) }

    /// With a plus or a true minus sign.
    static func signed(_ pounds: Double) -> String {
        let text = text(abs(pounds))
        return text == "0.0" ? text : (pounds < 0 ? "−" : "+") + text
    }
}

/// Sliding across the chart shows any one day.
struct CanopyWeightPage: View {
    let trend: CanopyWeightTrend
    let isRefreshing: Bool
    @Binding var range: ContentView.NetHistoryRange
    /// The weight to start from when logging one.
    let startingWeight: Double
    /// Today's weigh-in, if there is one.
    let today: Double?
    let onLog: (Double) async throws -> Void

    @State private var isLogging = false
    /// Kept here, so sliding a finger redraws only this page.
    @State private var selected: Int?

    private var point: CanopyWeightTrend.Point? {
        selected.flatMap { trend.points.indices.contains($0) ? trend.points[$0] : nil }
    }

    private var caption: String {
        if let point {
            if let expected = trend.predicted(on: point.date) {
                return "\(point.date.formatted(.dateTime.month(.abbreviated).day())), scale \(CanopyWeightTrend.text(point.scale)), expected \(CanopyWeightTrend.text(expected))"
            }
            return "\(point.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())), scale said \(CanopyWeightTrend.text(point.scale))"
        }
        if let change = trend.changeText(range) { return change }
        return trend.latest.map { "Last weighed \($0.date.formatted(.dateTime.month(.abbreviated).day()))" } ?? "No weigh-ins yet"
    }

    var body: some View {
        let pounds = (point ?? trend.latest)?.pounds
        CanopyScreen(title: "Weight", collapsedSubtitle: pounds.map { "\(CanopyWeightTrend.text($0)) lb" }) {
            VStack(spacing: 20) {
                Picker("Range", selection: $range) {
                    ForEach(ContentView.NetHistoryRange.onProgress) { Text($0.shortTitle).tag($0) }
                }
                .canopySegmented()
                .labelsHidden()
                VStack(spacing: 2) {
                    Text(pounds.map { "\(CanopyWeightTrend.text($0)) lb" } ?? "--")
                        .canopyBigNumber(46)
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(caption)
                        .monospacedDigit()
                        .canopyCentered()
                        .foregroundStyle(Canopy.headSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        } rows: {
            if trend.points.isEmpty {
                HStack(spacing: 10) {
                    if isRefreshing { ProgressView() }
                    Text(trend.latest == nil
                        ? "Your weigh-ins show up here. Tap + to add one."
                        : "There are no weigh-ins in this time.")
                        .font(.subheadline)
                        .foregroundStyle(Canopy.secondary)
                }
                .padding(.top, 8)
                .listRowSeparator(.hidden)
            } else {
                CanopyWeightChart(trend: trend, range: range, selected: $selected)
                    .padding(.top, 8)
                    .listRowSeparator(.hidden)
                key.listRowSeparator(.hidden)
            }
            if let expected = trend.expectedToday {
                todayRow(expected: expected).padding(.top, 8)
            }
            if let food = trend.recentFood {
                CanopyRow(title: "Last 3 days of eating", subtitle: "What it changed besides water", value: "\(CanopyWeightTrend.signed(food)) lb")
            }
            if let pace = trend.pace {
                CanopyRow(title: "Pace", subtitle: "Over the last 30 days", value: "\(CanopyWeightTrend.signed(pace)) lb a week")
                    .padding(.top, trend.expectedToday == nil ? 8 : 0)
            }
        }
        .sensoryFeedback(.selection, trigger: selected)
        .onChange(of: range) { selected = nil }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Log weight", systemImage: "plus") {
                    Haptics.impact(.light)
                    isLogging = true
                }
            }
        }
        .sheet(isPresented: $isLogging) {
            CanopyLogWeightView(pounds: startingWeight, today: today, onSave: onLog)
        }
    }

    /// What the scale said today beside what food predicted, or a way to weigh in.
    @ViewBuilder
    private func todayRow(expected: Double) -> some View {
        if let point = trend.today {
            let isWater = trend.isLearned && point.scale - expected > CanopyWeightTrend.unusualGain
            CanopyRow(
                title: CalorieModelEngine.calendar.component(.hour, from: point.date) < 12 ? "This morning" : "Today",
                subtitle: "Expected \(CanopyWeightTrend.text(expected))\(isWater ? ". Likely water." : " from your food")",
                value: "\(CanopyWeightTrend.text(point.scale)) lb"
            )
        } else {
            let words = CanopyRow(title: "Today", subtitle: "Expected \(CanopyWeightTrend.text(expected)) from your food")
            let button = Button("Log weight") { isLogging = true }
                .font(.subheadline.weight(.semibold))
                .canopyTap(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(Canopy.button)
                .fixedSize()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    words
                    button
                }
                VStack(alignment: .leading, spacing: 8) {
                    words
                    button
                }
            }
        }
    }

    private var key: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { keyItems }
            VStack(alignment: .leading, spacing: 4) { keyItems }
        }
        .font(.caption)
        .foregroundStyle(Canopy.secondary)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var keyItems: some View {
        keyItem("Weight") { Capsule().fill(Canopy.accent).frame(width: 14, height: 3) }
        keyItem("Weigh-ins") { Circle().fill(Canopy.accent.opacity(0.35)).frame(width: 7, height: 7) }
        if trend.expected.count > 1 {
            keyItem("Expected from food") {
                HStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Circle().fill(Canopy.secondary).frame(width: 3, height: 3) } }
            }
        }
    }

    private func keyItem(_ title: String, @ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: 6) {
            mark()
            Text(title).fixedSize()
        }
    }
}

/// Adds a weigh-in to Apple Health, or to the app without it.
struct CanopyLogWeightView: View {
    let today: Double?
    let onSave: (Double) async throws -> Void

    @State private var pounds: Double
    @State private var isZeroTyped = false
    @State private var isSaving = false
    @State private var errorText: String?
    @State private var height: CGFloat = 320
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    init(pounds: Double, today: Double?, onSave: @escaping (Double) async throws -> Void) {
        self.today = today
        self.onSave = onSave
        _pounds = State(initialValue: (pounds * 10).rounded() / 10)
    }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                ScrollView { controls.padding(.top, 26) }
                    .scrollBounceBehavior(.basedOnSize)
                    .safeAreaInset(edge: .bottom) {
                        saveButton
                            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                            .padding(.vertical, 12)
                    }
                    .presentationDetents([.large])
            } else {
                VStack(spacing: 18) {
                    controls
                    saveButton
                }
                .padding(.top, 26)
                .padding(.bottom, 12)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
                .presentationDetents([.height(height)])
            }
        }
        .tint(Canopy.accent)
        .presentationDragIndicator(.visible)
        .canopyShortSheet()
        .closesFromTopWhileTyping()
    }

    private var controls: some View {
        VStack(spacing: 14) {
            Text("Log weight").font(.headline).foregroundStyle(Canopy.ink)
            CanopyAmountControl(
                amount: $pounds, unit: CanopyUnit.bodyWeight, startsTyping: true, rulerSpan: 20, isZeroTyped: $isZeroTyped
            )
            if let errorText {
                Text(errorText).foregroundStyle(.red)
            } else if let today {
                Text("Already weighed today: \(CanopyWeightTrend.text(today)) lb. A morning weigh-in counts before later ones.")
                    .foregroundStyle(Canopy.secondary)
            }
        }
        .font(.subheadline)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20)
    }

    private var saveButton: some View {
        Button {
            isSaving = true
            errorText = nil
            Task {
                do {
                    try await onSave(pounds)
                    Haptics.notification(.success)
                    dismiss()
                } catch {
                    withAnimation(.snappy) { errorText = error.localizedDescription }
                    Haptics.notification(.error)
                }
                isSaving = false
            }
        } label: {
            Text(isSaving ? "Saving…" : "Save").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
        }
        .canopyTap(.glassProminent)
        .tint(Canopy.button)
        .disabled(isSaving || isZeroTyped || !HealthKitService.weightRange.contains(pounds))
        .padding(.horizontal, 20)
    }
}

private struct CanopyWeightChart: View {
    let trend: CanopyWeightTrend
    let range: ContentView.NetHistoryRange
    @Binding var selected: Int?

    @State private var width: CGFloat = 1

    private let height: CGFloat = 240
    /// Kept clear at the right for the weights.
    private let axisWidth: CGFloat = 40
    private var plotWidth: CGFloat { max(width - axisWidth, 1) }
    private var length: TimeInterval { max(trend.end.timeIntervalSince(trend.start), 1) }

    /// At least two pounds tall, so ordinary swings don't look dramatic.
    private var bounds: ClosedRange<Double> {
        let values = trend.line.map(\.pounds) + trend.points.map(\.scale) + trend.expected.map(\.pounds)
        let low = values.min() ?? 0, high = values.max() ?? 1
        let margin = max((high - low) * 0.08, (2 - (high - low)) / 2)
        return (low - margin)...(high + margin)
    }

    var body: some View {
        VStack(spacing: 10) {
            chart
                .frame(height: height)
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = max($0, 1) }
                .contentShape(.rect)
                .onTapGesture { location in
                    let tapped = index(at: location.x)
                    selected = tapped == selected ? nil : tapped
                }
                .gesture(CanopyScrub { selected = index(at: $0) })
                .accessibilityElement()
                .accessibilityLabel("Weight over time")
                .accessibilityValue(spoken)
                .accessibilityAdjustableAction { direction in
                    let last = trend.points.count - 1
                    switch direction {
                    case .increment: selected = min((selected ?? -1) + 1, last)
                    case .decrement: selected = max((selected ?? last + 1) - 1, 0)
                    @unknown default: break
                    }
                }
            HStack {
                Text(range.barSpan == .month
                    ? trend.start.formatted(.dateTime.month(.abbreviated).year())
                    : trend.start.formatted(.dateTime.month(.abbreviated).day()))
                Spacer()
                Text("Today")
            }
            .padding(.trailing, axisWidth)
            .font(.footnote)
            .foregroundStyle(Canopy.secondary)
            .lineLimit(1)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .accessibilityHidden(true)
        }
    }

    private var chart: some View {
        let bounds = bounds
        return Canvas { context, size in
            let plot = size.width - axisWidth
            func y(_ pounds: Double) -> CGFloat {
                size.height * (1 - (pounds - bounds.lowerBound) / (bounds.upperBound - bounds.lowerBound))
            }
            func place(_ date: Date, _ pounds: Double) -> CGPoint {
                CGPoint(x: plot * date.timeIntervalSince(trend.start) / length, y: y(pounds))
            }
            func circle(_ center: CGPoint, _ radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            }
            func path(_ places: [CanopyWeightTrend.Place]) -> Path { Path { $0.addLines(places.map { place($0.date, $0.pounds) }) } }

            for tick in Self.ticks(in: bounds) {
                let level = y(tick)
                context.stroke(
                    Path { $0.move(to: CGPoint(x: 0, y: level)); $0.addLine(to: CGPoint(x: plot, y: level)) },
                    with: .color(Canopy.line), lineWidth: 1
                )
                let label = Text(tick.formatted(.number.precision(.fractionLength(0...1)))).font(.system(size: 12)).foregroundStyle(Canopy.secondary)
                context.draw(label, at: CGPoint(x: size.width, y: min(max(level, 7), size.height - 7)), anchor: .trailing)
            }

            let dot: CGFloat = trend.points.count > 120 ? 1.5 : trend.points.count > 40 ? 2 : 3
            for point in trend.points {
                context.fill(circle(place(point.date, point.scale), dot), with: .color(Canopy.accent.opacity(0.35)))
            }
            if trend.expected.count > 1 {
                context.stroke(path(trend.expected), with: .color(Canopy.secondary), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [0.1, 6]))
            }
            context.stroke(path(trend.line), with: .color(Canopy.accent), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))

            guard let index = selected ?? trend.points.indices.last, trend.points.indices.contains(index) else { return }
            let point = trend.points[index]
            // Today's weigh-in is ringed, to set beside where the lines end.
            if selected == nil, let today = trend.today {
                let center = place(today.date, today.scale)
                context.fill(circle(center, 7), with: .color(Canopy.accent))
                context.fill(circle(center, 4), with: .color(Canopy.background))
                return
            }
            let center = place(point.date, point.pounds)
            if selected != nil {
                context.stroke(
                    Path { $0.move(to: CGPoint(x: center.x, y: 0)); $0.addLine(to: CGPoint(x: center.x, y: size.height)) },
                    with: .color(Canopy.ink.opacity(0.35)), lineWidth: 1
                )
                context.fill(circle(place(point.date, point.scale), 4), with: .color(Canopy.accent.opacity(0.6)))
            }
            context.fill(circle(center, 7), with: .color(Canopy.background))
            context.fill(circle(center, 5), with: .color(Canopy.accent))
        }
    }

    /// Round weights, four at most.
    static func ticks(in bounds: ClosedRange<Double>) -> [Double] {
        let span = bounds.upperBound - bounds.lowerBound
        let step = [0.5, 1, 2, 5, 10, 20, 50].first { span / $0 <= 4 } ?? 100
        return Array(stride(from: (bounds.lowerBound / step).rounded(.up) * step, through: bounds.upperBound, by: step))
    }

    private func index(at x: CGFloat) -> Int? {
        trend.nearest(to: trend.start.addingTimeInterval(length * Double(x / plotWidth)))
    }

    private var spoken: String {
        guard let selected, trend.points.indices.contains(selected) else { return "\(trend.points.count) weigh-ins. Adjust to hear each one." }
        let point = trend.points[selected]
        return "\(point.date.formatted(.dateTime.month(.wide).day())): \(CanopyWeightTrend.text(point.pounds)) pounds, scale said \(CanopyWeightTrend.text(point.scale))"
            + (trend.predicted(on: point.date).map { ", expected \(CanopyWeightTrend.text($0)) from food" } ?? "")
    }
}
