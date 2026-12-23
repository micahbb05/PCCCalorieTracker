import Foundation

/// Which interface the app shows. Both share the same data, services and sheets.
///
/// The original interface is the default. To get Canopy, set `APP_UI=canopy` either
/// - when building (`APP_UI=canopy xcodebuild …`), which bakes it into the app, or
/// - when launching from Xcode (scheme › Run › Environment Variables), for that run only.
nonisolated enum AppUI: String {
    case classic
    case canopy

    static let current: AppUI = {
        let launch = ProcessInfo.processInfo.environment["APP_UI"]
        let built = Bundle.main.object(forInfoDictionaryKey: "AppUI") as? String
        return [launch, built]
            .compactMap { $0.flatMap { AppUI(rawValue: $0.lowercased()) } }
            .first ?? .classic
    }()

    static var isCanopy: Bool { current == .canopy }
}
