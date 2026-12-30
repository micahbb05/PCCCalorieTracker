import SwiftUI

/// The camera screens share one look: the picture edge to edge, with a few glass controls over it.
extension View {
    func canopyCameraChrome() -> some View {
        navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarVisibility(.hidden, for: .tabBar)
            .canopyAlwaysDark()
    }
}

/// The page over the app that takes photos or scans.
enum CanopyCameraPage: Identifiable {
    case photo(PlateImagePickerView.Source), barcode

    /// The same for both, so that changing one for the other keeps the page open.
    var id: Int { 0 }
}

/// The buttons a camera grows out of, and shrinks back into when it closes. Opening this way is also what lets a
/// page that fills the screen be swiped down to close.
enum CanopyCameraButton: Hashable { case photo, barcode }

extension EnvironmentValues {
    @Entry var canopyCameraZoom: Namespace.ID?
}

extension View {
    func canopyCameraSource(_ button: CanopyCameraButton) -> some View { modifier(CanopyCameraSource(button: button)) }
}

private struct CanopyCameraSource: ViewModifier {
    let button: CanopyCameraButton
    @Environment(\.canopyCameraZoom) private var zoom

    func body(content: Content) -> some View {
        if let zoom { content.matchedTransitionSource(id: button, in: zoom) } else { content }
    }
}

/// Stands where the plus is, as a page can't grow out of a tab itself.
struct CanopyPlusCameraSource: View {
    @Environment(\.canopyCameraZoom) private var zoom

    var body: some View {
        Color.clear
            .overlay(alignment: .bottomTrailing) {
                if let zoom {
                    // Anything fully clear is left out of the transition.
                    Circle()
                        .fill(.white.opacity(0.01))
                        .frame(width: CanopyPlusLabel.buttonSize, height: CanopyPlusLabel.buttonSize)
                        .matchedTransitionSource(id: CanopyCameraButton.photo, in: zoom) {
                            $0.clipShape(.rect(cornerRadius: CanopyPlusLabel.buttonSize / 2))
                        }
                        .padding(21)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct CanopyLightButton: View {
    @Binding var isOn: Bool

    var body: some View {
        Button(isOn ? "Turn light off" : "Turn light on", systemImage: isOn ? "bolt.fill" : "bolt.slash.fill") {
            Haptics.impact(.light)
            isOn.toggle()
        }
        .tint(isOn ? .yellow : .white)
    }
}

/// Stands in for the picture when there is no camera to show.
struct CanopyCameraUnavailable: View {
    let isDenied: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 16) {
            Text(isDenied ? "Camera access is off" : "No camera available")
                .font(.headline)
                .foregroundStyle(.white)
            if isDenied {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .canopyTap(.glass)
                .buttonBorderShape(.capsule)
            }
        }
    }
}

/// Shows on any picture, light or dark.
struct CanopyCameraSpinner: View {
    var body: some View {
        ProgressView()
            .controlSize(.large)
            .tint(.white)
            .frame(width: 72, height: 72)
            .background(.black.opacity(0.45), in: .circle)
    }
}

/// One line to write to AI, with send beside it.
struct CanopyNoteBar: View {
    let placeholder: String
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    let sendLabel: String
    var canSend = true
    /// What the keyboard's return key does.
    let onReturn: () -> Void
    let onSend: () -> Void

    static let height: CGFloat = 48

    @Environment(\.colorScheme) private var colorScheme
    private var promptColor: Color { colorScheme == .dark ? .white.opacity(0.75) : Canopy.secondary }

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField(placeholder, text: $text, prompt: Text(placeholder).foregroundStyle(promptColor), axis: .vertical)
                .canopyKeyboardMatchesPhone()
                .foregroundStyle(colorScheme == .dark ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .lineLimit(1...4)
                .focused(isFocused)
                .submitLabel(.done)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(minHeight: Self.height)
                // Behind the field, not on it: glass makes a field dark, and its keyboard with it.
                .background { Color.clear.glassEffect(.regular.interactive(), in: .rect(cornerRadius: Self.height / 2)) }
                .onChange(of: text) { _, new in
                    // A field that grows takes return as a new line.
                    guard new.contains("\n") else { return }
                    text = new.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                    onReturn()
                }
            Button(action: onSend) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: Self.height, height: Self.height)
                    .background(Canopy.button, in: .circle)
                    .contentShape(.circle)
            }
            .canopyTap(.plain)
            .disabled(!canSend)
            .opacity(canSend ? 1 : 0.4)
            .accessibilityLabel(sendLabel)
        }
    }
}

/// Four rounded corner marks around the area to line up.
struct CanopyCorners: Shape {
    let length: CGFloat
    static let radius: CGFloat = 28

    func path(in rect: CGRect) -> Path {
        let radius = Self.radius
        var path = Path()
        for (corner, x, y) in [
            (CGPoint(x: rect.minX, y: rect.minY), 1.0, 1.0),
            (CGPoint(x: rect.maxX, y: rect.minY), -1.0, 1.0),
            (CGPoint(x: rect.maxX, y: rect.maxY), -1.0, -1.0),
            (CGPoint(x: rect.minX, y: rect.maxY), 1.0, -1.0),
        ] {
            path.move(to: CGPoint(x: corner.x, y: corner.y + y * (radius + length)))
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + y * radius))
            path.addQuadCurve(to: CGPoint(x: corner.x + x * radius, y: corner.y), control: corner)
            path.addLine(to: CGPoint(x: corner.x + x * (radius + length), y: corner.y))
        }
        return path
    }
}
