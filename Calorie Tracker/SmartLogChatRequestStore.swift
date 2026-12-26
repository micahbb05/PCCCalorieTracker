import Combine
import Foundation

/// The Smart Log conversation. It is saved as it changes, so a reply that finishes after the app was
/// closed still lands in the conversation that asked for it.
@MainActor
final class SmartLogChatRequestStore: ObservableObject {
    @Published private(set) var messages: [SmartLogChatMessage]
    @Published private(set) var currentDraft: SmartLogChatAnalysisResult?
    @Published private(set) var hasUnreadReply = false
    @Published private(set) var pendingJobID: String?
    @Published private(set) var isSending = false
    @Published var errorMessage: String?

    private struct Conversation: Codable {
        var messages: [SmartLogChatMessage]
        var currentDraft: SmartLogChatAnalysisResult?
        var hasUnreadReply: Bool
        var pendingJobID: String?
        var savedAt: Date
    }

    /// A conversation left alone this long starts over, unless a reply is still waiting in it.
    private static let idleLifetime: TimeInterval = 12 * 60 * 60

    private static var greeting: SmartLogChatMessage {
        SmartLogChatMessage(
            role: .assistant,
            text: "Send a meal description, photos, or both. I will draft foods you can review before logging, or answer a food question."
        )
    }

    private let jobs: AIJobManager
    private let fileURL: URL
    private var jobsSubscription: AnyCancellable?
    private var isChatOpen = false

    init(
        jobs: AIJobManager? = nil,
        fileURL: URL = URL.applicationSupportDirectory.appendingPathComponent("smart-log-chat.json")
    ) {
        let jobs = jobs ?? .shared
        self.jobs = jobs
        self.fileURL = fileURL
        messages = [Self.greeting]

        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode(Conversation.self, from: data),
           saved.pendingJobID != nil || saved.hasUnreadReply || Date().timeIntervalSince(saved.savedAt) < Self.idleLifetime {
            messages = saved.messages
            currentDraft = saved.currentDraft
            hasUnreadReply = saved.hasUnreadReply
            pendingJobID = saved.pendingJobID
        }
        // `$jobs` publishes before the property changes, so work from the value it delivers.
        jobsSubscription = jobs.$jobs.sink { [weak self] in self?.jobsChanged($0) }
    }

    /// The reply failed, but the message and its attachments are still there to send again.
    var canRetry: Bool { pendingJobID != nil && !isSending }

    func beginRequest(
        text: String,
        attachments: [SmartLogChatUploadAttachment],
        portionMeasurementPreference: AIPortionMeasurementPreference
    ) {
        guard !isSending, !text.isEmpty || !attachments.isEmpty else { return }
        if let abandoned = pendingJobID {
            pendingJobID = nil
            jobs.discard([abandoned])
        }

        messages.append(SmartLogChatMessage(role: .user, text: text, imageCount: attachments.count))
        errorMessage = nil
        currentDraft = nil
        hasUnreadReply = false
        SmartLogLiveActivityController.shared.start(imageCount: attachments.count)

        pendingJobID = jobs.submit(
            .chat,
            fields: [
                "messages": messages.map {
                    ["role": $0.role.rawValue, "text": $0.text, "imageCount": $0.imageCount] as [String: Any]
                },
                "portionMeasurementPreference": portionMeasurementPreference.rawValue,
            ],
            images: attachments.map { AIJobImage(data: $0.data, mimeType: $0.mimeType) },
            needsPreparation: false // Already shrunk when attached, and PDFs can't be.
        )
        isSending = true
        save()
    }

    func retry() {
        guard canRetry, let pendingJobID else { return }
        errorMessage = nil
        SmartLogLiveActivityController.shared.start(imageCount: jobs.job(pendingJobID)?.imageCount ?? 0)
        jobs.retry(pendingJobID)
    }

    func startOver() {
        let abandoned = pendingJobID
        pendingJobID = nil
        isSending = false
        messages = [Self.greeting]
        currentDraft = nil
        hasUnreadReply = false
        errorMessage = nil
        if let abandoned { jobs.discard([abandoned]) }
        SmartLogLiveActivityController.shared.endActivity()
        save()
    }

    func markOpened() {
        isChatOpen = true
        if hasUnreadReply {
            hasUnreadReply = false
            save()
        }
        if !isSending {
            SmartLogLiveActivityController.shared.endReadyActivity()
        }
    }

    func markClosed() {
        isChatOpen = false
    }

    private func jobsChanged(_ current: [AIJob]) {
        guard let pendingJobID else { return }
        guard let job = current.first(where: { $0.id == pendingJobID }) else {
            // Nothing left to wait for.
            self.pendingJobID = nil
            isSending = false
            save()
            return
        }

        let wasSending = isSending
        isSending = job.isInFlight
        switch job.state {
        case .uploading, .running, .onDevice:
            break
        case .failed:
            if wasSending { errorMessage = job.errorMessage ?? "AI analysis failed." }
        case .ready:
            self.pendingJobID = nil
            if let result = jobs.result(SmartLogChatAnalysisResult.self, for: job.id) {
                messages.append(SmartLogChatMessage(role: .assistant, text: result.responseText))
                currentDraft = result
                hasUnreadReply = !isChatOpen
            }
            save()
            // Let the change that triggered this finish publishing first.
            Task { [jobs] in
                if isChatOpen { SmartLogLiveActivityController.shared.endReadyActivity() }
                jobs.discard([job.id])
            }
        }
    }

    private func save() {
        let conversation = Conversation(
            messages: messages,
            currentDraft: currentDraft,
            hasUnreadReply: hasUnreadReply,
            pendingJobID: pendingJobID,
            savedAt: Date()
        )
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(conversation).write(to: fileURL, options: .atomic)
    }
}
