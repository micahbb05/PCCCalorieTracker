import UIKit

/// Keep the APNs background-fetch callback alive until the pull actually finishes.
/// A cold-start push can arrive before the view exists; launch/foreground sync
/// catches up in that case. Always complete within iOS's background time budget.
@MainActor
final class CloudSyncPushDelivery {
    private var completion: ((UIBackgroundFetchResult) -> Void)?
    private var timeout: Task<Void, Never>?

    init(completion: @escaping (UIBackgroundFetchResult) -> Void) {
        self.completion = completion
    }

    func startTimeout() {
        guard completion != nil else { return }
        timeout = Task {
            do { try await Task.sleep(for: .seconds(25)) } catch { return }
            finish(.noData)
        }
    }

    func finish(_ result: UIBackgroundFetchResult) {
        guard let completion else { return }
        self.completion = nil
        timeout?.cancel()
        timeout = nil
        completion(result)
    }
}
