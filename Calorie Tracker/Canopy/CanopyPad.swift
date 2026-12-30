import AVFoundation
import SwiftUI

// Canopy on an iPad. A page that fills the iPad gets `canopyPad`; sheets, narrow windows and iPhones don't, and keep
// the usual layout.

/// The room a page has on an iPad.
struct CanopyPad: Equatable {
    var width: CGFloat
    var height: CGFloat = 0

    /// The navy header beside the rows, when the iPad is on its side.
    static let paneWidth: CGFloat = 372
    /// Rows stop here, so a name and its number stay close enough to read together.
    static let columnWidth: CGFloat = 620
    /// For a page whose rows are in two columns.
    static let pageWidth: CGFloat = 860

    var isWide: Bool { width >= 960 }
    var isUpright: Bool { height > width }
    /// The calorie chart on Progress. Taller where it goes across the top of the page.
    var chartHeight: CGFloat { isUpright ? (isWide ? 240 : 170) : CanopyProgressChart.usualHeight }
    /// Beside a column of rows this wide.
    func margin(column: CGFloat, besidePane: Bool) -> CGFloat {
        max(((besidePane ? width - Self.paneWidth : width) - column) / 2, 0)
    }
    /// Left of anything that belongs with the rows.
    var paneInset: CGFloat { isWide ? Self.paneWidth : 0 }
}

extension EnvironmentValues {
    /// Nil except on a page that fills an iPad.
    @Entry var canopyPad: CanopyPad?
}

extension View {
    /// Measures the iPad for the pages inside.
    func canopyPadPages() -> some View { modifier(CanopyPadPages()) }

    /// Keeps something floating at the bottom, such as the bar that logs foods, over the rows and no wider than it needs.
    func canopyPadFloating() -> some View { modifier(CanopyPadFloating()) }
}

extension View {
    /// Fills a short sheet, which is glass otherwise. On an iPad it floats over navy and white at once, and glass shows both.
    @ViewBuilder
    func canopyShortSheet() -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad { presentationBackground(Canopy.card) } else { self }
    }
}

private struct CanopyPadPages: ViewModifier {
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var size = CGSize.zero

    private var pad: CanopyPad? {
        guard UIDevice.current.userInterfaceIdiom == .pad, widthClass == .regular else { return nil }
        return CanopyPad(width: size.width, height: size.height)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.canopyPad, pad)
            // The whole window, so the keyboard doesn't make an upright iPad look like one on its side.
            .background {
                Color.clear
                    .ignoresSafeArea()
                    .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
            }
    }
}

private struct CanopyPadFloating: ViewModifier {
    @Environment(\.canopyPad) private var pad

    func body(content: Content) -> some View {
        if let pad {
            content
                .frame(maxWidth: CanopyPad.columnWidth)
                .frame(maxWidth: .infinity)
                .padding(.leading, pad.paneInset)
        } else {
            content
        }
    }
}

/// Opens Settings, over the page on an iPad. There the tabs would take a pushed page's title's place, and hiding them
/// happens after the page has slid in, which makes it jump.
struct CanopySettingsButton: View {
    let push: () -> Void
    let openSheet: () -> Void
    @Environment(\.canopyPad) private var pad

    var body: some View {
        Button("Settings", systemImage: "gearshape") {
            // The same as the arrows between days.
            Haptics.selection()
            if pad == nil { push() } else { openSheet() }
        }
    }
}

/// Makes an iPad's tabs light on dark, as they sit on navy in light mode too. `toolbarColorScheme` only reaches the bar
/// at the bottom of an iPhone, so this sets the look of the bar itself. Without that bar it does nothing.
struct CanopyPadTabs: UIViewRepresentable {
    func makeUIView(context: Context) -> Finder { Finder() }
    func updateUIView(_ view: Finder, context: Context) { view.darken() }

    final class Finder: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            isUserInteractionEnabled = false
            darken()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            darken()
        }

        func darken() {
            guard UIDevice.current.userInterfaceIdiom == .pad else { return }
            // The bar is added after the pages, and again when the window changes size.
            Task { [weak self] in
                for wait in [0, 100, 600] {
                    try? await Task.sleep(for: .milliseconds(wait))
                    guard let window = self?.window else { return }
                    Self.bars(in: window).forEach { $0.overrideUserInterfaceStyle = .dark }
                }
            }
        }

        private static func bars(in view: UIView) -> [UIView] {
            if String(describing: type(of: view)).contains("FloatingTabBar") { return [view] }
            // Pages are deep, and the bar is never inside one.
            if view is UIScrollView { return [] }
            return view.subviews.flatMap(bars)
        }
    }
}

/// The day's gauge over its nutrients, or beside them on an upright iPad. An iPad's tabs take the place of the title,
/// so the day is named here.
struct CanopyDayHeader<Gauge: View, Nutrients: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder let gauge: Gauge
    @ViewBuilder let nutrients: Nutrients

    @Environment(\.canopyPad) private var pad
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let pad {
            VStack(spacing: 20) {
                VStack(spacing: 2) {
                    Text(title)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                        .contentTransition(.identity)
                        .accessibilityAddTraits(.isHeader)
                    if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(Canopy.headSecondary) }
                }
                .multilineTextAlignment(.center)
                if pad.isWide || typeSize.isAccessibilitySize {
                    VStack(spacing: 30) {
                        gauge
                        nutrients
                    }
                } else {
                    HStack(spacing: 44) {
                        gauge
                        nutrients
                    }
                }
            }
        } else {
            VStack(spacing: 24) {
                gauge
                nutrients
            }
        }
    }
}

/// Nutrients side by side, or one under another on an iPad.
struct CanopyHeaderNutrientStack<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.canopyPad) private var pad

    var body: some View {
        if pad == nil {
            CanopyStackingRow(alignment: .top, spacing: 20, stackedSpacing: 14) { content }
        } else {
            VStack(spacing: 20) { content }
        }
    }
}

/// Two columns of rows on an iPad, one after the other elsewhere.
struct CanopyPadColumns<First: View, Second: View>: View {
    @ViewBuilder let first: First
    @ViewBuilder let second: Second
    @Environment(\.canopyPad) private var pad
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if pad != nil, !typeSize.isAccessibilitySize {
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) { first }.frame(maxWidth: .infinity)
                VStack(spacing: 0) { second }.frame(maxWidth: .infinity)
            }
            .padding(.top, 6)
        } else {
            first
            second
        }
    }
}

/// Rounds the top of the rows where they meet the navy above, while they scroll under it.
struct CanopyPadCorners: View {
    var body: some View {
        HStack(spacing: 0) {
            Corner().fill(Canopy.head).frame(width: 28, height: 28)
            Spacer(minLength: 0)
            Corner().fill(Canopy.head).frame(width: 28, height: 28).scaleEffect(x: -1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Corner: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: rect.origin)
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                path.addArc(
                    center: CGPoint(x: rect.maxX, y: rect.maxY), radius: rect.width,
                    startAngle: .degrees(270), endAngle: .degrees(180), clockwise: true
                )
                path.closeSubpath()
            }
        }
    }
}

/// Turns a camera's picture with an iPad. An iPhone's pages stay upright, which is how the picture starts out.
final class CameraPictureTurner {
    private var watch: NSKeyValueObservation?

    /// Call when the picture comes on screen.
    func follow(_ scene: UIWindowScene?, layer: AVCaptureVideoPreviewLayer) {
        watch = nil
        guard UIDevice.current.userInterfaceIdiom == .pad, let scene else { return }
        turn(layer, in: scene)
        // Turning it right over changes no sizes, so layout alone would miss it.
        watch = scene.observe(\.effectiveGeometry) { [weak self, weak layer] scene, _ in
            MainActor.assumeIsolated {
                if let layer { self?.turn(layer, in: scene) }
            }
        }
    }

    func turn(_ layer: AVCaptureVideoPreviewLayer, in scene: UIWindowScene?) {
        guard UIDevice.current.userInterfaceIdiom == .pad, let scene, let connection = layer.connection else { return }
        let angle: CGFloat = switch scene.effectiveGeometry.interfaceOrientation {
        case .landscapeRight: 0
        case .landscapeLeft: 180
        case .portraitUpsideDown: 270
        default: 90
        }
        if connection.videoRotationAngle != angle, connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
    }
}
