import Photos
import SwiftUI

extension ContentView {

    // MARK: - Settings

    var canopySettings: some View {
        CanopyScreen(title: "Settings", showsHeader: false) {
            EmptyView()
        } rows: {
            AnyView(canopyTrackingSettings)
            AnyView(canopySyncSettings)
            AnyView(canopyAppSettings)
        }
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

    @ViewBuilder
    private var canopyTrackingSettings: some View {
        CanopySectionTitle(title: "Tracking")
        NavigationLink { canopyNutrientPicker.canopyPadHidesTabs() } label: {
            LabeledContent("Nutrients", value: activeNutrients.count.formatted())
        }
        CanopySettingToggle(title: "Meal reminders", detail: "Only when you miss a usual meal", isOn: $smartMealRemindersEnabled)
        CanopyMenuSetting()

        CanopySectionTitle(title: "Google AI")
        CanopyAIConsentSettings()

        CanopySectionTitle(title: "AI estimates")
        Picker("Portion units", selection: Binding(
            get: { aiPortionMeasurementPreference.rawValue },
            set: { aiPortionMeasurementPreferenceRaw = $0 }
        )) {
            ForEach(AIPortionMeasurementPreference.allCases) { Text($0.title).tag($0.rawValue) }
        }
        CanopySettingToggle(title: "Work out vague servings", detail: "When a label just says “serving”", isOn: $useAIBaseServings)
        CanopyOnDeviceSetting()
        CanopyOfflineSetting()
        CanopyScreenshotSetting()
    }

    @ViewBuilder
    private var canopySyncSettings: some View {
        CanopySectionTitle(title: "Sync")
        if isCurrentDevicePrimaryHealthSource {
            LabeledContent("Primary device", value: "This \(UIDevice.current.model)")
        } else {
            CanopySettingRow(title: "Primary device", detail: primaryHealthSourceStatusText) {
                Button("Make this device primary") { makeThisDevicePrimaryHealthSource() }
                    .canopyTap(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Canopy.accent)
                    .disabled(cloudSyncStatus.isInFlight)
            }
            if cloudProgressUpdatedAt > 0 {
                LabeledContent("Progress updated") {
                    Text(Date(timeIntervalSince1970: cloudProgressUpdatedAt), style: .relative)
                }
            }
        }
        Observing {
            CanopySettingRow(title: "iCloud", detail: cloudSyncStatus.isInFlight ? "Syncing…" : cloudSyncStatus.title) {
                Button("Sync now") { Task(priority: .utility) { await bootstrapCloudSync(trigger: .manual) } }
                    .canopyTap(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Canopy.accent)
                    .disabled(cloudSyncStatus.isInFlight)
            }
        }
    }

    @ViewBuilder
    private var canopyAppSettings: some View {
        CanopySectionTitle(title: "App")
        Picker("App icon", selection: Binding(
            get: { selectedAppIconChoice.rawValue },
            set: { selectedAppIconChoiceRaw = $0 }
        )) {
            ForEach(AppIconChoice.allCases) { Text($0.title).tag($0.rawValue) }
        }
        VStack(alignment: .leading, spacing: 4) {
            Menu {
                Button { exportUserData(asSpreadsheet: true) } label: {
                    Label("Spreadsheet", systemImage: "tablecells")
                    Text("Every food, for Numbers or Excel")
                }
                Button { exportUserData() } label: {
                    Label("Full copy", systemImage: "doc")
                    Text("For restoring or giving to an AI")
                }
            } label: {
                CanopySettingLink(title: isPreparingExport ? "Preparing…" : "Export data", symbol: "square.and.arrow.up")
            }
            .canopyTap(.plain)
            .disabled(isPreparingExport)
            if let exportErrorMessage {
                Text(exportErrorMessage).font(.subheadline).foregroundStyle(.red)
            }
        }
        Button { isChoosingRestoreFile = true } label: {
            CanopySettingLink(title: "Restore from export", symbol: "square.and.arrow.down")
        }
        .canopyTap(.plain)
        .modifier(restorePrompts)
        CanopyFoodSharingSetting()
        Link(destination: URL(string: "https://calorie-tracker-364e3.web.app/privacy")!) {
            CanopySettingLink(title: "Privacy policy", symbol: "arrow.up.forward")
        }
        Link(destination: CommonFoods.website) {
            CanopySettingLink(title: "Food data from OpenNutrition", symbol: "arrow.up.forward")
        }
        Button { replaySetup() } label: {
            CanopySettingLink(title: "Go through setup again", symbol: "arrow.counterclockwise")
        }
        .canopyTap(.plain)
    }
}

/// A setting's name with a few words under it, and its control at the end.
private struct CanopySettingRow<Control: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let control: Control

    var body: some View {
        CanopyStackingRow(spacing: 12, stackedSpacing: 10) {
            CanopySettingLabel(title: title, detail: detail)
            CanopyRowSpacer(minLength: 8)
            control
        }
    }
}

private struct CanopySettingLabel: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(Canopy.ink)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(Canopy.secondary)
        }
    }
}

struct CanopySettingToggle: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) { CanopySettingLabel(title: title, detail: detail) }
    }
}

/// A row that does something when tapped, with a symbol hinting at what.
private struct CanopySettingLink: View {
    let title: String
    let symbol: String

    var body: some View {
        HStack {
            Text(title).foregroundStyle(Canopy.ink)
            Spacer()
            Image(systemName: symbol)
                .foregroundStyle(Canopy.accent)
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
    }
}

private struct CanopyFoodSharingSetting: View {
    @AppStorage(FoodSharing.enabledKey) private var isEnabled = false

    var body: some View {
        CanopySettingToggle(
            title: "Share the foods you add",
            detail: "Foods you type or scan can be added to the list everyone searches. Never when or how much you ate.",
            isOn: $isEnabled
        )
        .onChange(of: isEnabled) { _, isEnabled in
            if !isEnabled { FoodSharing.clear() }
        }
    }
}

private struct CanopyOnDeviceSetting: View {
    @AppStorage(OnDeviceNutritionReader.enabledKey, store: AIJobAPI.sharedDefaults) private var isEnabled = false

    var body: some View {
        let problem = OnDeviceNutritionReader.unavailableReason
        CanopySettingToggle(
            title: "Read labels on this iPhone",
            detail: problem ?? "Nutrition labels and screenshots with numbers. Food photos and anything unclear still go to AI online.",
            isOn: $isEnabled
        )
        // One that was on stays switchable, so it can be turned off.
        .disabled(problem != nil && !isEnabled)
    }
}

/// What happens to photos and described meals without a connection.
private struct CanopyOfflineSetting: View {
    @AppStorage(AIJobAPI.offlineKey, store: AIJobAPI.sharedDefaults) private var isEnabled = false

    var body: some View {
        let problem: String? = switch CanopyAIAccess.shared.phone {
        case .ready: nil
        case .turnedOff: "Turn on Apple Intelligence in iOS Settings to use this."
        case .needsUpdate: "Update to iOS 27 to use this."
        case .missing: "Needs an iPhone with Apple Intelligence."
        }
        CanopySettingToggle(
            title: "Estimate on this iPhone when offline",
            detail: problem ?? (isEnabled
                ? "Right away, but less accurate."
                : "Off, so photos and meals wait and go to AI once you’re back online."),
            isOn: $isEnabled
        )
        .disabled(problem != nil && !isEnabled)
    }
}

private struct CanopyScreenshotSetting: View {
    @AppStorage(NutritionScreenshotDetector.enabledDefaultsKey) private var isEnabled = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CanopySettingToggle(
                title: "Find food screenshots",
                detail: problem ?? "Checks recent ones when you open the app. Only those with nutrition facts or a recipe go to AI.",
                isOn: Binding(
                    get: { isEnabled },
                    set: { newValue in
                        guard newValue else {
                            isEnabled = false
                            problem = nil
                            return
                        }
                        Task {
                            guard await AIConsentQuestion.allows(.food) else { return }
                            let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                            isEnabled = status == .authorized
                            problem = switch status {
                            case .authorized: nil
                            case .limited: "Limited photo access can't see new screenshots."
                            default: "Photo access is off."
                            }
                        }
                    }
                )
            )
            if problem != nil {
                Link("Allow full photo access", destination: URL(string: UIApplication.openSettingsURLString)!)
                    .font(.subheadline.weight(.medium))
                    .tint(Canopy.accent)
            }
        }
    }
}
