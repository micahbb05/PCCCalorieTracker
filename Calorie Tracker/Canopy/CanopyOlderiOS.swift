import AVFoundation
import SwiftUI

// Canopy before iOS 26, which has no glass. Each piece here is the system's own on iOS 26 and later, exactly as if it were
// used directly, and a plain style before that.

/// The kinds of glass used in Canopy.
enum CanopyGlass {
    case regular
    /// Moves under a finger.
    case interactive
    /// Frosted with the page color, enough to read on.
    case page
    /// None at all, without changing what the view is.
    case identity

    @available(iOS 26.0, *)
    var system: Glass {
        switch self {
        case .regular: .regular
        case .interactive: .regular.interactive()
        case .page: .regular.tint(Canopy.background.opacity(0.4))
        case .identity: .identity
        }
    }

    fileprivate var plain: AnyShapeStyle {
        switch self {
        case .regular, .interactive: AnyShapeStyle(.regularMaterial)
        case .page: AnyShapeStyle(.thickMaterial)
        case .identity: AnyShapeStyle(.clear)
        }
    }
}

extension View {
    @ViewBuilder
    func canopyGlass<S: InsettableShape>(_ glass: CanopyGlass = .regular, in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(glass.system, in: shape)
        } else {
            background(glass.plain, in: shape)
                .overlay { shape.strokeBorder(.primary.opacity(glass == .identity ? 0 : 0.1), lineWidth: 0.5).allowsHitTesting(false) }
        }
    }

    /// The glass button style. `shape` is only for before iOS 26; set the border shape as usual too.
    @ViewBuilder
    func canopyGlassButton(_ shape: ButtonBorderShape = .capsule) -> some View {
        if #available(iOS 26.0, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.bordered).canopyPlainGlassButton(shape)
        }
    }

    /// The glass button style, with a light tap felt when the button is used.
    @ViewBuilder
    func canopyGlassTap() -> some View {
        if #available(iOS 26.0, *) {
            canopyTap(.glass)
        } else {
            canopyTap(.bordered).canopyPlainGlassButton(.capsule)
        }
    }

    /// The main button's style, with a light tap felt when the button is used.
    @ViewBuilder
    func canopyProminentTap() -> some View {
        if #available(iOS 26.0, *) {
            canopyTap(.glassProminent)
        } else {
            canopyTap(.borderedProminent).buttonBorderShape(.capsule)
        }
    }

    /// The main button's style, for a button that brings its own touch feedback.
    @ViewBuilder
    func canopyProminentButton() -> some View {
        if #available(iOS 26.0, *) {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        }
    }

    /// Gray with black or white words, and something behind it, as these often float over a page or the camera.
    private func canopyPlainGlassButton(_ shape: ButtonBorderShape) -> some View {
        buttonBorderShape(shape).tint(.primary).background(.regularMaterial, in: shape)
    }

    /// A bar at the bottom that rows scroll behind.
    @ViewBuilder
    func canopyBottomBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        if #available(iOS 26.0, *) {
            safeAreaBar(edge: .bottom, content: bar)
        } else {
            safeAreaInset(edge: .bottom, content: bar)
        }
    }

    /// No blur where rows scroll under the top bar. There is none before iOS 26.
    @ViewBuilder
    func canopyNoTopEdgeEffect() -> some View {
        if #available(iOS 26.0, *) { scrollEdgeEffectHidden(true, for: .top) } else { self }
    }

    /// A see-through top bar with light words. Before iOS 26 the words only turn light on a bar whose background shows.
    @ViewBuilder
    func canopyClearBar() -> some View {
        if #available(iOS 26.0, *) {
            toolbarBackground(.hidden, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
        } else {
            toolbarBackground(Color.clear, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
        }
    }

    /// The top bar of a page with a navy header.
    @ViewBuilder
    func canopyHeadBar(isSolid: Bool) -> some View {
        if #available(iOS 26.0, *) {
            toolbarBackgroundVisibility(isSolid ? .visible : .hidden, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
        } else {
            toolbarBackground(Canopy.head, for: .navigationBar)
                .toolbarBackgroundVisibility(.visible, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
        }
    }

    /// Work in progress, over the tabs on iOS 26. Before that each tab shows it with `canopyOlderAccessory`.
    @ViewBuilder
    func canopyTabAccessory<Bar: View>(isShown: Bool, @ViewBuilder _ bar: () -> Bar) -> some View {
        if #available(iOS 26.1, *) {
            tabViewBottomAccessory(isEnabled: isShown, content: bar)
        } else {
            self
        }
    }

    /// Work in progress, inside a tab so that its rows end above it. Does nothing where `canopyTabAccessory` works.
    @ViewBuilder
    func canopyOlderAccessory<Bar: View>(isShown: Bool, @ViewBuilder _ bar: () -> Bar) -> some View {
        if #available(iOS 26.1, *) {
            self
        } else {
            modifier(CanopyOlderAccessory(isShown: isShown, bar: bar()))
        }
    }
}

extension ToolbarContent {
    /// Without the glass that iOS 26 puts behind what is in a bar.
    @ToolbarContentBuilder
    func canopyNoBarGlass() -> some ToolbarContent {
        if #available(iOS 26.0, *) { sharedBackgroundVisibility(.hidden) } else { self }
    }
}

/// Glass shapes drawn together, so they can blend.
struct CanopyGlassGroup<Content: View>: View {
    var spacing: CGFloat?
    @ViewBuilder let content: Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

private struct CanopyOlderAccessory<Bar: View>: ViewModifier {
    let isShown: Bool
    let bar: Bar
    @Environment(\.canopyPad) private var pad

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            // An iPad has its own.
            if isShown, pad == nil {
                bar
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .canopyGlass(in: .capsule)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
        }
    }
}

/// A page's title with a line under it. Before iOS 26 the bar has no place for that line, so both take the title's.
struct CanopySubtitle: ViewModifier {
    let title: String
    let text: String?
    let live: (() -> String?)?
    @Environment(\.canopyPad) private var pad

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.navigationSubtitle(text.map { live?() ?? $0 } ?? "")
        } else {
            content.toolbar {
                // An iPad has its tabs there.
                if pad == nil {
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 0) {
                            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                            if let text, case let line = live?() ?? text, !line.isEmpty {
                                Text(line).font(.caption).foregroundStyle(.white.opacity(0.75)).monospacedDigit()
                            }
                        }
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    }
                }
            }
        }
    }
}

extension AVCapturePhotoOutput {
    /// The picture comes up sooner when it doesn't wait for photo capture to be ready.
    func canopyDeferStart() {
        if #available(iOS 26.0, *), isDeferredStartSupported { isDeferredStartEnabled = true }
    }
}
