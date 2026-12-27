import SwiftUI

/// iCloud sync progress, kept out of ContentView's own state so that only the views showing it
/// redraw when it changes. Read it inside an `Observing`.
@Observable
final class CloudSyncStatus {
    var level: CloudSyncStatusLevel = .checking
    var title = "Checking iCloud sync"
    var detail = "The app will keep working locally until iCloud sync is ready."
    var lastSuccessAt: Date?
    var isInFlight = false
    var isSwitchingPrimary = false
    var primarySwitchFailure: (title: String, detail: String)?

    /// The data last known to match iCloud, so receiving it doesn't count as a change to upload.
    @ObservationIgnored var lastSyncedPayload: CloudSyncPayload?
}

/// Redraws only its content when an observable object read inside it changes.
struct Observing<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/// Holds a tab's last look while another tab is showing, and refreshes it when it is opened again.
struct PausedWhenHidden<Content: View>: View, Equatable {
    let isShown: Bool
    @ViewBuilder let content: () -> Content

    var body: some View { content() }

    nonisolated static func == (old: Self, new: Self) -> Bool { !old.isShown && !new.isShown }
}
