import SwiftUI

extension Canopy {
    static func tint(_ group: MealGroup) -> CanopyPalette.Tint {
        switch group {
        case .breakfast: Canopy.breakfast
        case .lunch: Canopy.lunch
        case .dinner: Canopy.dinner
        case .snack: Canopy.snack
        }
    }

    static func meal(_ group: MealGroup) -> Color { tint(group).solid }

    /// The heading across the top of a card. Gray when it isn't a meal's.
    static func mealBar(_ group: MealGroup?) -> Color { group.map { tint($0).bar } ?? Canopy.plainBar }

    static func foodHeading(_ meal: MealGroup?) -> Color { meal.map { tint($0).text } ?? Canopy.plainHeading }

    /// Tells the groups of search results apart.
    enum SearchGroup {
        case best, yours, restaurants, common, ai

        private var tint: CanopyPalette.Tint {
            switch self {
            case .best: Canopy.bestMatch
            case .yours: Canopy.yourFoods
            case .restaurants: Canopy.restaurants
            case .common: Canopy.commonFoods
            case .ai: Canopy.fromAI
            }
        }

        var bar: Color { tint.bar }
        var text: Color { tint.text }
    }

    static func symbol(for group: MealGroup) -> String {
        switch group {
        case .breakfast: return "sunrise"
        case .lunch: return "sun.max"
        case .dinner: return "moon"
        case .snack: return "popcorn"
        }
    }
}

// MARK: - Screen

/// A navy header holding the screen's one number, with a white sheet of rows that slides over it.
struct CanopyScreen<Header: View, Rows: View>: View {
    let title: String
    /// A name above the header's number. It takes the title's place in the bar once it has scrolled away.
    var headline: String?
    /// Under the title while the header shows.
    var subtitle: String?
    /// Replaces the subtitle once the header has scrolled away.
    var collapsedSubtitle: String?
    /// Takes the place of whichever subtitle shows while it returns one. It can change often: only the subtitle follows it.
    var liveSubtitle: (() -> String?)?
    var showsHeader = true
    /// Space under the last row, clear of the tab bar or the main button. Zero when that row brings its own.
    var bottomGap: CGFloat = 40
    /// Rows fade out before the button at the bottom. Only for pages that log or save food or exercise with a button that is
    /// always there. Everywhere else rows show through, as behind the tab bar.
    var fadesBehindButton = false
    /// Lays out the whole page at once instead of a row at a time, for short pages with tall rows. A list guesses the height
    /// of rows below the screen and corrects itself as they appear, which makes the first scroll stick and jump.
    /// Its rows bring their own space and lines with `canopyStillRow`.
    var isStill = false
    /// On an upright iPad, puts the header across the top however wide the iPad is, and lets it and the rows fill the width.
    var fillsUprightPad = false
    /// Keep the dark bar scheme active while the window switches appearance.
    var usesSolidBar = false
    /// Goes over the rows when the header is beside them. The page puts it at the top itself otherwise.
    var wideBar: AnyView?
    @ViewBuilder let header: Header
    @ViewBuilder let rows: Rows

    @State private var headerHeight: CGFloat = 300
    @State private var headlineHeight: CGFloat = 28
    @State private var isCollapsed = false
    /// The navy header reaches the button, as it can with large text.
    @State private var isHeaderAtBottom = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.canopyPad) private var pad

    /// The header stays beside the rows, even where it would make way for them on a smaller screen.
    private var hasPane: Bool { pad?.isWide == true && !fillsPad && Header.self != EmptyView.self }
    private var fillsPad: Bool { fillsUprightPad && pad?.isUpright == true }
    private var margin: CGFloat { fillsPad ? 0 : pad?.margin(column: isStill ? CanopyPad.pageWidth : CanopyPad.columnWidth, besidePane: hasPane) ?? 0 }
    private var headerIsRow: Bool { showsHeader && !hasPane }

    var body: some View {
        arranged
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .contentMargins(.bottom, bottomGap, for: .scrollContent)
        // Behind the keyboard too, or black shows around its rounded corners when the rows end above it.
        .background { Canopy.background.ignoresSafeArea() }
        // Leave a dead band so small inset changes cannot repeatedly flip the subtitle.
        .onScrollGeometryChange(for: Int.self) { geometry in
            guard showsHeader, collapsedSubtitle != nil || headline != nil else { return -1 }
            let end = headline == nil ? headerHeight - 66 : headlineHeight
            let distance = geometry.contentOffset.y + geometry.contentInsets.top - end
            return distance > 6 ? 1 : (distance < -6 ? -1 : 0)
        } action: { _, zone in
            if zone != 0 { isCollapsed = zone > 0 }
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            guard fadesBehindButton, showsHeader else { return false }
            let end = geometry.contentOffset.y + geometry.containerSize.height - geometry.contentInsets.bottom
            return headerHeight - 28 > end - CanopyBottomFade.height
        } action: { _, isAtBottom in
            isHeaderAtBottom = isAtBottom
        }
        .overlay(alignment: .bottom) {
            // White would show against the navy.
            if fadesBehindButton, !isHeaderAtBottom { CanopyBottomFade() }
        }
        .navigationTitle((isCollapsed ? headline : nil) ?? title)
        // A subtitle that changes loses its size limit at accessibility sizes and no longer fits the bar.
        .modifier(CanopySubtitle(
            title: (isCollapsed ? headline : nil) ?? title,
            text: (isCollapsed && !typeSize.isAccessibilitySize ? collapsedSubtitle : nil) ?? subtitle,
            live: liveSubtitle
        ))
        .navigationBarTitleDisplayMode(.inline)
        // The bar's own background tints the navy, so draw the same solid colour behind it instead.
        .canopyNoTopEdgeEffect()
        .overlay(alignment: .top) {
            Canopy.head
                .frame(height: 0)
                .background(Canopy.head, ignoresSafeAreaEdges: .top)
                .allowsHitTesting(false)
        }
        .canopyHeadBar(isSolid: usesSolidBar)
    }

    @ViewBuilder
    private var arranged: some View {
        if let pad {
            HStack(spacing: 0) {
                if hasPane {
                    ScrollView {
                        headerContent
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 28)
                            .padding(.vertical, 16)
                            .canopyAlwaysDark()
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(width: CanopyPad.paneWidth)
                    // Behind the keyboard too.
                    .background { Canopy.head.ignoresSafeArea() }
                }
                page
                    .contentMargins(.horizontal, margin, for: .scrollContent)
                    // The header's white edge leaves this space otherwise.
                    .contentMargins(.top, hasPane ? 16 : 0, for: .scrollContent)
                    .overlay(alignment: .top) {
                        if hasPane {
                            CanopyPadCorners()
                                .background(alignment: .top) {
                                    Canopy.head.frame(height: 0).background(Canopy.head, ignoresSafeAreaEdges: .top)
                                }
                        }
                    }
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if hasPane, let wideBar { wideBar }
                    }
            }
        } else {
            page
        }
    }

    @ViewBuilder
    private var page: some View {
        if isStill {
            ScrollView {
                VStack(spacing: 0) {
                    // Reaches past the top so pulling down shows more navy.
                    if headerIsRow { CanopyWholePixels(scale: displayScale) { headerRow }.background(Canopy.head.padding(.top, -800)) }
                    rows
                }
                .environment(\.canopyFaint, AnyShapeStyle(Canopy.listFaint))
            }
        } else {
            List {
                if headerIsRow { headerRow }
                rows
                    .listRowBackground(Canopy.background)
                    .listRowSeparatorTint(Canopy.line)
                    .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20))
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 1)
        }
    }

    @ViewBuilder
    private var headerContent: some View {
        if let headline {
            VStack(spacing: 4) {
                Text(headline)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { headlineHeight = $0 }
                header
            }
        } else {
            header
        }
    }

    private var headerRow: some View {
        headerContent
            .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
            .frame(maxWidth: pad == nil || fillsPad ? .infinity : CanopyPad.columnWidth - 40)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 24)
            .canopyAlwaysDark()
            // Shorter than the sheet's corners, which are nearly straight by then, so the first row can sit higher.
            .padding(.bottom, 22)
            // With large text the list can make the row taller than the header; fill it, so no navy shows below the sheet's edge.
            .frame(maxHeight: typeSize.isAccessibilitySize ? .infinity : nil, alignment: .top)
            .overlay(alignment: .bottom) {
                UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                    .fill(Canopy.background)
                    .frame(height: 28)
                    .offset(y: 6.5)
            }
            .clipped()
            // The rows' column is narrower than an iPad. The navy isn't.
            .padding(.horizontal, -margin)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { headerHeight = $0 }
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            // Reaches past the top so pulling down shows more navy.
            .listRowBackground(Canopy.head.padding(.top, -800).padding(.horizontal, -margin))
    }
}

/// Fades rows out just above the main button, so none show behind or around it.
private struct CanopyBottomFade: View {
    static let height: CGFloat = 20

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [Canopy.background.opacity(0), Canopy.background], startPoint: .top, endPoint: .bottom)
                .frame(height: Self.height)
            Canopy.background
                .frame(height: 0)
                .background(Canopy.background, ignoresSafeAreaEdges: .bottom)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Pieces

/// The heading across the top of a card of foods to pick from.
struct CanopyFoodHeading: View {
    let title: String
    let symbol: String
    var meal: MealGroup?
    /// In search results, which color it has.
    var group: Canopy.SearchGroup?
    var detail: String?
    /// Shows a plus at the end, read aloud as this.
    var addLabel: String?
    var onAdd: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 7) {
            if typeSize.isAccessibilitySize {
                CanopyFittingRow { name } trailing: { total }
            } else {
                name
                Spacer(minLength: 4)
                total.layoutPriority(1)
            }
            if let addLabel {
                Button(action: onAdd) {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 22, alignment: .trailing)
                        .contentShape(.rect.inset(by: -11))
                }
                .canopyTap(.plain)
                .accessibilityLabel(addLabel)
            }
        }
        // Smaller than the foods under it, which matter more.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .foregroundStyle(group?.text ?? Canopy.foodHeading(meal))
        .accessibilityElement(children: addLabel == nil ? .combine : .contain)
        .accessibilityAddTraits(.isHeader)
        .canopyMealCardRow(.top, bar: group?.bar ?? Canopy.mealBar(meal))
    }

    private var name: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .accessibilityHidden(true)
            Text(title).font(.headline)
        }
    }

    @ViewBuilder
    private var total: some View {
        if let detail {
            Text(detail)
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
        }
    }
}

struct CanopySectionTitle: View {
    /// A plus at the end of the title. `label` is only read aloud.
    struct Add {
        let label: String
        let action: () -> Void
    }

    let title: String
    var detail: String?
    /// Right under the page's header.
    var isFirst = false
    var add: Add?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            CanopyStackingRow(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Canopy.ink)
                    .accessibilityAddTraits(.isHeader)
                CanopyRowSpacer(minLength: 12)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Canopy.secondary)
                }
            }
            if let add {
                Button(action: add.action) {
                    Image(systemName: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Canopy.accent)
                        // Easy to hit, without making the title taller.
                        .padding(14)
                        .contentShape(.rect)
                }
                .canopyTap(.plain)
                .padding(-14)
                .accessibilityLabel(add.label)
            }
        }
        .listRowInsets(EdgeInsets(top: isFirst ? Canopy.firstRowTop : 20, leading: 20, bottom: 6, trailing: 20))
        .listRowSeparator(.hidden)
    }
}

extension Canopy {
    /// Above the first row of a page. The header's white edge already adds some space there.
    static let firstRowTop: CGFloat = 2
}

extension View {
    /// For the first row under a page's header, which needs less space above it than the rows between others.
    func canopyFirstRow() -> some View {
        listRowInsets(EdgeInsets(top: Canopy.firstRowTop, leading: 20, bottom: 10, trailing: 20))
    }
}

extension View {
    /// A row on a page that isn't a list, with the space and line a list would give it.
    /// - Parameter line: How far in the line below starts. Nil for no line.
    func canopyStillRow(top: CGFloat = 10, bottom: CGFloat = 10, line: CGFloat? = nil) -> some View {
        modifier(CanopyStillRow(top: top, bottom: bottom, line: line))
    }
}

private struct CanopyStillRow: ViewModifier {
    let top: CGFloat
    let bottom: CGFloat
    let line: CGFloat?

    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        CanopyWholePixels(scale: displayScale) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: top, leading: 20, bottom: bottom, trailing: 20))
        }
        .overlay(alignment: .bottom) {
            if let line {
                Canopy.line.frame(height: 1).padding(.leading, line).padding(.trailing, 16)
            }
        }
    }
}

extension Canopy {
    /// How a list shows its faintest text, slightly different from elsewhere.
    static let listFaint = Color.primary.opacity(0.25)
}

extension EnvironmentValues {
    /// The arrows at the end of rows.
    @Entry var canopyFaint = AnyShapeStyle(.tertiary)
}

/// Rounds a row's height up to whole pixels, as a list does, so nothing below it is drawn between two.
private struct CanopyWholePixels: Layout {
    let scale: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let size = subviews.first?.sizeThatFits(proposal) else { return .zero }
        // Heights already whole can come out a hair over.
        return CGSize(width: size.width, height: (size.height * scale - 0.01).rounded(.up) / scale)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // The nudge settles what falls exactly halfway between two pixels the way a list does.
        subviews.first?.place(at: CGPoint(x: bounds.minX + 0.001, y: bounds.minY + 0.01), proposal: ProposedViewSize(bounds.size))
    }
}

/// A row with an optional icon, two lines of text and a trailing value.
struct CanopyRow<Icon: View>: View {
    let title: String
    var subtitle: String?
    var value: String?
    var showsChevron = false
    /// In place of the value, for a number that changes by itself.
    var liveValue: Text?
    @ViewBuilder let icon: Icon

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.canopyFaint) private var faint

    var body: some View {
        HStack(spacing: 12) {
            if Icon.self != EmptyView.self {
                icon
                    .frame(width: 38, height: 38)
                    .background(Canopy.fill, in: .circle)
                    .accessibilityHidden(true)
            }
            if typeSize.isAccessibilitySize {
                CanopyFittingRow { words } trailing: { number }
            } else {
                words
                Spacer(minLength: 8)
                number
            }
            if showsChevron {
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(faint)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(.rect)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Icon.self == EmptyView.self ? .body.weight(.medium) : .body)
                .foregroundStyle(Canopy.ink)
                .canopyLineLimit(2)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(Canopy.secondary)
                    .canopyLineLimit(2)
            }
        }
    }

    @ViewBuilder
    private var number: some View {
        if let liveValue {
            liveValue
                .font(.body)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        } else if let value {
            Text(value)
                .font(.body)
                .monospacedDigit()
                .foregroundStyle(Canopy.ink)
        }
    }
}

extension CanopyRow where Icon == EmptyView {
    init(title: String, subtitle: String? = nil, value: String? = nil, showsChevron: Bool = false) {
        self.init(title: title, subtitle: subtitle, value: value, showsChevron: showsChevron) { EmptyView() }
    }
}

extension CanopyRow where Icon == CanopySymbol {
    init(_ title: String, subtitle: String? = nil, value: String? = nil, symbol: String, showsChevron: Bool = false) {
        self.init(title: title, subtitle: subtitle, value: value, showsChevron: showsChevron) {
            CanopySymbol(name: symbol)
        }
    }
}

struct CanopySymbol: View {
    let name: String
    var body: some View {
        Image(systemName: name)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(Canopy.accent)
    }
}

/// Where the arc changes color once the goal is passed. The full arc is then everything eaten.
struct CanopyArcSplit: Equatable {
    /// 0…1 of the arc; 1 means the goal hasn't been passed.
    var goalEnd = 1.0
    /// 0…1 of the arc where "slightly over" ends; 1 means it hasn't been passed. Never before `goalEnd`.
    var slightEnd = 1.0

    /// How far past a maintenance or surplus goal still counts as slightly over.
    static let slightCalories = 75

    static let none = CanopyArcSplit()

    var isOverGoal: Bool { goalEnd < 1 }
    var isWellOver: Bool { slightEnd < 1 }

    private init() {}

    /// A deficit is lost past burned. The other goals aim for a number, so a small miss is close
    /// enough, and so is anything still under burned.
    init(eaten: Int, goal: Int?, burned: Int, goalType: ContentView.GoalType) {
        guard let goal, eaten > max(goal, 0) else { return }
        goalEnd = Double(max(goal, 0)) / Double(eaten)
        let limit = goalType == .deficit ? max(burned, goal) : max(burned, goal + Self.slightCalories)
        if eaten > limit {
            slightEnd = max(Double(limit) / Double(eaten), goalEnd)
        }
    }
}

/// The half-circle gauge over the day's number.
struct CanopyGauge: View {
    /// 0…1 of the goal eaten.
    let progress: Double
    var split = CanopyArcSplit.none
    let value: Int?
    let caption: String
    let detail: String?

    @ScaledMetric(relativeTo: .largeTitle) private var numberSize: CGFloat = 60
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.canopyPad) private var pad

    /// Smaller on an upright iPad, where the arc shares its width with the nutrients.
    private var largestNumber: CGFloat {
        if showsCaptionBelow { return 76 }
        return pad?.isWide == false ? 46 : 60
    }

    /// The words leave the arc as they grow, so nothing runs into it.
    private var showsCaptionBelow: Bool { typeSize.isAccessibilitySize }
    private var showsDetailBelow: Bool { typeSize >= .xxLarge }

    var body: some View {
        VStack(spacing: 6) {
            arc
            if showsCaptionBelow {
                // The arc shows how much is eaten; leaving the words out keeps the foods in view.
                captionText.accessibilityLabel([caption, detail].compactMap(\.self).joined(separator: ", "))
            } else if showsDetailBelow {
                detailText
            }
        }
        .canopyCentered()
        .animation(.spring(response: 0.6, dampingFraction: 0.9), value: progress)
        .animation(.spring(response: 0.6, dampingFraction: 0.9), value: split)
        .animation(.spring(response: 0.5, dampingFraction: 0.9), value: value)
        .accessibilityElement(children: .combine)
    }

    private var captionText: some View {
        Text(caption)
            .font(.body)
            .foregroundStyle(Canopy.headSecondary)
    }

    @ViewBuilder
    private var detailText: some View {
        if let detail {
            Text(detail)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(Canopy.headSecondary)
        }
    }

    private var arc: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                CanopyArc().stroke(Canopy.headTrack, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                if split.isOverGoal {
                    segment(to: 1, color: split.isWellOver ? Canopy.arcWellOver : Canopy.arcOverGoal)
                    if split.isWellOver, split.slightEnd > split.goalEnd {
                        notchedSegment(to: split.slightEnd, color: Canopy.arcOverGoal)
                    }
                    notchedSegment(to: split.goalEnd, color: Canopy.arc)
                } else {
                    segment(to: min(max(progress, 0), 1), color: Canopy.arc)
                        .opacity(progress > 0 ? 1 : 0)
                }
            }
            .aspectRatio(2, contentMode: .fit)
            .padding(6)

            VStack(spacing: 0) {
                Text(value.map { $0.formatted() } ?? "--")
                    .font(.system(size: min(numberSize, largestNumber), weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .contentTransition(.numericText(value: Double(value ?? 0)))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if !showsCaptionBelow { captionText }
                if !showsDetailBelow { detailText.padding(.top, 6) }
            }
            .padding(.horizontal, 36)
        }
        .frame(maxWidth: 290)
    }

    private func segment(to end: Double, color: Color, width: CGFloat = 12) -> some View {
        CanopyArc()
            .trim(from: 0, to: end)
            .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    /// A segment with a thin gap after it. It stops short by the length of its round cap, so even
    /// a few calories in the next color stay visible.
    private func notchedSegment(to end: Double, color: Color) -> some View {
        ZStack {
            segment(to: max(end - 0.013, 0), color: Canopy.head, width: 13)
            segment(to: max(end - 0.02, 0), color: color)
        }
    }
}

struct CanopyArc: Shape {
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

/// A thin labelled bar for one nutrient, used in the header.
struct CanopyNutrientBar: View {
    let name: String
    let total: Int
    let goal: Int
    let unit: String
    let color: Color
    /// The total is past a goal that is a limit.
    var isOver = false

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.canopyPad) private var pad

    var body: some View {
        VStack(alignment: .leading, spacing: pad == nil ? 6 : 8) {
            if typeSize.isAccessibilitySize || pad != nil {
                CanopyFittingRow { nameText } trailing: { amount }
                bar
            } else {
                nameText.lineLimit(1)
                bar
                amount
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue("\(total) of \(goal) \(unit)")
    }

    private var nameText: some View {
        Text(name)
            .font(.subheadline)
            .foregroundStyle(Canopy.headSecondary)
    }

    private var bar: some View {
        CanopyBar(progress: Double(total) / Double(max(goal, 1)), color: color, track: Canopy.headTrack, showsOver: isOver, mark: .white, surface: Canopy.head)
    }

    private var amount: some View {
        Text("\(Text("\(total)").foregroundStyle(isOver ? Canopy.arcOverGoal : .white).fontWeight(.semibold)) / \(goal) \(unit)")
            .font(.footnote)
            .monospacedDigit()
            .foregroundStyle(Canopy.headSecondary)
    }
}

struct CanopyBar: View {
    let progress: Double
    /// Drawn after `progress` in a lighter tone.
    var planned: Double = 0
    let color: Color
    let track: Color
    var height: CGFloat = 5
    /// Turns orange past the goal, with a mark where the goal was. Only for goals that are limits.
    var showsOver = false
    var mark = Canopy.ink
    /// What the bar is on, to keep the mark apart from it.
    var surface = Canopy.background

    private var isOver: Bool { showsOver && progress > 1 }

    var body: some View {
        GeometryReader { proxy in
            let goal = isOver ? proxy.size.width / progress : proxy.size.width
            let eaten = min(max(progress, 0), 1)
            let total = min(max(progress + planned, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(color.opacity(0.45)).frame(width: proxy.size.width * total)
                Capsule().fill(Canopy.arcOverGoal).opacity(isOver ? 1 : 0)
                Capsule().fill(color).frame(width: isOver ? goal : proxy.size.width * eaten)
            }
            // Taller than the bar, so it is laid over it instead of stretching it.
            .overlay(alignment: .leading) {
                if isOver {
                    Capsule().fill(mark)
                        .frame(width: 2, height: height + 6)
                        .background { Capsule().fill(surface).padding(-1.5) }
                        .offset(x: min(max(goal - 1, 0), proxy.size.width - 2))
                        .transition(.opacity)
                }
            }
        }
        .frame(height: height)
        .animation(.spring(response: 0.5, dampingFraction: 0.9), value: progress + planned)
    }
}

/// Today's calories with the picked food after them in a lighter tone. Past the goal it changes color
/// like the arc on Today, and a white mark shows where the goal was.
struct CanopyGoalBar: View {
    let eaten: Int
    let planned: Int
    let goal: Int
    let split: CanopyArcSplit

    private let height: CGFloat = 8

    var body: some View {
        let total = eaten + planned
        let full = Double(split.isOverGoal ? max(total, 1) : max(goal, 1))
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Canopy.headTrack)
                Capsule().fill(Canopy.arcWellOver)
                    .frame(width: width)
                    .opacity(split.isWellOver ? 1 : 0)
                Capsule().fill(Canopy.arcOverGoal)
                    .frame(width: width * split.slightEnd)
                    .opacity(split.isOverGoal ? 1 : 0)
                // Solid, so the colors under it don't show through.
                Capsule().fill(Canopy.arc.opacity(0.45))
                    .background { Capsule().fill(Canopy.headTrack) }
                    .background { Capsule().fill(Canopy.head).opacity(split.isOverGoal ? 1 : 0) }
                    .frame(width: width * min(Double(total) / full, split.goalEnd))
                Capsule().fill(Canopy.arc)
                    .frame(width: width * min(Double(eaten) / full, split.goalEnd))
            }
            .frame(height: height)
            // Taller than the bar, so it is laid over it instead of stretching it.
            .overlay(alignment: .leading) {
                if split.isOverGoal {
                    Capsule().fill(.white)
                        .frame(width: 3, height: height + 8)
                        .background { Capsule().fill(Canopy.head).padding(-2) }
                        .offset(x: min(max(width * split.goalEnd - 1.5, 0), width - 3))
                        .transition(.opacity)
                }
            }
        }
        .frame(height: height)
        .animation(.spring(response: 0.5, dampingFraction: 0.9), value: total)
    }
}

// MARK: - Touch feedback

/// Any button style, with a light tap felt when the button is used.
struct CanopyTapStyle<Base: PrimitiveButtonStyle>: PrimitiveButtonStyle {
    let base: Base

    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role) {
            Haptics.impact(.light)
            configuration.trigger()
        } label: {
            configuration.label
        }
        .buttonStyle(base)
    }
}

extension View {
    func canopyTap<Base: PrimitiveButtonStyle>(_ base: Base) -> some View {
        buttonStyle(CanopyTapStyle(base: base))
    }
}
