import SwiftUI

// Foods from AI open in a card over the page on an iPad, only as tall as what is on it. A food opened from the card
// turns the card to that food, so nothing opens on top of it. iPhones keep a page that fills the screen.

/// Only the review list sizes the card, so pushing or popping the editor keeps the bottom bar in place.
@Observable
final class CanopyCard {
    static var isUsed: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    var height: CGFloat = 620
}

extension EnvironmentValues {
    /// Nil outside a card.
    @Entry var canopyCard: CanopyCard?
}

extension View {
    /// Fills an iPhone, or opens as a card on an iPad.
    @ViewBuilder
    func canopyReviewCover(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> some View) -> some View {
        if AppUI.isCanopy, CanopyCard.isUsed {
            sheet(isPresented: isPresented, content: content)
        } else {
            fullScreenCover(isPresented: isPresented, content: content)
        }
    }

    /// Sizes the sheet around this to what is in it.
    @ViewBuilder
    func canopyCard(_ card: CanopyCard?) -> some View {
        if let card {
            environment(\.canopyCard, card)
                // Shorter where the iPad is, so the button at the bottom always shows.
                .frame(minHeight: 0, idealHeight: card.height, maxHeight: .infinity)
                .presentationSizing(.form.fitted(horizontal: false, vertical: true))
                // It holds an answer that hasn't been logged, so only its X closes it.
                .interactiveDismissDisabled()
        } else {
            self
        }
    }

    /// Tells the card how tall this page's rows, header and button are together.
    func canopyCardHeight(_ report: @escaping (CGFloat) -> Void) -> some View {
        onScrollGeometryChange(for: CGFloat?.self) { geometry in
            let insets = geometry.contentInsets
            // The keyboard is part of the space below too.
            return insets.bottom > 160 ? nil : (geometry.contentSize.height + insets.top + insets.bottom).rounded(.up)
        } action: { _, height in
            if let height { report(height) }
        }
    }

    /// Opens a food in the same card, or in a sheet where there is no card.
    func canopyCardPage<Item: Identifiable, Page: View>(
        item: Binding<Item?>, @ViewBuilder page: @escaping (Item) -> Page
    ) -> some View {
        modifier(CanopyCardPages(item: item, page: page))
    }
}

private struct CanopyCardPages<Item: Identifiable, Page: View>: ViewModifier {
    @Binding var item: Item?
    @ViewBuilder let page: (Item) -> Page
    @Environment(\.canopyCard) private var card

    func body(content: Content) -> some View {
        if let card {
            content
                .canopyCardHeight { card.height = $0 }
                .navigationDestination(isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } })) {
                    if let item {
                        CanopyCardPage { page(item) }
                            .id(item.id)
                    }
                }
        } else {
            content.canopySheet(item: $item) { item in CanopySheet { page(item) } }
        }
    }
}

/// A page inside the card, with a way back that asks first when something would be lost.
private struct CanopyCardPage<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var hasChanges = false
    @State private var isConfirmingDiscard = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        content
            .environment(\.canopyHasUnsavedChanges, $hasChanges)
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back", systemImage: "chevron.backward") {
                        Haptics.impact(.light)
                        if hasChanges { isConfirmingDiscard = true } else { dismiss() }
                    }
                }
            }
            .alert("Discard changes?", isPresented: $isConfirmingDiscard) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
    }
}
