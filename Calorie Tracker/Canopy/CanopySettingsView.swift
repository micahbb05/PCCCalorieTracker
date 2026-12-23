import Photos
import SwiftUI

extension ContentView {

    // MARK: - Settings

    var canopySettings: some View {
        Form {
            Section {
                NavigationLink("Nutrients") { canopyNutrientPicker }
                Picker("App icon", selection: Binding(
                    get: { selectedAppIconChoice.rawValue },
                    set: { selectedAppIconChoiceRaw = $0 }
                )) {
                    ForEach(AppIconChoice.allCases) { Text($0.title).tag($0.rawValue) }
                }
            }

            Section {
                Toggle("Meal reminders", isOn: $smartMealRemindersEnabled)
            } footer: {
                Text("Learns when you usually log each meal and reminds you only if you miss one.")
            }

            CanopyScreenshotSetting()

            Section {
                Picker("Portion units", selection: Binding(
                    get: { aiPortionMeasurementPreference.rawValue },
                    set: { aiPortionMeasurementPreferenceRaw = $0 }
                )) {
                    ForEach(AIPortionMeasurementPreference.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Toggle("Adjust unclear servings", isOn: $useAIBaseServings)
            } header: {
                Text("AI estimates")
            } footer: {
                Text("Adjusting lets AI work out a serving when a food only says “serving” or “each”.")
            }

            Section {
                LabeledContent("Health data", value: isCurrentDevicePrimaryHealthSource ? "This iPhone" : "Another device")
                if !isCurrentDevicePrimaryHealthSource {
                    Button("Use this iPhone") { Haptics.impact(.light); makeThisDevicePrimaryHealthSource() }
                }
                LabeledContent("iCloud", value: isCloudSyncInFlight ? "Syncing…" : cloudSyncStatusTitle)
                Button("Sync now") { Haptics.impact(.light); Task(priority: .utility) { await bootstrapCloudSync(trigger: .manual) } }
                    .disabled(isCloudSyncInFlight)
            } header: {
                Text("Sync")
            } footer: {
                Text(primaryHealthSourceStatusText)
            }

            Section("App and privacy") {
                Button("Replay onboarding") { Haptics.impact(.light); hasCompletedOnboarding = false }
                Button("Export data") {
                    do {
                        exportShareURL = try Self.makeUserDataExportFileURL()
                        exportErrorMessage = nil
                        isShowingExportShareSheet = true
                    } catch {
                        exportErrorMessage = "The export couldn't be created. Try again."
                    }
                }
                if let exportErrorMessage {
                    Text(exportErrorMessage).foregroundStyle(.red)
                }
                Link("Privacy policy", destination: URL(string: "https://calorie-tracker-364e3.web.app/privacy")!)
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isShowingExportShareSheet, onDismiss: { exportShareURL = nil }) {
            if let exportShareURL {
                ShareSheet(
                    activityItems: [ExportFileActivityItemSource(fileURL: exportShareURL)],
                    applicationActivities: [CopyExportFileActivity(fileURL: exportShareURL)],
                    excludedActivityTypes: [.copyToPasteboard]
                )
            }
        }
    }
}

private struct CanopyScreenshotSetting: View {
    @AppStorage(NutritionScreenshotDetector.enabledDefaultsKey) private var isEnabled = false
    @State private var problem: String?

    var body: some View {
        Section {
            Toggle("Find nutrition screenshots", isOn: Binding(
                get: { isEnabled },
                set: { newValue in
                    guard newValue else {
                        isEnabled = false
                        problem = nil
                        return
                    }
                    Task {
                        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                        isEnabled = status == .authorized
                        problem = switch status {
                        case .authorized: nil
                        case .limited: "Limited photo access can't see new screenshots."
                        default: "Photo access is off."
                        }
                    }
                }
            ))
            if problem != nil {
                Link("Allow full photo access", destination: URL(string: UIApplication.openSettingsURLString)!)
            }
        } footer: {
            Text(problem ?? "Checks screenshots from the last 20 minutes when you open the app. Only ones with nutrition facts are sent to Smart Log.")
        }
    }
}
