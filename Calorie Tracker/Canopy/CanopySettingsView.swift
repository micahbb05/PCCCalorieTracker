import Photos
import SwiftUI

extension ContentView {

    // MARK: - Settings

    var canopySettings: some View {
        CanopyScreen(title: "Settings", isStill: true, showsProminentTitle: true) {
            EmptyView()
        } rows: {
            VStack(spacing: 0) {
                NavigationLink { canopyTrackingSettings } label: {
                    CanopySettingsCategory(title: "Tracking", detail: "Nutrients, meal reminders, PCC menu", symbol: "list.bullet", color: .best)
                }
                NavigationLink { canopyAISettings } label: {
                    CanopySettingsCategory(title: "AI & permissions", detail: "Google AI, estimates, screenshots", symbol: "sparkles", color: .ai)
                }
                Observing {
                    NavigationLink { canopyDataSettings } label: {
                        CanopySettingsCategory(
                            title: "Devices & data",
                            detail: "iCloud, Apple Health, export and restore",
                            symbol: "arrow.trianglehead.clockwise",
                            color: .yours,
                            status: canopySyncSummary,
                            isSynced: cloudSyncStatus.level == .synced && !cloudSyncStatus.isInFlight
                        )
                    }
                }
                NavigationLink { canopyAppearanceSettings } label: {
                    CanopySettingsCategory(title: "Appearance", detail: "App icon", symbol: "app", color: .restaurants)
                }
                NavigationLink { canopyAboutSettings } label: {
                    CanopySettingsCategory(title: "About & setup", detail: "Privacy policy, food sources, setup", symbol: "info.circle", showsDivider: false)
                }
            }
            .canopyTap(.plain)
        }
    }

    private var canopySyncSummary: String {
        if cloudSyncStatus.isInFlight { return "Syncing" }
        switch cloudSyncStatus.level {
        case .checking: return "Checking sync"
        case .uploading: return "Syncing"
        case .synced: return "Synced"
        case .warning, .error: return "Check sync"
        }
    }

    private var canopyTrackingSettings: some View {
        CanopyScreen(title: "Tracking", showsHeader: false) {
            EmptyView()
        } rows: {
            NavigationLink { canopyNutrientPicker.canopyPadHidesTabs() } label: {
                LabeledContent("Nutrients", value: activeNutrients.count.formatted())
            }
            CanopySettingToggle(title: "Meal reminders", detail: "When you miss a meal you usually log", isOn: $smartMealRemindersEnabled)
            CanopyMenuSetting()
        }
        .canopyPadHidesTabs()
    }

    private var canopyAISettings: some View {
        CanopyScreen(title: "AI & permissions", showsHeader: false) {
            EmptyView()
        } rows: {
            CanopySectionTitle(title: "Google AI")
            CanopyAIConsentSettings()
            DisclosureGroup("See what’s sent") {
                VStack(alignment: .leading, spacing: 10) {
                    CanopySettingLabel(title: "Photos and meals", detail: "The photo, text or recipe you submit and anything you add about it.")
                    CanopySettingLabel(title: "Weekly write-up", detail: "Recent foods, calories eaten and burned, protein, exercise, your goal and weight. Some of this comes from Apple Health.")
                }
                .padding(.vertical, 6)
            }
            .tint(Canopy.accent)

            CanopySectionTitle(title: "Estimates")
            Picker("Portion units", selection: Binding(
                get: { aiPortionMeasurementPreference.rawValue },
                set: { aiPortionMeasurementPreferenceRaw = $0 }
            )) {
                ForEach(AIPortionMeasurementPreference.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.navigationLink)
            CanopySettingToggle(title: "Estimate unclear servings", detail: "When a label only says “serving” or “each”", isOn: $useAIBaseServings)

            CanopySectionTitle(title: "On this device")
            CanopyOnDeviceSetting()
            CanopyOfflineSetting()
            CanopyScreenshotSetting()
        }
        .canopyPadHidesTabs()
    }

    private var canopyDataSettings: some View {
        CanopyScreen(title: "Devices & data", showsHeader: false) {
            EmptyView()
        } rows: {
            AnyView(canopySyncSettings)
            AnyView(canopyBackupSettings)
            CanopySectionTitle(title: "Food sharing")
            CanopyFoodSharingSetting()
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
        .modifier(restorePrompts)
        .canopyPadHidesTabs()
    }

    @ViewBuilder
    private var canopySyncSettings: some View {
        CanopySectionTitle(title: "Sync")
        Observing {
            CanopySettingRow(title: "iCloud", detail: cloudSyncStatus.isInFlight ? "Syncing…" : cloudSyncStatus.title) {
                Button("Sync now") { Task(priority: .utility) { await bootstrapCloudSync(trigger: .manual) } }
                    .canopyTap(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Canopy.accent)
                    .disabled(cloudSyncStatus.isInFlight)
            }
        }
        if isCurrentDevicePrimaryHealthSource {
            LabeledContent("Apple Health", value: "This \(UIDevice.current.model)")
        } else {
            CanopySettingRow(title: "Apple Health", detail: primaryHealthSourceStatusText) {
                Button("Use this \(UIDevice.current.model)") { makeThisDevicePrimaryHealthSource() }
                    .canopyTap(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Canopy.accent)
            }
        }
    }

    @ViewBuilder
    private var canopyBackupSettings: some View {
        CanopySectionTitle(title: "Backups")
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
    }

    private var canopyAppearanceSettings: some View {
        CanopyScreen(title: "Appearance", showsHeader: false) {
            EmptyView()
        } rows: {
            Picker("App icon", selection: Binding(
                get: { selectedAppIconChoice.rawValue },
                set: { selectedAppIconChoiceRaw = $0 }
            )) {
                ForEach(AppIconChoice.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.navigationLink)
        }
        .canopyPadHidesTabs()
    }

    private var canopyAboutSettings: some View {
        CanopyScreen(title: "About & setup", showsHeader: false) {
            EmptyView()
        } rows: {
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
        .canopyPadHidesTabs()
    }
}

private struct CanopySettingsCategory: View {
    let title: String
    let detail: String
    let symbol: String
    var color: Canopy.SearchGroup?
    var status: String?
    var isSynced = false
    var showsDivider = true

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(color?.text ?? Canopy.secondary)
                .frame(width: 38, height: 38)
                .background(color?.bar ?? Canopy.fill, in: .rect(cornerRadius: 11))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                CanopyStackingRow(spacing: 8) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(Canopy.ink)
                    CanopyRowSpacer(minLength: 0)
                    if let status {
                        Text(status)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isSynced ? Canopy.SearchGroup.common.text : Canopy.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(isSynced ? Canopy.SearchGroup.common.bar : Canopy.fill, in: .capsule)
                    }
                }
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Canopy.secondary)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Canopy.secondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(minHeight: 76)
        .overlay(alignment: .bottom) {
            if showsDivider {
                Rectangle()
                    .fill(Canopy.line)
                    .frame(height: 1)
                    .padding(.leading, 70)
                    .padding(.trailing, 20)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(status ?? detail)
        .accessibilityHint(status == nil ? "" : detail)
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
                detail: problem ?? "Checks recent screenshots for nutrition facts or recipes. Requires full photo library access.",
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
