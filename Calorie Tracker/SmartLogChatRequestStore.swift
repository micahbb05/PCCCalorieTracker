import Combine
import PhotosUI
import SwiftUI
import UIKit

@MainActor
final class SmartLogChatRequestStore: ObservableObject {
    @Published var messages: [SmartLogChatMessage] = [
        SmartLogChatMessage(
            role: .assistant,
            text: "Send a meal description, photos, or both. I will draft foods you can review before logging, or answer a food question."
        )
    ]
    @Published var isSending = false
    @Published var errorMessage: String?
    @Published var currentDraft: SmartLogChatAnalysisResult?
    @Published var hasUnreadCompletedDraft = false

    private var requestTask: Task<Void, Never>?
    private var isChatOpen = false

    var statusTitle: String {
        if isSending {
            return "Smart Log is thinking"
        }
        if hasUnreadCompletedDraft {
            return "Smart Log draft ready"
        }
        return "Smart Log"
    }

    func beginRequest(
        text: String,
        attachments: [SmartLogChatUploadAttachment],
        calorieChatContext: CalorieChatContext?,
        portionMeasurementPreference: AIPortionMeasurementPreference
    ) {
        guard !isSending, !text.isEmpty || !attachments.isEmpty else { return }

        let userMessage = SmartLogChatMessage(
            role: .user,
            text: text.isEmpty ? "Please review these files." : text,
            imageCount: attachments.count
        )
        messages.append(userMessage)
        isSending = true
        errorMessage = nil
        currentDraft = nil
        hasUnreadCompletedDraft = false
        SmartLogLiveActivityController.shared.start(imageCount: attachments.count)

        let transcript = messages
        requestTask = Task { [weak self] in
            do {
                let result = try await GeminiSmartLogChatService().send(
                    transcript: transcript,
                    attachments: attachments,
                    portionMeasurementPreference: portionMeasurementPreference
                )

                await MainActor.run {
                    self?.messages.append(SmartLogChatMessage(role: .assistant, text: result.responseText))
                    self?.currentDraft = result
                    self?.hasUnreadCompletedDraft = true
                    SmartLogLiveActivityController.shared.markReady(detail: result.items.isEmpty ? "Answer ready" : "\(result.items.count) food\(result.items.count == 1 ? "" : "s") ready")
                    if self?.isChatOpen == true {
                        SmartLogLiveActivityController.shared.endReadyActivity()
                    }
                    self?.isSending = false
                }
            } catch {
                await MainActor.run {
                    SmartLogLiveActivityController.shared.markFailed(detail: "Tap to retry")
                    if self?.isChatOpen == true {
                        SmartLogLiveActivityController.shared.endReadyActivity()
                    }
                    self?.isSending = false
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func markOpened() {
        isChatOpen = true
        hasUnreadCompletedDraft = false
        if !isSending {
            SmartLogLiveActivityController.shared.endReadyActivity()
        }
    }

    func markClosed() {
        isChatOpen = false
    }
}
