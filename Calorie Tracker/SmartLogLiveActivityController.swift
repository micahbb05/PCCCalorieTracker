import ActivityKit
import Foundation

@MainActor
final class SmartLogLiveActivityController {
    static let shared = SmartLogLiveActivityController()

    private var activity: Activity<SmartLogLiveActivityAttributes>?
    private var currentStatus: SmartLogLiveActivityAttributes.ContentState.Status?
    private var scheduledEndTask: Task<Void, Never>?

    private init() {}

    func start(imageCount: Int) {
        restoreExistingActivityIfNeeded()
        scheduledEndTask?.cancel()
        scheduledEndTask = nil

        let state = SmartLogLiveActivityAttributes.ContentState(
            status: .loading,
            phaseTitle: "Loading",
            detail: imageCount > 0 ? "\(imageCount) photo\(imageCount == 1 ? "" : "s")" : nil,
            imageCount: imageCount,
            startedAt: Date()
        )
        currentStatus = .loading

        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        if let activity {
            Task {
                await activity.update(ActivityContent(state: state, staleDate: nil))
            }
            return
        }

        do {
            activity = try Activity.request(
                attributes: SmartLogLiveActivityAttributes(title: "Smart Log"),
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil
            )
        } catch {
            activity = nil
            currentStatus = nil
        }
    }

    func updateLoading(phaseTitle: String, detail: String?, imageCount: Int) {
        guard let activity else { return }
        currentStatus = .loading
        let state = SmartLogLiveActivityAttributes.ContentState(
            status: .loading,
            phaseTitle: phaseTitle,
            detail: detail,
            imageCount: imageCount,
            startedAt: activity.content.state.startedAt
        )
        Task {
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
    }

    func markReady(detail: String?, dismissAfter seconds: TimeInterval = 30 * 60) {
        finish(status: .ready, phaseTitle: "Ready", detail: detail, dismissAfter: seconds)
    }

    func markFailed(detail: String?, dismissAfter seconds: TimeInterval = 30 * 60) {
        finish(status: .failed, phaseTitle: "Failed", detail: detail, dismissAfter: seconds)
    }

    func endReadyActivity() {
        restoreExistingActivityIfNeeded()
        if currentStatus == nil {
            currentStatus = activity?.content.state.status
        }
        guard currentStatus == .ready || currentStatus == .failed else { return }
        end()
    }

    func endActivity() {
        restoreExistingActivityIfNeeded()
        end()
    }

    private func restoreExistingActivityIfNeeded() {
        guard activity == nil else { return }
        activity = Activity<SmartLogLiveActivityAttributes>.activities.first
        currentStatus = activity?.content.state.status
    }

    private func finish(
        status: SmartLogLiveActivityAttributes.ContentState.Status,
        phaseTitle: String,
        detail: String?,
        dismissAfter seconds: TimeInterval
    ) {
        // The app may have been relaunched since the activity started.
        restoreExistingActivityIfNeeded()
        guard let activity else { return }
        currentStatus = status
        let state = SmartLogLiveActivityAttributes.ContentState(
            status: status,
            phaseTitle: phaseTitle,
            detail: detail,
            imageCount: activity.content.state.imageCount,
            startedAt: activity.content.state.startedAt
        )
        Task {
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
        scheduleEndAfterDelay(seconds: seconds)
    }

    private func scheduleEndAfterDelay(seconds: TimeInterval) {
        scheduledEndTask?.cancel()
        scheduledEndTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            await MainActor.run {
                self?.endReadyActivity()
            }
        }
    }

    private func end() {
        scheduledEndTask?.cancel()
        scheduledEndTask = nil

        guard let activity else {
            currentStatus = nil
            return
        }

        let finalState = activity.content.state
        Task {
            await activity.end(
                ActivityContent(state: finalState, staleDate: nil),
                dismissalPolicy: .immediate
            )
        }
        self.activity = nil
        currentStatus = nil
    }
}
