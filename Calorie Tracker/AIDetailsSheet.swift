import SwiftUI

/// The running AI job the user is adding details to.
struct AIDetailsRequest: Identifiable {
    let id: String
}

/// Asks for anything a photo can't show, and hands it to AI.
struct AIDetailsSheet: View {
    let title: String
    /// Shows which photo the details are for, when more than one may be running.
    var loadPhoto: (() async -> Data?)?
    let onSend: (String) -> Void

    @State private var text = ""
    @State private var photo: UIImage?
    @State private var barHeight: CGFloat = 92
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    private var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Group {
            if AppUI.isCanopy {
                noteBar
            } else {
                NavigationStack {
                    Form { fields }
                        .navigationTitle(title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Cancel") { dismiss() }
                            }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Send", action: send).disabled(trimmedText.isEmpty)
                            }
                        }
                }
                .tint(AppTheme.accent)
                .presentationDetents([.medium, .large])
            }
        }
        .task {
            isFocused = true
            if let data = await loadPhoto?() { photo = UIImage(data: data) }
        }
    }

    /// Only the line to write on, resting on the keyboard.
    private var noteBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            if let photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: CanopyNoteBar.height, height: CanopyNoteBar.height)
                    .clipShape(.rect(cornerRadius: 14, style: .continuous))
                    .accessibilityHidden(true)
            }
            CanopyNoteBar(
                placeholder: "It's turkey, not beef",
                text: $text,
                isFocused: $isFocused,
                sendLabel: "Send to AI",
                canSend: !trimmedText.isEmpty,
                onReturn: send,
                onSend: send
            )
        }
        .padding(.horizontal, 16)
        .padding(.top, 26)
        .padding(.bottom, 14)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { barHeight = $0 }
        .presentationDetents([.height(barHeight)])
        .presentationDragIndicator(.visible)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private var fields: some View {
        HStack(alignment: .top, spacing: 12) {
            if let photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 64, height: 64)
                    .clipShape(.rect(cornerRadius: 12))
                    .accessibilityHidden(true)
            }
            TextField("It's turkey, not beef. I ate half.", text: $text, axis: .vertical)
                .lineLimit(3...8)
                .focused($isFocused)
                .accessibilityLabel("Details for AI")
        }
        Text("Add what a photo can't show, such as ingredients, how it was cooked, the brand or how much you ate.")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    private func send() {
        guard !trimmedText.isEmpty else { return }
        Haptics.selection()
        onSend(trimmedText)
        dismiss()
    }
}
