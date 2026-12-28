import SwiftUI
import UniformTypeIdentifiers

/// A backup read from a file, and what restoring it would add.
struct RestoreCandidate {
    let backup: LogBackup
    let summary: String
}

/// Picks an exported file, asks before restoring it, and says how it went.
struct RestorePrompts: ViewModifier {
    @Binding var isChoosingFile: Bool
    @Binding var candidate: RestoreCandidate?
    @Binding var message: String?
    let onChoose: (Result<URL, any Error>) -> Void
    let onRestore: (LogBackup) -> Void

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.json], onCompletion: onChoose)
            .alert(
                "Restore this export?",
                isPresented: Binding(get: { candidate != nil }, set: { if !$0 { candidate = nil } }),
                presenting: candidate
            ) { candidate in
                Button("Restore") { onRestore(candidate.backup) }
                Button("Cancel", role: .cancel) {}
            } message: { candidate in
                Text(candidate.summary)
            }
            .background {
                // Two alerts can't share a view.
                Color.clear.alert(
                    "Restore",
                    isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } }),
                    presenting: message
                ) { _ in
                    Button("OK", role: .cancel) {}
                } message: { Text($0) }
            }
    }
}

extension ContentView {
    var restorePrompts: RestorePrompts {
        RestorePrompts(
            isChoosingFile: $isChoosingRestoreFile,
            candidate: $restoreCandidate,
            message: $restoreMessage,
            onChoose: readRestoreFile,
            onRestore: restore
        )
    }

    private func readRestoreFile(_ result: Result<URL, any Error>) {
        do {
            let url = try result.get()
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            let backup = try LogBackup.read(from: Data(contentsOf: url))
            adoptShortcutLogs()
            let current = LogBackup(defaults: .standard)
            let preview = backup.restored(onto: current)
            guard preview.result != current else {
                restoreMessage = "Everything in that export is already here."
                return
            }
            restoreCandidate = RestoreCandidate(backup: backup, summary: Self.restoreSummary(preview, isEmpty: !current.hasLog))
        } catch let error as LogBackup.ReadError {
            restoreMessage = error.errorDescription
        } catch {
            restoreMessage = "That file couldn't be opened. Nothing was changed."
        }
    }

    static func restoreSummary(_ preview: LogBackup.Restored, isEmpty: Bool) -> String {
        let counts = [
            (preview.foods, "food entry", "food entries"), (preview.exercises, "exercise", "exercises"),
            (preview.savedFoods, "saved food", "saved foods"), (preview.recipes, "recipe", "recipes")
        ].filter { $0.0 > 0 }.map { "\($0.0.formatted()) \($0.0 == 1 ? $0.1 : $0.2)" }
        let added = counts.isEmpty ? "This adds missing daily totals." : "This adds \(counts.formatted(.list(type: .and)))."
        let balance = preview.balance.map { " Your calorie balance goes back to \($0.formatted())." } ?? ""
        return added + balance + (isEmpty
            ? " Your goals and settings come from the export too."
            : " Nothing you have now is removed, and your settings stay as they are.")
    }

    private func restore(_ backup: LogBackup) {
        adoptShortcutLogs()
        let current = LogBackup(defaults: .standard)
        do {
            try current.saveCopy(named: "Before restoring \(Int(Date().timeIntervalSince1970))")
        } catch {
            restoreMessage = "A safety copy couldn't be saved, so nothing was changed. Free up some space and try again."
            return
        }
        isApplyingCloudSync = true
        backup.restored(onto: current).result.write(to: .standard)
        adjustmentLedger = .load()
        reloadStoredState(balanceBefore: nil, lastDayBefore: lastCentralDayIdentifier)
        isApplyingCloudSync = false
        cloudSyncLocalModifiedAt = Date().timeIntervalSince1970
        scheduleCloudSyncUpload()
        syncWidgetSnapshot()
        pushWatchSnapshot()
        restoreMessage = "Your export was restored."
        Haptics.notification(.success)
    }
}
