#if os(iOS)
import ActivityKit
import Foundation

struct SmartLogLiveActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Status: String, Codable, Hashable {
            case loading
            case ready
            case failed
        }

        var status: Status
        var phaseTitle: String
        var detail: String?
        var imageCount: Int
        var startedAt: Date
    }

    var title: String
}
#endif
