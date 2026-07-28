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
    @Published var progressSteps: [SmartLogChatProgressStep] = []
    @Published var hasUnreadCompletedDraft = false

    private var requestTask: Task<Void, Never>?
    private var liveActivityImageCount = 0
    private var isChatOpen = false

    var statusTitle: String {
        if isSending {
            return progressSteps.first(where: { $0.status == .active })?.title ?? "Smart Log is working"
        }
        if hasUnreadCompletedDraft {
            return "Smart Log draft ready"
        }
        return "Smart Log"
    }

    func beginRequest(
        text: String,
        images: [Data],
        calorieChatContext: CalorieChatContext?,
        portionMeasurementPreference: AIPortionMeasurementPreference
    ) {
        guard !isSending, !text.isEmpty || !images.isEmpty else { return }

        let userMessage = SmartLogChatMessage(
            role: .user,
            text: text.isEmpty ? "Please review these photos." : text,
            imageCount: images.count
        )
        messages.append(userMessage)
        isSending = true
        errorMessage = nil
        currentDraft = nil
        hasUnreadCompletedDraft = false
        progressSteps = Self.initialProgressSteps(hasImages: !images.isEmpty)
        liveActivityImageCount = images.count
        SmartLogLiveActivityController.shared.start(imageCount: images.count)

        let transcript = messages
        requestTask = Task { [weak self] in
            var localDetection: SmartLogLocalDetectionResult?
            do {
                await self?.updateProgress(.prepare, status: .active)
                await self?.updateProgress(.prepare, status: .complete, detail: "\(text.isEmpty ? "Photo-only" : "Text") input ready.")

                await self?.updateProgress(.localDetect, status: .active)
                async let detection = SmartLogLocalInputDetector.detect(transcript: transcript, imageData: images)
                localDetection = await detection
                await self?.updateProgress(.localDetect, status: .complete, detail: localDetection?.summary ?? "No local evidence found.")

                await self?.updateProgress(.classify, status: .active)
                if let route = localDetection?.route {
                    await self?.updateProgress(.classify, status: .complete, detail: "Local hint: \(route.replacingOccurrences(of: "_", with: " ")).")
                }

                if let localDetection,
                   localDetection.shouldUseLocalMacroDraftOnly,
                   let localResult = SmartLogVisibleMacroParser.draft(
                    from: [transcript.map(\.text).joined(separator: "\n"), localDetection.visibleText]
                        .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                        .joined(separator: "\n"),
                    route: localDetection.route,
                    portionMeasurementPreference: portionMeasurementPreference
                   ) {
                    await MainActor.run {
                        self?.markProgress(.search, status: .complete, detail: "Skipped web search because readable macros are the source of truth.")
                        self?.markProgress(.draft, status: .complete, detail: "\(localResult.items.count) local macro \(localResult.items.count == 1 ? "draft" : "drafts") ready.")
                        self?.messages.append(SmartLogChatMessage(role: .assistant, text: localResult.responseText))
                        self?.currentDraft = localResult
                        self?.hasUnreadCompletedDraft = true
                        SmartLogLiveActivityController.shared.markReady(detail: "\(localResult.items.count) food\(localResult.items.count == 1 ? "" : "s") ready")
                        if self?.isChatOpen == true {
                            SmartLogLiveActivityController.shared.endReadyActivity()
                        }
                        self?.isSending = false
                    }
                    return
                }

                await self?.updateProgress(.search, status: .active)
                if localDetection?.route == "mixed" {
                    await self?.updateProgress(.search, status: .active, detail: "Using listed macros as nutrition truth while photos estimate portion size.")
                }
                let result = try await GeminiSmartLogChatService().send(
                    transcript: transcript,
                    imageData: images,
                    localDetection: localDetection,
                    portionMeasurementPreference: portionMeasurementPreference
                )

                await MainActor.run {
                    self?.markProgress(.search, status: .complete, detail: result.items.isEmpty ? "Answered without creating a food draft." : "Checked nutrition sources and web-backed context.")
                    self?.markProgress(.draft, status: .complete, detail: result.items.isEmpty ? "No draft needed." : "\(result.items.count) food\(result.items.count == 1 ? "" : "s") ready to review.")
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
                    self?.markActiveProgressFailed(error.localizedDescription)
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

    private static func initialProgressSteps(hasImages: Bool) -> [SmartLogChatProgressStep] {
        [
            SmartLogChatProgressStep(phase: .prepare, title: "Preparing input", status: .pending, detail: nil),
            SmartLogChatProgressStep(phase: .localDetect, title: hasImages ? "Scanning photos on device" : "Reading text on device", status: .pending, detail: nil),
            SmartLogChatProgressStep(phase: .classify, title: "Detecting request type", status: .pending, detail: nil),
            SmartLogChatProgressStep(phase: .search, title: "Finding nutrition truth", status: .pending, detail: nil),
            SmartLogChatProgressStep(phase: .draft, title: "Preparing response", status: .pending, detail: nil)
        ]
    }

    private func updateProgress(
        _ phase: SmartLogChatProgressStep.Phase,
        status: SmartLogChatProgressStep.Status,
        detail: String? = nil
    ) {
        markProgress(phase, status: status, detail: detail)
    }

    private func markProgress(
        _ phase: SmartLogChatProgressStep.Phase,
        status: SmartLogChatProgressStep.Status,
        detail: String? = nil
    ) {
        guard let index = progressSteps.firstIndex(where: { $0.phase == phase }) else { return }
        progressSteps[index].status = status
        if let detail {
            progressSteps[index].detail = detail
        }
        if status == .active {
            for stepIndex in progressSteps.indices where progressSteps[stepIndex].phase != phase && progressSteps[stepIndex].status == .active {
                progressSteps[stepIndex].status = .pending
            }
            SmartLogLiveActivityController.shared.updateLoading(
                phaseTitle: progressSteps[index].title,
                detail: progressSteps[index].detail,
                imageCount: liveActivityImageCount
            )
        }
    }

    private func markActiveProgressFailed(_ detail: String) {
        guard let activeIndex = progressSteps.firstIndex(where: { $0.status == .active }) else { return }
        progressSteps[activeIndex].status = .failed
        progressSteps[activeIndex].detail = detail
    }
}

struct SmartLogChatProgressStep: Identifiable, Equatable {
    enum Phase: String {
        case prepare
        case localDetect
        case classify
        case search
        case draft
    }

    enum Status: Equatable {
        case pending
        case active
        case complete
        case failed
    }

    var id: Phase { phase }
    let phase: Phase
    let title: String
    var status: Status
    var detail: String?
}
