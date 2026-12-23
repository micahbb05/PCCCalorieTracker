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
}
