import SwiftUI

/// Canopy's palette. Every colour adapts to light and dark appearance.
enum Canopy {
    static let head = color(0x1A2B58, 0x1B2747)
    static let headSecondary = color(0xB9C6E6, 0xA9B7DA)
    static let headTrack = Color.white.opacity(0.16)
    static let arc = Color(rgb: 0x9CC0FF)

    static let background = color(0xFFFFFF, 0x11141B)
    static let card = color(0xFFFFFF, 0x1A1F29)
    static let fill = color(0xF1F4F9, 0x222835)
    static let ink = color(0x131A2B, 0xF1F4FA)
    static let servingText = color(0x103A80, 0x9CC0FF)
    static let secondary = color(0x5C6578, 0xA0A9BB)
    static let line = color(0xE6E9F0, 0x272D39)
    static let accent = color(0x2A5BD0, 0x6190FA)
    /// Filled buttons with white labels; dark enough for them in both appearances.
    static let button = color(0x1A2B58, 0x3B66D6)

    static let protein = Color(rgb: 0x9CC0FF)
    static let carbs = Color(rgb: 0xF6CB80)
    static let fat = Color(rgb: 0xF3A6B4)
    static let other = Color(rgb: 0xA8DCC4)

    static func nutrient(_ key: String) -> Color {
        switch key {
        case "g_protein": return protein
        case "g_carbs": return carbs
        case "g_fat": return fat
        default: return other
        }
    }

    static func meal(_ group: MealGroup) -> Color {
        switch group {
        case .breakfast: return Color(rgb: 0xE9B04A)
        case .lunch: return Color(rgb: 0x6C9BF2)
        case .dinner: return color(0x2F4C96, 0x4469C4)
        case .snack: return Color(rgb: 0xF68D54)
        }
    }

    static func symbol(for group: MealGroup) -> String {
        switch group {
        case .breakfast: return "sunrise"
        case .lunch: return "sun.max"
        case .dinner: return "moon"
        case .snack: return "popcorn"
        }
    }

    static func foodHeading(_ meal: MealGroup?) -> Color {
        switch meal {
        case .breakfast: return color(0x99510B, 0xFFD180)
        case .dinner: return color(0x344B8C, 0xB6C9FF)
        case .snack: return color(0xA54212, 0xFFB88B)
        default: return color(0x2355A9, 0x9CC0FF)
        }
    }

    private static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light) })
    }
}

extension Color {
    fileprivate init(rgb: UInt32) { self.init(uiColor: UIColor(rgb: rgb)) }
}

extension UIColor {
    fileprivate nonisolated convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }
}

// MARK: - Screen

/// A navy header holding the screen's one number, with a white sheet of rows that slides over it.
struct CanopyScreen<Header: View, Rows: View>: View {
    let title: String
    /// Under the title while the header shows.
    var subtitle: String?
    /// Replaces the subtitle once the header has scrolled away.
    var collapsedSubtitle: String?
    var showsHeader = true
    @ViewBuilder let header: Header
    @ViewBuilder let rows: Rows

    @State private var headerHeight: CGFloat = 300
    @State private var isCollapsed = false

    var body: some View {
        List {
            if showsHeader { headerRow }
            rows
                .listRowBackground(Canopy.background)
                .listRowSeparatorTint(Canopy.line)
                .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20))
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 1)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Canopy.background)
        // Leave a dead band so small inset changes cannot repeatedly flip the subtitle.
        .onScrollGeometryChange(for: Int.self) { geometry in
            guard showsHeader, collapsedSubtitle != nil else { return -1 }
            let distance = geometry.contentOffset.y + geometry.contentInsets.top - (headerHeight - 72)
            return distance > 6 ? 1 : (distance < -6 ? -1 : 0)
        } action: { _, zone in
            if zone != 0 { isCollapsed = zone > 0 }
        }
        .navigationTitle(title)
        .navigationSubtitle((isCollapsed ? collapsedSubtitle : nil) ?? subtitle ?? "")
        .navigationBarTitleDisplayMode(.inline)
        // The bar's own background tints the navy, so draw the same solid colour behind it instead.
        .scrollEdgeEffectHidden(true, for: .top)
        .overlay(alignment: .top) {
            Canopy.head
                .frame(height: 0)
                .background(Canopy.head, ignoresSafeAreaEdges: .top)
                .allowsHitTesting(false)
        }
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    private var headerRow: some View {
        header
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 24)
            .environment(\.colorScheme, .dark)
            .padding(.bottom, 28)
            .overlay(alignment: .bottom) {
                UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                    .fill(Canopy.background)
                    .frame(height: 28)
                    .offset(y: 0.5)
            }
            .clipped()
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { headerHeight = $0 }
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            // Reaches past the top so pulling down shows more navy.
            .listRowBackground(Canopy.head.padding(.top, -800))
    }
}

// MARK: - Pieces

/// Tinted headings for the food lists on Today and Add.
struct CanopyFoodHeading: View {
    let title: String
    let symbol: String
    var meal: MealGroup?
    var detail: String?

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .accessibilityHidden(true)
            Text(title).font(.headline)
            Spacer(minLength: 4)
            if let detail {
                Text(detail)
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                    .layoutPriority(1)
            }
        }
        .foregroundStyle(Canopy.foodHeading(meal))
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(Canopy.meal(meal ?? .lunch).opacity(0.15), in: .rect(cornerRadius: 11))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .listRowInsets(EdgeInsets(top: 17, leading: 14, bottom: 1, trailing: 14))
        .listRowSeparator(.hidden)
    }
}

struct CanopySectionTitle: View {
    let title: String
    var detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.headline)
                .foregroundStyle(Canopy.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Canopy.secondary)
            }
        }
        .listRowInsets(EdgeInsets(top: 20, leading: 20, bottom: 6, trailing: 20))
        .listRowSeparator(.hidden)
    }
}

/// A row with an optional icon, two lines of text and a trailing value.
struct CanopyRow<Icon: View>: View {
    let title: String
    var subtitle: String?
    var value: String?
    var showsChevron = false
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack(spacing: 12) {
            if Icon.self != EmptyView.self {
                icon
                    .frame(width: 38, height: 38)
                    .background(Canopy.fill, in: .circle)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Icon.self == EmptyView.self ? .body.weight(.medium) : .body)
                    .foregroundStyle(Canopy.ink)
                    .lineLimit(2)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Canopy.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .font(.body)
                    .monospacedDigit()
                    .foregroundStyle(Canopy.ink)
            }
            if showsChevron {
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(.rect)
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

/// The half-circle gauge over the day's number.
struct CanopyGauge: View {
    /// 0…1 of the goal eaten.
    let progress: Double
    let value: Int?
    let caption: String
    let detail: String?

    @ScaledMetric(relativeTo: .largeTitle) private var numberSize: CGFloat = 60

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                CanopyArc().stroke(Canopy.headTrack, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                CanopyArc()
                    .trim(from: 0, to: min(max(progress, 0), 1))
                    .stroke(Canopy.arc, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .opacity(progress > 0 ? 1 : 0)
            }
            .aspectRatio(2, contentMode: .fit)
            .padding(6)

            VStack(spacing: 0) {
                Text(value.map { $0.formatted() } ?? "--")
                    .font(.system(size: min(numberSize, 76), weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .contentTransition(.numericText(value: Double(value ?? 0)))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(caption)
                    .font(.body)
                    .foregroundStyle(Canopy.headSecondary)
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(Canopy.headSecondary)
                        .padding(.top, 6)
                }
            }
            .padding(.horizontal, 36)
        }
        .frame(maxWidth: 290)
        .animation(.spring(response: 0.6, dampingFraction: 0.9), value: progress)
        .animation(.spring(response: 0.5, dampingFraction: 0.9), value: value)
        .accessibilityElement(children: .combine)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(name)
                .font(.subheadline)
                .foregroundStyle(Canopy.headSecondary)
                .lineLimit(1)
            CanopyBar(progress: Double(total) / Double(max(goal, 1)), color: color, track: Canopy.headTrack)
            Text("\(Text("\(total)").foregroundStyle(.white).fontWeight(.semibold)) / \(goal) \(unit)")
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(Canopy.headSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue("\(total) of \(goal) \(unit)")
    }
}

struct CanopyBar: View {
    let progress: Double
    /// Drawn after `progress` in a lighter tone.
    var planned: Double = 0
    let color: Color
    let track: Color
    var height: CGFloat = 5

    var body: some View {
        GeometryReader { proxy in
            let eaten = min(max(progress, 0), 1)
            let total = min(max(progress + planned, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(color.opacity(0.45)).frame(width: proxy.size.width * total)
                Capsule().fill(color).frame(width: proxy.size.width * eaten)
            }
        }
        .frame(height: height)
        .animation(.spring(response: 0.5, dampingFraction: 0.9), value: progress + planned)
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
