import SwiftUI

/// What one meal gave, out of the day's goals.
struct CanopyMealNutrients {
    struct Amount: Identifiable {
        let nutrient: NutrientDefinition
        let total: Int
        let goal: Int
        var id: String { nutrient.key }
    }

    let meal: MealGroup
    let calories: Int
    let amounts: [Amount]
}

/// A meal's heading on a day's page, which opens what the meal gave.
struct CanopyMealHeading: View {
    let meal: CanopyMealNutrients

    @State private var isOpen = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var heading: some View {
        Group {
            if typeSize.isAccessibilitySize {
                CanopyFittingRow { name } trailing: { total }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    name
                    Spacer(minLength: 12)
                    total.layoutPriority(1)
                }
            }
        }
        // Smaller than the foods under it, which matter more.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(meal.meal.title), \(meal.calories.formatted()) calories")
        .accessibilityAddTraits(.isHeader)
    }

    private var name: some View {
        HStack(spacing: 7) {
            Image(systemName: Canopy.symbol(for: meal.meal)).font(.body.weight(.medium))
            Text(meal.meal.title).font(.headline)
        }
        .foregroundStyle(Canopy.foodHeading(meal.meal))
    }

    private var total: some View {
        Text(meal.calories.formatted())
            .font(.headline)
            .monospacedDigit()
            .foregroundStyle(Canopy.ink)
    }

    var body: some View {
        Group {
            // With no nutrients tracked, there is nothing more to see.
            if meal.amounts.isEmpty {
                heading
            } else {
                Button { isOpen = true } label: { heading.contentShape(.rect) }
                    .canopyTap(.plain)
                    .accessibilityHint("Shows its nutrients")
                    .sheet(isPresented: $isOpen) { CanopyMealSheet(meal: meal) }
            }
        }
        .canopyMealCardRow(.topWithoutGap, bar: Canopy.mealBar(meal.meal))
    }
}

/// The space above a meal's card. A row of its own, because a heading that gains or loses it changes height, and a list
/// moves its rows first and corrects their heights after, which made the gap jump in when the day changed.
struct CanopyMealGap: View {
    /// Right under the page's header, which already leaves space.
    let isFirst: Bool

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility text sizes the button to log food comes first.
        if !isFirst || typeSize.isAccessibilitySize {
            Color.clear
                .frame(height: 12)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .accessibilityHidden(true)
        }
    }
}

/// Where a row sits in its meal's card. Each food stays a list row of its own, so it can be swiped.
enum CanopyMealCardPart {
    /// The space above it is a row of its own.
    case topWithoutGap
    case top, middle, bottom
}

extension View {
    /// Draws this row's piece of the meal's card. The pieces meet to look like one.
    /// `bar` colors the heading across the top of the card.
    func canopyMealCardRow(_ part: CanopyMealCardPart, bar: Color = .clear) -> some View {
        let isTop = part == .top || part == .topWithoutGap
        let gap: CGFloat = part == .top ? 12 : 0
        let radius: CGFloat = 22
        // Between the bar and the first food.
        let barGap: CGFloat = 4
        return listRowInsets(EdgeInsets(
            top: gap + 11,
            leading: 26,
            bottom: isTop ? 11 + barGap : part == .bottom ? 17 : 11,
            trailing: 26
        ))
        .listRowSeparator(.hidden)
        .listRowBackground(
            UnevenRoundedRectangle(
                topLeadingRadius: isTop ? radius : 0,
                bottomLeadingRadius: part == .bottom ? radius : 0,
                bottomTrailingRadius: part == .bottom ? radius : 0,
                topTrailingRadius: isTop ? radius : 0,
                style: .continuous
            )
            .fill(Canopy.mealCard)
            .overlay {
                UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous)
                    .fill(bar)
                    // The card's piece reaches one point further.
                    .padding(.bottom, barGap + 1)
                    .opacity(isTop ? 1 : 0)
            }
            .padding(.top, gap)
            // Reaches a little under the next row, so no line shows between them.
            .padding(.bottom, part == .bottom ? 0 : -1)
            .padding(.horizontal, 10)
        )
    }
}

/// How far a food's logs are open, from 0 to 1. The edge below them moves down like a drawer's: a log takes no more room
/// than a sliver until the edge reaches it. All of it is worked out from `open`, so nothing changes ahead of the rest.
private nonisolated struct CanopyLogDrawer {
    let count: Int
    /// The last food of the card, with room for its corners.
    let endsCard: Bool

    static let endGap: CGFloat = 6

    /// What a hidden log takes. A list gives a row without height its usual one, so it is never nothing.
    var sliver: CGFloat { max(endsCard ? Self.endGap / CGFloat(count) : 1, 1) }
    /// What the slivers add to a closed card, taken from the space under the food.
    var excess: CGFloat { sliver * CGFloat(count) - (endsCard ? Self.endGap : 0) }

    func height(of index: Int, natural: CGFloat, open: CGFloat) -> CGFloat {
        sliver + (natural - sliver) * min(max(open * CGFloat(count) - CGFloat(index), 0), 1)
    }

    /// The height of the logs from `index` on.
    func below(_ index: Int, open: CGFloat) -> CGFloat {
        (index..<max(count, index)).reduce(0) { $0 + height(of: $1, natural: 46, open: open) }
    }
}

/// A food with several logs, or one of those logs when it has an `index`.
private struct CanopyUnfoldingRow: ViewModifier {
    let isOpen: Bool
    let index: Int?
    let drawer: CanopyLogDrawer

    func body(content: Content) -> some View {
        let open: CGFloat = isOpen ? 1 : 0
        let isHidden = index != nil && !isOpen
        let endGap = drawer.endsCard && index == drawer.count - 1 ? CanopyLogDrawer.endGap : 0
        CanopyUnfold(open: open, index: index, drawer: drawer) {
            ZStack(alignment: .top) {
                // Not only out of sight: VoiceOver would still read a hidden log.
                if isHidden {
                    Color.clear.frame(height: 46)
                } else {
                    content
                        .padding(EdgeInsets(
                            top: 11 + (index == 0 ? drawer.excess : 0),
                            leading: 26,
                            bottom: 11 + endGap - (index == nil ? min(drawer.excess, 11) : 0),
                            trailing: 26
                        ))
                        .transition(.opacity)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .clipped()
        .background {
            CanopyCardSlice(open: open, next: (index ?? -1) + 1, drawer: drawer)
                .fill(Canopy.mealCard)
                .padding(.horizontal, 10)
                // Reaches a little over the row above, so no line shows between them.
                .mask { Rectangle().padding(.top, -1) }
        }
        .allowsHitTesting(!isHidden)
        .accessibilityHidden(isHidden)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
    }
}

/// Shows as much of a log as the drawer uncovers, from the top.
private struct CanopyUnfold: Layout {
    var open: CGFloat
    let index: Int?
    let drawer: CanopyLogDrawer

    var animatableData: CGFloat {
        get { open }
        set { open = newValue }
    }

    /// The list makes room for a row's last line of text, even one that is cut off here.
    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGFloat? { nil }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(.init(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: index.map { drawer.height(of: $0, natural: size.height, open: open) } ?? size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: .init(width: bounds.width, height: nil))
    }
}

/// A row's slice of the card, whose corners stay at the edge of the drawer while it moves.
private nonisolated struct CanopyCardSlice: Shape {
    var open: CGFloat
    /// The first log under this row.
    let next: Int
    let drawer: CanopyLogDrawer

    var animatableData: CGFloat {
        get { open }
        set { open = newValue }
    }

    func path(in rect: CGRect) -> Path {
        // Starts well above, so a row shorter than the corners shows only their end.
        let below = drawer.below(next, open: open)
        let card = CGRect(x: rect.minX, y: rect.minY - 60, width: rect.width, height: rect.height + 60 + below)
        let radius: CGFloat = drawer.endsCard ? 22 : 0
        return UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous).path(in: card)
    }
}

extension View {
    /// A row of a meal's card that belongs to a food with several logs.
    func canopyUnfoldingCardRow(isOpen: Bool, log index: Int? = nil, of count: Int, endsCard: Bool) -> some View {
        modifier(CanopyUnfoldingRow(isOpen: isOpen, index: index, drawer: .init(count: count, endsCard: endsCard)))
    }
}

/// Where a row sits in a card of foods to pick from.
enum CanopyCardPlace {
    /// The top of a card without a heading.
    case first
    /// Under the card's heading or another row.
    case middle
    case last
    /// A card of its own, without a heading.
    case alone
}

extension View {
    /// Draws this row's piece of a card that a `CanopyFoodHeading` starts.
    /// `highlight` fills a rounded box behind a picked food.
    func canopyCardRow(_ place: CanopyCardPlace, vertical: CGFloat = 6, highlight: Color = .clear) -> some View {
        let starts = place == .alone || place == .first
        let ends = place == .alone || place == .last
        let gap: CGFloat = starts ? 12 : 0
        // Clear of the card's rounded corners.
        let top: CGFloat = starts ? 6 : 0
        let bottom: CGFloat = ends ? 6 : 0
        let topRadius: CGFloat = starts ? 22 : 0
        let bottomRadius: CGFloat = ends ? 22 : 0
        return listRowInsets(EdgeInsets(top: gap + top + vertical, leading: 26, bottom: vertical + bottom, trailing: 26))
            .listRowSeparator(.hidden)
            .listRowBackground(
                UnevenRoundedRectangle(
                    topLeadingRadius: topRadius,
                    bottomLeadingRadius: bottomRadius,
                    bottomTrailingRadius: bottomRadius,
                    topTrailingRadius: topRadius,
                    style: .continuous
                )
                .fill(Canopy.mealCard)
                // Reaches a little under the next row, so no line shows between them.
                .padding(.bottom, ends ? 0 : -1)
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(highlight)
                        .padding(.horizontal, 6)
                        .padding(.top, top + 1.5)
                        .padding(.bottom, bottom + 1.5)
                }
                .padding(.top, gap)
                .padding(.horizontal, 10)
            )
    }
}

private struct CanopyMealSheet: View {
    let meal: CanopyMealNutrients

    @State private var height: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Longer lists scroll, and can be pulled up to the full screen.
    private static let tallest: CGFloat = 560

    init(meal: CanopyMealNutrients) {
        self.meal = meal
        _height = State(initialValue: 110 + CGFloat(meal.amounts.count) * 52)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(meal.meal.title)
                        .font(.headline)
                        .foregroundStyle(Canopy.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(Text(meal.calories.formatted()).foregroundStyle(Canopy.ink).fontWeight(.semibold)) calories")
                        .monospacedDigit()
                        .foregroundStyle(Canopy.secondary)
                }
                .padding(.bottom, 12)
                ForEach(meal.amounts) { row($0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
        .canopyShortSheet()
    }

    private var detents: Set<PresentationDetent> {
        if typeSize.isAccessibilitySize { return [.large] }
        return height > Self.tallest ? [.height(Self.tallest), .large] : [.height(height)]
    }

    private func row(_ amount: CanopyMealNutrients.Amount) -> some View {
        let isOver = amount.nutrient.isOver(amount.total, goal: amount.goal)
        let total = Text(amount.total.formatted())
            .foregroundStyle(isOver ? Canopy.overText : Canopy.ink)
            .fontWeight(.semibold)
        return VStack(alignment: .leading, spacing: 7) {
            CanopyStackingRow(alignment: .firstTextBaseline, spacing: 12) {
                Text(amount.nutrient.name)
                    .fontWeight(.medium)
                    .foregroundStyle(Canopy.ink)
                CanopyRowSpacer(minLength: 0)
                Text("\(total) of \(amount.goal.formatted()) \(amount.nutrient.unit)")
                    .monospacedDigit()
                    .foregroundStyle(Canopy.secondary)
            }
            CanopyBar(
                progress: Double(amount.total) / Double(max(amount.goal, 1)),
                color: Canopy.nutrient(amount.nutrient.key), track: Canopy.fill, showsOver: isOver, surface: .clear
            )
            .accessibilityHidden(true)
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}
