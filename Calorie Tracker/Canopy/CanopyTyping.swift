import SwiftUI

// Ways to finish typing a number. The number pad has no key for it, so each page brings its own, in the look of the
// sheet that changes a food's amount.

enum CanopyKeyboard {
    static func hide() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    /// Selects what is in the box being typed in, so typing replaces it.
    static func selectAll() {
        UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
    }
}

extension View {
    func onKeyboardChange(_ action: @escaping (_ isUp: Bool) -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in action(true) }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in action(false) }
    }
}

/// The wide navy button that finishes typing.
struct CanopyTypingButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            CanopyActionText(title: title)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .canopyTap(.glassProminent)
        .tint(Canopy.button)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

/// A short sheet for setting a goal, like the one for a food's amount: it rests on the keyboard, with Done under the number.
struct CanopyAmountSheet<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    @State private var height: CGFloat = 320
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // Too tall to sit above the keyboard whole, so it scrolls with Done always in reach.
                ScrollView { controls.padding(.top, 26) }
                    .scrollBounceBehavior(.basedOnSize)
                    .safeAreaInset(edge: .bottom) { done.padding(.vertical, 12) }
                    .presentationDetents([.large])
            } else {
                VStack(spacing: 18) {
                    controls
                    done
                }
                .padding(.top, 26)
                .padding(.bottom, 12)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
                .presentationDetents([.height(height)])
            }
        }
        .environment(\.isInCanopyAmountSheet, true)
        .tint(Canopy.accent)
        .presentationDragIndicator(.visible)
        .canopyShortSheet()
        .closesFromTopWhileTyping()
    }

    private var controls: some View {
        VStack(spacing: 18) {
            Text(title)
                .font(.headline)
                .foregroundStyle(Canopy.ink)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(.horizontal, 20)
    }

    /// The number saves itself as the sheet closes.
    private var done: some View {
        CanopyTypingButton(title: "Done") { dismiss() }
            .padding(.horizontal, 20)
    }
}

extension EnvironmentValues {
    /// In a `CanopyAmountSheet`, where typing usually ends because the sheet is closing.
    @Entry var isInCanopyAmountSheet = false
}

/// A page with several boxes to fill in. While typing, Next goes to the one after and Done puts the keyboard away.
struct CanopyTypingPage<Field: Hashable, Content: View>: View {
    let order: [Field]
    /// The id of the row a box is in.
    let row: (Field) -> Field
    @ViewBuilder let content: (FocusState<Field?>.Binding) -> Content

    @FocusState private var focus: Field?

    private var next: Field? {
        guard let focus, let index = order.firstIndex(of: focus), index + 1 < order.count else { return nil }
        return order[index + 1]
    }

    var body: some View {
        ScrollViewReader { page in
            content($focus)
                .onChange(of: focus) { _, field in
                    guard let field else { return }
                    Task {
                        // Waits for the keyboard and the buttons, which otherwise end up against the box.
                        try? await Task.sleep(for: .milliseconds(350))
                        if focus == field { withAnimation(.snappy) { page.scrollTo(row(field), anchor: .center) } }
                    }
                }
        }
        .safeAreaBar(edge: .bottom) {
            if focus != nil {
                HStack(spacing: 10) {
                    if let next {
                        Button { focus = next } label: {
                            Text("Next")
                                .font(.headline)
                                .foregroundStyle(Canopy.ink)
                                .frame(minWidth: 40)
                                .padding(.vertical, 6)
                        }
                        .canopyTap(.glass)
                        .transition(.opacity)
                    }
                    CanopyTypingButton(title: "Done") { focus = nil }
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
                .transition(.opacity)
            }
        }
        .animation(.snappy, value: focus)
        .onChange(of: focus) { _, field in
            guard field != nil else { return }
            Task {
                // A tap places the cursor after focus arrives.
                try? await Task.sleep(for: .milliseconds(50))
                if focus == field { CanopyKeyboard.selectAll() }
            }
        }
    }
}

/// A number at the end of a row, in the blue of amounts that can be changed. Tapping it opens the sheet for it.
struct CanopyAmountRow: View {
    let title: String
    let unit: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            CanopyRow(
                title: title,
                liveValue: Text("\(value.formatted(.number.precision(.fractionLength(0)))) cal").foregroundStyle(Canopy.accent)
            ) { EmptyView() }
        }
        .canopyTap(.plain)
        .sheet(isPresented: $isOpen) {
            CanopyAmountSheet(title: title) {
                CanopyGoalAmount(title: title, unit: unit, value: $value, range: range, step: step)
            }
        }
    }
}

// MARK: - Keyboard colour

extension EnvironmentValues {
    /// The phone's own light or dark, inside parts that are always drawn dark.
    @Entry fileprivate var phoneColorScheme: ColorScheme?
}

extension View {
    /// Draws a part dark in light mode too, like the navy header.
    func canopyAlwaysDark() -> some View { modifier(CanopyAlwaysDark()) }

    /// Gives a field the phone's light or dark keyboard. Goes right on the field, which otherwise asks for a dark
    /// one wherever its surroundings are always dark. Its colours have to be set outside this.
    func canopyKeyboardMatchesPhone() -> some View { modifier(CanopyKeyboardMatchesPhone()) }
}

private struct CanopyAlwaysDark: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.phoneColorScheme) private var phone

    func body(content: Content) -> some View {
        content
            .environment(\.colorScheme, .dark)
            .environment(\.phoneColorScheme, phone ?? colorScheme)
    }
}

private struct CanopyKeyboardMatchesPhone: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.phoneColorScheme) private var phone

    func body(content: Content) -> some View {
        if let phone, colorScheme == .dark {
            content
                // The cursor stays the light blue that shows on navy.
                .tint(Canopy.arc)
                .environment(\.colorScheme, phone)
        } else {
            content
        }
    }
}
