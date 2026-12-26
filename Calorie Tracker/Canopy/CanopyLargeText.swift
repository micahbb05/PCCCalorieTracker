import SwiftUI

// Layouts for the accessibility text sizes (Settings › Accessibility › Larger Text). At every other size these
// pieces are the plain rows and controls they replace, so the usual look never changes.

/// A row that becomes a column at accessibility text sizes.
struct CanopyStackingRow<Content: View>: View {
    var alignment: VerticalAlignment = .center
    var spacing: CGFloat?
    var stackedAlignment: HorizontalAlignment = .leading
    var stackedSpacing: CGFloat = 4
    @ViewBuilder let content: Content

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: stackedAlignment, spacing: stackedSpacing) { content }
                .frame(maxWidth: .infinity, alignment: Alignment(horizontal: stackedAlignment, vertical: .center))
        } else {
            HStack(alignment: alignment, spacing: spacing) { content }
        }
    }
}

/// The space between the ends of a `CanopyStackingRow`, gone once it stacks.
struct CanopyRowSpacer: View {
    var minLength: CGFloat?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if !typeSize.isAccessibilitySize { Spacer(minLength: minLength) }
    }
}

/// Two ends of a line, or one above the other when they don't fit. For accessibility text sizes.
struct CanopyFittingRow<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                // Only shown when both fit, so rounding must not wrap a word.
                leading.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 16)
                trailing.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 2) {
                leading
                trailing
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The usual label, except that long titles wrap beside their icon at accessibility sizes instead of under it.
struct CanopyWrappingLabel: LabelStyle {
    @Environment(\.dynamicTypeSize) private var typeSize

    func makeBody(configuration: Configuration) -> some View {
        if typeSize.isAccessibilitySize {
            HStack(spacing: 12) {
                configuration.icon
                configuration.title.multilineTextAlignment(.leading)
            }
        } else {
            Label(configuration)
        }
    }
}

extension View {
    /// Segments keep small text at every size, so accessibility sizes get a menu, whose text grows.
    func canopySegmented() -> some View { modifier(CanopySegmented()) }

    /// A header's big number. It grows with the words around it only at accessibility sizes.
    func canopyBigNumber(_ size: CGFloat, design: Font.Design = .default) -> some View {
        modifier(CanopyBigNumber(size: size, design: design))
    }

    /// A sheet sized for a short control opens taller at accessibility sizes, and can fill the screen.
    func canopyDetents(_ detents: Set<PresentationDetent>) -> some View { modifier(CanopyDetents(detents: detents)) }

    /// Limits the lines of text except at accessibility sizes, where it wraps instead of being cut off.
    func canopyLineLimit(_ lines: Int) -> some View { modifier(CanopyLineLimit(lines: lines)) }
}

private struct CanopySegmented: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if typeSize.isAccessibilitySize {
            content
                .pickerStyle(.menu)
                .tint(colorScheme == .dark ? Canopy.arc : Canopy.accent)
                // Centred on navy, in line with the rows on white.
                .frame(maxWidth: .infinity, alignment: colorScheme == .dark ? .center : .leading)
        } else {
            content.pickerStyle(.segmented)
        }
    }
}

private struct CanopyBigNumber: ViewModifier {
    let size: CGFloat
    let design: Font.Design
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    func body(content: Content) -> some View {
        if typeSize.isAccessibilitySize {
            content
                .font(.system(size: min(size * scale, 84), weight: .semibold, design: design))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        } else {
            content.font(.system(size: size, weight: .semibold, design: design))
        }
    }
}

private struct CanopyDetents: ViewModifier {
    let detents: Set<PresentationDetent>
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content.presentationDetents(typeSize.isAccessibilitySize ? [.medium, .large] : detents)
    }
}

private struct CanopyLineLimit: ViewModifier {
    let lines: Int
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content.lineLimit(typeSize.isAccessibilitySize ? nil : lines)
    }
}

/// Centres text that only wraps at accessibility sizes. Centring a single line would nudge it by a fraction of a point.
private struct CanopyCenteredText: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content.multilineTextAlignment(typeSize.isAccessibilitySize ? .center : .leading)
    }
}

extension View {
    func canopyCentered() -> some View { modifier(CanopyCenteredText()) }

    /// Boxes a menu on white at accessibility sizes, so it looks like something to tap.
    func canopyMenuBox() -> some View { modifier(CanopyMenuBox()) }
}

// MARK: - Simpler controls

private struct CanopyMenuBox: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        if typeSize.isAccessibilitySize {
            content
                .padding(.vertical, 6)
                .background(Canopy.fill, in: .rect(cornerRadius: 16, style: .continuous))
        } else {
            content
        }
    }
}

/// Shown only at accessibility text sizes.
struct CanopyLargeTextOnly<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize { content }
    }
}

/// Left out at accessibility text sizes, where something simpler takes its place.
struct CanopyUsualTextOnly<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if !typeSize.isAccessibilitySize { content }
    }
}

/// Wide minus and plus buttons under a number. They take the place of the small round ones and the ruler,
/// whose fine marks are hard to see and to drag.
struct CanopyLargeNudges<Minus: View, Plus: View>: View {
    @ViewBuilder let minus: Minus
    @ViewBuilder let plus: Plus

    var body: some View {
        HStack(spacing: 12) {
            minus
            plus
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(Canopy.accent)
        .buttonRepeatBehavior(.enabled)
    }

    static func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 30, weight: .bold))
            .frame(maxWidth: .infinity, minHeight: 52)
    }
}

/// The way to log food, at the top of a day. The plus in the tab bar stays small at every text size.
struct CanopyLogFoodButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        CanopyLargeTextOnly {
            Button(action: action) {
                HStack(spacing: 12) {
                    Image(systemName: "plus")
                    Text("Log food").lineLimit(1).minimumScaleFactor(0.6)
                }
                .font(.title3.weight(.bold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                .frame(maxWidth: .infinity, minHeight: 56)
            }
            .canopyTap(.glassProminent)
            .tint(Canopy.button)
            .accessibilityLabel(label)
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            .listRowSeparator(.hidden)
        }
    }
}

/// The meal on a food's page: a heading over its choices, or one line with a menu at accessibility text sizes.
struct CanopyMealRows: View {
    /// Nil when the foods go to different meals.
    @Binding var meal: MealGroup?
    var detail: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    init(meal: Binding<MealGroup?>, detail: String? = nil) { (_meal, self.detail) = (meal, detail) }
    init(meal: Binding<MealGroup>, detail: String? = nil) { self.init(meal: Binding(meal), detail: detail) }

    var body: some View {
        if typeSize.isAccessibilitySize {
            CanopyMealLine(meal: $meal, detail: detail)
        } else {
            CanopySectionTitle(title: "Meal", detail: detail)
            CanopyMealPicker(meal: $meal).listRowSeparator(.hidden)
        }
    }
}

struct CanopyMealLine: View {
    /// Nil when the foods go to different meals.
    @Binding var meal: MealGroup?
    var detail: String?

    init(meal: Binding<MealGroup?>, detail: String? = nil) { (_meal, self.detail) = (meal, detail) }
    init(meal: Binding<MealGroup>, detail: String? = nil) { self.init(meal: Binding(meal), detail: detail) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            CanopyFittingRow {
                Text("Meal").fontWeight(.medium).foregroundStyle(Canopy.ink)
            } trailing: {
                Picker("Meal", selection: $meal) {
                    if meal == nil { Text("Several").tag(MealGroup?.none) }
                    ForEach(MealGroup.logDisplayOrder) { Text($0.title).tag(Optional($0)) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(Canopy.accent)
            }
            if let detail { Text(detail).font(.subheadline).foregroundStyle(Canopy.secondary) }
        }
        .sensoryFeedback(.selection, trigger: meal)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
}
