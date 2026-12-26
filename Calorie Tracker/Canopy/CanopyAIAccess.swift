import SwiftUI

/// Whether AI runs on this iPhone or online.
@Observable
final class CanopyAIAccess {
    static let shared = CanopyAIAccess()

    /// Shown over the whole app.
    var notice: CanopyAINotice?
    /// What this iPhone can do by itself.
    var phone: OnDeviceFoodEstimator.Support { OnDeviceFoodEstimator.support }

    private init() {}

    /// Whether to estimate on this iPhone right now, for want of a connection.
    func runsHere() async -> Bool {
        guard phone == .ready, AIJobAPI.sharedDefaults?.bool(forKey: AIJobAPI.offlineKey) == true else { return false }
        return await AIJobAPI.isOffline()
    }
}

/// Something to know about AI, shown over whatever is on screen.
enum CanopyAINotice: Identifiable {
    case unreadableLabel(retake: () -> Void, type: () -> Void)
    case unreadableNumbers(type: () -> Void, describe: () -> Void)
    case unclearPhoto(describe: () -> Void, retake: () -> Void)

    var id: String {
        switch self {
        case .unreadableLabel: "label"
        case .unreadableNumbers: "numbers"
        case .unclearPhoto: "photo"
        }
    }
}

/// A short message with one thing to do and a way past it.
struct CanopyAINoticeSheet: View {
    let notice: CanopyAINotice
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch notice {
        case let .unreadableLabel(retake, type):
            page("Couldn’t read this label", "Hold the phone closer, with the label flat and in good light.",
                 "Take another photo", { leave(for: retake) }, "Type it in") { leave(for: type) }
        case let .unreadableNumbers(type, describe):
            page("Couldn’t read these numbers", "Type them in, or describe the meal.",
                 "Type it in", { leave(for: type) }, "Describe it") { leave(for: describe) }
        case let .unclearPhoto(describe, retake):
            page("Couldn’t tell what this is", "Try describing the meal, or take a photo from closer up.",
                 "Describe it", { leave(for: describe) }, "Take another photo") { leave(for: retake) }
        }
    }

    /// What comes next may open over the app too, which waits for this to be gone.
    private func leave(for next: @escaping () -> Void) {
        dismiss()
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            next()
        }
    }

    private func page(
        _ title: String, _ detail: String, _ main: String, _ onMain: @escaping () -> Void, _ other: String, onOther: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(Canopy.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .foregroundStyle(Canopy.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
                .padding(.bottom, 22)
            Button(action: onMain) {
                Text(main).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .canopyTap(.glassProminent)
            .tint(Canopy.button)
            Button { if let onOther { onOther() } else { dismiss() } } label: {
                Text(other).font(.headline).foregroundStyle(Canopy.pickedText).frame(maxWidth: .infinity, minHeight: 50)
                    .contentShape(.rect)
            }
            .canopyTap(.plain)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 20)
        .padding(.top, 32)
        .canopySheetFit()
    }
}

// MARK: - Pieces

/// Says that this iPhone made the numbers.
enum CanopyPhoneSource {
    case estimate
}

struct CanopyPhoneSourceRow: View {
    let source: CanopyPhoneSource

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Estimated on this iPhone").foregroundStyle(Canopy.ink)
            Text("Less accurate, so check the amounts").font(.subheadline).foregroundStyle(Canopy.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func canopyAINotice(_ notice: Binding<CanopyAINotice?>) -> some View {
        canopySheet(item: notice) { CanopyAINoticeSheet(notice: $0) }
    }

    /// Makes a sheet as tall as what's in it.
    func canopySheetFit() -> some View { modifier(CanopySheetFit()) }
}

private struct CanopySheetFit: ViewModifier {
    @State private var height: CGFloat = 400
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(height)])
    }
}
