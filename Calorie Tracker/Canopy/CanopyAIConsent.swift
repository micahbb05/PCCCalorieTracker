import SwiftUI
import UIKit

/// Asks before anything goes to Google's AI. Nothing is sent until the answer is yes, and a yes isn't asked for again.
@MainActor
enum AIConsentQuestion {
    private static var asking: [AIConsent: Task<Bool, Never>] = [:]

    /// Whether it may be sent, asking first if that was never allowed.
    @discardableResult
    static func allows(_ consent: AIConsent) async -> Bool {
        if consent.isAllowed { return true }
        // Several things can want it at once, such as shares that were waiting.
        if let task = asking[consent] { return await task.value }
        let task = Task { await ask(consent) }
        asking[consent] = task
        defer { asking[consent] = nil }
        return await task.value
    }

    /// The same for food, which this iPhone can sometimes estimate by itself. Nothing is sent then.
    static func allowsFood() async -> Bool {
        if AIConsent.food.isAllowed { return true }
        if await CanopyAIAccess.shared.runsHere() { return true }
        return await allows(.food)
    }

    /// Goes on right away when it's allowed, and otherwise once it is.
    static func beforeFood(_ action: @escaping () -> Void) {
        if AIConsent.food.isAllowed { return action() }
        Task { if await allowsFood() { action() } }
    }

    /// Nil while the app isn't on screen, where it can't be asked.
    static func allowsUpload() async -> Bool? {
        if AIConsent.food.isAllowed { return true }
        guard UIApplication.shared.applicationState == .active else { return nil }
        return await allows(.food)
    }

    /// Goes over whatever is on screen, since AI is also used from inside sheets.
    private static func ask(_ consent: AIConsent) async -> Bool {
        guard let top = await topScreen() else { return false }
        let isAllowed = await withCheckedContinuation { continuation in
            let answer = Answer(continuation)
            let page = UIHostingController(rootView: CanopyAIConsentPage(consent: consent, onAnswer: { isAllowed in
                // What comes next may open a page of its own, which waits for this one to be gone.
                top.dismiss(animated: true) { answer.give(isAllowed) }
            }, onClose: { answer.give(false) }))
            // Swiping it away is a no.
            page.presentationController?.delegate = answer
            page.view.backgroundColor = UIColor(Canopy.head)
            top.present(page, animated: true)
            if page.presentingViewController == nil { answer.give(false) }
        }
        consent.answer(isAllowed)
        SharingAnswers.record()
        return isAllowed
    }

    /// The page in front, once nothing is opening or closing.
    private static func topScreen() async -> UIViewController? {
        for _ in 0..<30 {
            let window = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }?.keyWindow
            var top = window?.rootViewController
            while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
            if let top, !top.isBeingPresented, !top.isBeingDismissed, top.presentedViewController == nil { return top }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    /// Hands over the answer once, however the page was closed.
    private final class Answer: NSObject, UIAdaptivePresentationControllerDelegate {
        private var continuation: CheckedContinuation<Bool, Never>?

        init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }

        func give(_ isAllowed: Bool) {
            continuation?.resume(returning: isAllowed)
            continuation = nil
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { give(false) }
    }
}

private struct CanopyAIConsentPage: View {
    let consent: AIConsent
    let onAnswer: (Bool) -> Void
    /// Closed without an answer, such as along with the page under it.
    let onClose: () -> Void
    @State private var hasAnswered = false

    var body: some View {
        NavigationStack {
            AlpinePage(progress: nil, title: title, detail: detail, note: nil) {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(parts, id: \.title) { part in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(part.title).font(.headline)
                            Text(part.detail).font(.subheadline).foregroundStyle(Canopy.headSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .background(.white.opacity(0.08), in: .rect(cornerRadius: 22))
                VStack(alignment: .leading, spacing: 4) {
                    Text(note)
                        .foregroundStyle(Canopy.headSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Link("Privacy policy", destination: URL(string: "https://calorie-tracker-364e3.web.app/privacy")!)
                        .foregroundStyle(Canopy.arc)
                }
                .font(.footnote)
            }
            .foregroundStyle(.white)
            .alpineBar {
                VStack(spacing: 0) {
                    AlpineAction(title: "Allow") { answer(true) }
                    Button("Not now") { answer(false) }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(.white)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                }
                .padding(.bottom, 10)
            }
        }
        .canopyAlwaysDark()
        .tint(Canopy.arc)
        .onDisappear { if !hasAnswered { onClose() } }
    }

    private func answer(_ isAllowed: Bool) {
        guard !hasAnswered else { return }
        hasAnswered = true
        onAnswer(isAllowed)
    }

    private var title: String {
        switch consent {
        case .food: "Use Google’s AI for photos and meals?"
        case .week: "Send your recent weeks to Google’s AI?"
        }
    }

    private var detail: String {
        switch consent {
        case .food: "It works out the food and calories from a photo or a few words."
        case .week: "It reads them to write about how your week went."
        }
    }

    private var parts: [(title: String, detail: String)] {
        switch consent {
        case .food: [
            ("What’s sent", "The photo, words or recipe you give it, and anything you add about them."),
            ("What isn’t", "Your name, the rest of your log, and anything from Apple Health."),
            ("Without it", "You can still search foods, scan barcodes and enter food yourself."),
        ]
        case .week: [
            ("What’s sent", "Foods you logged, calories eaten and burned, protein, exercise, your goal and your weight. Some of this comes from Apple Health."),
            ("What isn’t", "Your name, photos, age and height."),
            ("Without it", "The rest of Week in review works the same."),
        ]
        }
    }

    private var note: String {
        switch consent {
        case .food: "It goes through our server to Google Gemini. Our copy is deleted once the answer is ready. Change this anytime in Settings."
        case .week: "It goes through our server to Google Gemini, only when you open the write-up. Change this anytime in Settings."
        }
    }
}

/// The switches in Settings. Turning one on asks the same question, so what's sent is always shown first.
struct CanopyAIConsentSettings: View {
    @AppStorage(AIConsent.food.rawValue, store: AIJobAPI.sharedDefaults) private var allowsFood = false
    @AppStorage(AIConsent.week.rawValue, store: AIJobAPI.sharedDefaults) private var allowsWeek = false

    var body: some View {
        CanopySettingToggle(
            title: "Photos and meals", detail: "Sends the photo or words you give it", isOn: setting(.food, allowsFood)
        )
        CanopySettingToggle(
            title: "Weekly write-up", detail: "Sends your recent food, exercise and weight", isOn: setting(.week, allowsWeek)
        )
    }

    private func setting(_ consent: AIConsent, _ isAllowed: Bool) -> Binding<Bool> {
        Binding(get: { isAllowed }, set: { isOn in
            if isOn {
                Task { await AIConsentQuestion.allows(consent) }
            } else {
                consent.answer(false)
                SharingAnswers.record()
            }
        })
    }
}
