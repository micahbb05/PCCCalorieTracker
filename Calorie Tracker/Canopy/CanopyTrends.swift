import SwiftUI

/// Eaten against burned, one point for each day, week or month with food logged.
struct CanopyTrend {
    struct Point: Equatable {
        /// Its place among all the days, weeks or months, including those with nothing logged.
        let slot: Int
        let date: Date
        let eaten: Int
        let burned: Int
        var gap: Int { eaten - burned }
    }

    /// The space between the lines, split wherever they cross. `y` is in calories.
    struct Band: Equatable {
        let corners: [CGPoint]
        let isAbove: Bool
    }

    let range: ContentView.NetHistoryRange
    let span: CanopyProgressBar.Span
    /// The first date of every slot.
    let dates: [Date]
    let points: [Point]
    /// Daily averages over the days with food logged. Nil when there are none.
    let eaten: Int?
    let burned: Int?

    init(days: [ContentView.CalorieGraphPoint], range: ContentView.NetHistoryRange, calendar: Calendar) {
        self.range = range
        let shown = CanopyProgressBar.shown(days, in: range)
        span = shown.span
        let bars = CanopyProgressBar.bars(shown.points, by: shown.span, calendar: calendar) { _ in .deficit }
        dates = bars.map(\.date)
        points = bars.enumerated().compactMap { slot, bar in
            bar.calories > 0 ? Point(slot: slot, date: bar.date, eaten: bar.calories, burned: bar.burned) : nil
        }
        // From the days, not the points, so it matches the average on Progress.
        let logged = days.filter { $0.calories > 0 }
        eaten = logged.isEmpty ? nil : logged.reduce(0) { $0 + $1.calories } / logged.count
        burned = logged.isEmpty ? nil : logged.reduce(0) { $0 + $1.burned } / logged.count
    }

    var bands: [Band] {
        zip(points, points.dropFirst()).flatMap { a, b -> [Band] in
            let (ax, bx) = (Double(a.slot), Double(b.slot))
            let start = [CGPoint(x: ax, y: Double(a.eaten)), CGPoint(x: ax, y: Double(a.burned))]
            let end = [CGPoint(x: bx, y: Double(b.burned)), CGPoint(x: bx, y: Double(b.eaten))]
            guard (a.gap > 0 && b.gap < 0) || (a.gap < 0 && b.gap > 0) else {
                return a.gap == 0 && b.gap == 0 ? [] : [Band(corners: start + end, isAbove: a.gap + b.gap > 0)]
            }
            let part = Double(a.gap) / Double(a.gap - b.gap)
            let cross = CGPoint(x: ax + (bx - ax) * part, y: Double(a.eaten) + Double(b.eaten - a.eaten) * part)
            return [Band(corners: start + [cross], isAbove: a.gap > 0), Band(corners: end + [cross], isAbove: b.gap > 0)]
        }
    }

    /// The logged point closest to a place along the chart, counted in slots.
    func nearest(to slot: Double) -> Int? {
        points.indices.min { abs(Double(points[$0].slot) - slot) < abs(Double(points[$1].slot) - slot) }
    }

    func name(of point: Point) -> String {
        switch span {
        case .day: point.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        case .week: "Week of \(point.date.formatted(.dateTime.month(.abbreviated).day()))"
        case .month: point.date.formatted(.dateTime.month(.wide).year())
        }
    }
}

/// How far eating was from burning. Sliding across the chart shows any one point.
struct CanopyTrendsPage: View {
    let trend: CanopyTrend
    @Binding var range: ContentView.NetHistoryRange

    /// Kept here, so sliding a finger redraws only this page.
    @State private var selected: Int?

    private var point: CanopyTrend.Point? {
        selected.flatMap { trend.points.indices.contains($0) ? trend.points[$0] : nil }
    }

    var body: some View {
        let eaten = point?.eaten ?? trend.eaten
        let burned = point?.burned ?? trend.burned
        let gap = eaten.flatMap { eaten in burned.map { eaten - $0 } }
        CanopyScreen(title: "Calorie trends", collapsedSubtitle: gap.map { "\(abs($0).formatted()) \(Self.direction($0))" }) {
            VStack(spacing: 20) {
                Picker("Range", selection: $range) {
                    ForEach(ContentView.NetHistoryRange.onProgress) { Text($0.shortTitle).tag($0) }
                }
                .canopySegmented()
                .labelsHidden()
                VStack(spacing: 2) {
                    Text(gap.map { abs($0).formatted() } ?? "--")
                        .canopyBigNumber(46)
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Text("calories \(Self.direction(gap ?? 0))")
                        .canopyCentered()
                    Text(point.map(trend.name) ?? "Daily average")
                        .font(.subheadline)
                        .canopyCentered()
                }
                .foregroundStyle(Canopy.headSecondary)
                .accessibilityElement(children: .combine)
            }
        } rows: {
            CanopyStackingRow(alignment: .top, stackedSpacing: 14) {
                figure("Eaten", eaten, color: Canopy.accent)
                figure("Burned", burned, color: Canopy.secondary)
            }
            .canopyFirstRow()
            .listRowSeparator(.hidden)
            if trend.points.isEmpty {
                Text("Log food to compare what you eat with what you burn.")
                    .font(.subheadline)
                    .foregroundStyle(Canopy.secondary)
                    .listRowSeparator(.hidden)
            } else {
                CanopyTrendChart(trend: trend, selected: $selected).listRowSeparator(.hidden)
                key.listRowSeparator(.hidden)
            }
        }
        .sensoryFeedback(.selection, trigger: selected)
        .onChange(of: range) { selected = nil }
    }

    private static func direction(_ gap: Int) -> String {
        gap == 0 ? "from what you burned" : gap < 0 ? "below what you burned" : "above what you burned"
    }

    private func figure(_ title: String, _ value: Int?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                Circle().fill(color).frame(width: 9, height: 9)
                Text(value?.formatted() ?? "--")
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Canopy.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Text(title)
                .font(.footnote)
                .foregroundStyle(Canopy.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var key: some View {
        CanopyStackingRow(spacing: 16) {
            keyItem("Ate less than burned", CanopyTrendChart.belowColor)
            keyItem("Ate more", CanopyTrendChart.aboveColor)
        }
        .font(.caption)
        .foregroundStyle(Canopy.secondary)
        .accessibilityHidden(true)
    }

    private func keyItem(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(title)
        }
    }
}

private struct CanopyTrendChart: View {
    static let belowColor = Canopy.accent.opacity(0.2)
    static let aboveColor = Canopy.arcOverGoal.opacity(0.55)

    let trend: CanopyTrend
    @Binding var selected: Int?

    @State private var width: CGFloat = 1
    @Environment(\.dynamicTypeSize) private var typeSize

    private let height: CGFloat = 230
    private var isWeek: Bool { trend.range == .sevenDays }
    private var slotWidth: CGFloat { width / CGFloat(max(trend.dates.count, 1)) }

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
                .accessibilityLabel("Eaten compared with burned")
                .accessibilityValue(spoken)
                .accessibilityAdjustableAction { direction in
                    let last = trend.points.count - 1
                    switch direction {
                    case .increment: selected = min((selected ?? -1) + 1, last)
                    case .decrement: selected = max((selected ?? last + 1) - 1, 0)
                    @unknown default: break
                    }
                }
            labels
                .font(.footnote)
                .foregroundStyle(Canopy.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .accessibilityHidden(true)
        }
    }

    private var chart: some View {
        Canvas { context, size in
            let values = trend.points.flatMap { [$0.eaten, $0.burned] }
            let low = Double(values.min() ?? 0), high = Double(values.max() ?? 1)
            // At least 400 calories tall, so near-identical days don't look dramatic.
            let margin = max((high - low) * 0.1, (400 - (high - low)) / 2)
            let slot = size.width / CGFloat(max(trend.dates.count, 1))
            func place(_ x: Double, _ calories: Double) -> CGPoint {
                CGPoint(
                    x: (x + 0.5) * slot,
                    y: size.height * (1 - (calories - low + margin) / (high - low + margin * 2))
                )
            }
            func line(_ value: (CanopyTrend.Point) -> Int) -> Path {
                Path { $0.addLines(trend.points.map { place(Double($0.slot), Double(value($0))) }) }
            }
            func dot(_ center: CGPoint, _ radius: CGFloat, _ color: Color) {
                func circle(_ radius: CGFloat) -> Path {
                    Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                }
                context.fill(circle(radius + 2), with: .color(Canopy.background))
                context.fill(circle(radius), with: .color(color))
            }

            for band in trend.bands {
                let shape = Path { path in
                    path.addLines(band.corners.map { place($0.x, $0.y) })
                    path.closeSubpath()
                }
                context.fill(shape, with: .color(band.isAbove ? Self.aboveColor : Self.belowColor))
            }
            context.stroke(line(\.burned), with: .color(Canopy.secondary), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            context.stroke(line(\.eaten), with: .color(Canopy.accent), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))

            // One point makes no line, so it is always marked.
            let marked = selected ?? (trend.points.count == 1 ? 0 : nil)
            guard let marked, trend.points.indices.contains(marked) else { return }
            let point = trend.points[marked]
            let burned = place(Double(point.slot), Double(point.burned)), eaten = place(Double(point.slot), Double(point.eaten))
            if selected != nil {
                let rule = Path { $0.move(to: CGPoint(x: eaten.x, y: 0)); $0.addLine(to: CGPoint(x: eaten.x, y: size.height)) }
                context.stroke(rule, with: .color(Canopy.ink.opacity(0.35)), lineWidth: 1)
            }
            dot(burned, 4, Canopy.secondary)
            dot(eaten, 5, Canopy.accent)
        }
    }

    @ViewBuilder
    private var labels: some View {
        if isWeek {
            let slot = selected.flatMap { trend.points.indices.contains($0) ? trend.points[$0].slot : nil }
            HStack(spacing: 0) {
                ForEach(Array(trend.dates.enumerated()), id: \.offset) { index, date in
                    Text(date.formatted(.dateTime.weekday(typeSize.isAccessibilitySize ? .narrow : .abbreviated)))
                        .fontWeight(index == slot ? .semibold : .regular)
                        .foregroundStyle(index == slot ? Canopy.ink : Canopy.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
        } else {
            CanopyRangeEnds(span: trend.span, first: trend.dates.first, last: trend.dates.last, note: note)
        }
    }

    private var note: String? {
        switch trend.span {
        case .day: nil
        case .week: "Each point is a week"
        case .month: "Each point is a month"
        }
    }

    private func index(at x: CGFloat) -> Int? { trend.nearest(to: Double(x / slotWidth) - 0.5) }

    private var spoken: String {
        guard let selected, trend.points.indices.contains(selected) else { return "\(trend.points.count) points. Adjust to hear each one." }
        let point = trend.points[selected]
        return "\(trend.name(of: point)): \(point.eaten.formatted()) eaten, \(point.burned.formatted()) burned"
    }
}

/// The dates at either end of a chart, with a note between them.
struct CanopyRangeEnds: View {
    let span: CanopyProgressBar.Span
    let first: Date?
    let last: Date?
    var note: String?

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(label(first))
                Spacer()
                if let note, !typeSize.isAccessibilitySize { Text(note) }
                Spacer()
                Text(label(last))
            }
            if let note, typeSize.isAccessibilitySize { Text(note) }
        }
    }

    private func label(_ date: Date?) -> String {
        guard let date else { return "" }
        return switch span {
        case .day, .week: date.formatted(.dateTime.month(.abbreviated).day())
        case .month: date.formatted(.dateTime.month(.abbreviated).year())
        }
    }
}

/// Follows a finger sliding sideways. Anything steeper is left to the page, which scrolls.
struct CanopyScrub: UIGestureRecognizerRepresentable {
    let onMove: (CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        onMove(context.converter.localLocation.x)
    }
}
