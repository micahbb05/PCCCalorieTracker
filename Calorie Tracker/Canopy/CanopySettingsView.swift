import Photos
import SwiftUI

extension ContentView {

    // MARK: - Settings

    var canopySettings: some View {
        CanopySettingsPage(title: "Settings") {
            CanopySettingsCard(lineInset: 54) {
                NavigationLink { canopyTrackingSettings } label: {
                    CanopySettingsCategory(title: "Tracking", symbol: "checklist", value: canopyNutrientCount)
                }
                NavigationLink { canopyAISettings } label: { CanopyAICategory() }
                Observing {
                    NavigationLink { canopyDataSettings } label: {
                        CanopySettingsCategory(
                            title: "Devices & data", symbol: "arrow.trianglehead.2.clockwise",
                            value: canopySyncSummary.text, valueColor: canopySyncSummary.color
                        )
                    }
                }
                NavigationLink { canopyAppearanceSettings } label: {
                    CanopySettingsCategory(
                        title: "Appearance", symbol: "paintpalette", value: CanopyThemeStore.shared.theme.title,
                        picture: selectedAppIconChoice.canopyPicture,
                        spokenValue: "\(CanopyThemeStore.shared.theme.title) theme, app icon: \(selectedAppIconChoice.title)"
                    )
                }
                NavigationLink { canopyAboutSettings } label: {
                    CanopySettingsCategory(title: "About & setup", symbol: "info.circle")
                }
            }
            .canopyTap(.plain)
        }
    }

    private var canopyNutrientCount: String {
        activeNutrients.count == 1 ? "1 nutrient" : "\(activeNutrients.count.formatted()) nutrients"
    }

    private var canopySyncSummary: (text: String, color: Color) {
        if cloudSyncStatus.isInFlight { return ("Syncing", Canopy.secondary) }
        return switch cloudSyncStatus.level {
        case .checking: ("Checking sync", Canopy.secondary)
        case .uploading: ("Syncing", Canopy.secondary)
        case .synced: ("Synced", Canopy.SearchGroup.common.text)
        case .warning, .error: ("Check sync", Canopy.overText)
        }
    }

    private var canopyTrackingSettings: some View {
        CanopySettingsPage(title: "Tracking") {
            CanopySettingsCard {
                NavigationLink { canopyNutrientPicker.canopyPadHidesTabs() } label: {
                    CanopySettingValue(title: "Nutrients", value: activeNutrients.count.formatted(), showsChevron: true)
                }
                .canopyTap(.plain)
                CanopySettingToggle(title: "Meal reminders", detail: "When you miss a meal you usually log", isOn: $smartMealRemindersEnabled)
                CanopyMenuSetting()
            }
        }
        .canopyPadHidesTabs()
    }

    private var canopyAISettings: some View {
        CanopySettingsPage(title: "AI & permissions") {
            CanopySettingsCard(title: "Google AI") {
                CanopyAIConsentSettings()
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 10) {
                        CanopySettingLabel(title: "Photos and meals", detail: "The photo, text or recipe you submit and anything you add about it.")
                        CanopySettingLabel(title: "Weekly write-up", detail: "Recent foods, calories eaten and burned, protein, exercise, your goal and weight. Some of this comes from Apple Health.")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 10)
                } label: {
                    Text("See what’s sent").foregroundStyle(Canopy.accent)
                }
                .tint(Canopy.accent)
                .canopySettingRow()
            }
            CanopySettingsCard(title: "Estimates") {
                Menu {
                    Picker("Portion units", selection: Binding(
                        get: { aiPortionMeasurementPreference.rawValue },
                        set: { aiPortionMeasurementPreferenceRaw = $0 }
                    )) {
                        ForEach(AIPortionMeasurementPreference.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                } label: {
                    CanopySettingValue(title: "Portion units", value: aiPortionMeasurementPreference.title, showsChevron: true)
                }
                .canopyTap(.plain)
                CanopySettingToggle(title: "Estimate unclear servings", detail: "When a label only says “serving” or “each”", isOn: $useAIBaseServings)
            }
            CanopySettingsCard(title: "On this \(UIDevice.current.model)") {
                CanopyOnDeviceSetting()
                CanopyOfflineSetting()
                CanopyScreenshotSetting()
            }
        }
        .canopyPadHidesTabs()
    }

    private var canopyDataSettings: some View {
        CanopySettingsPage(title: "Devices & data") {
            AnyView(canopySyncSettings)
            AnyView(canopyBackupSettings)
            CanopySettingsCard(title: "Food sharing") { CanopyFoodSharingSetting() }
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

    private var canopySyncSettings: some View {
        CanopySettingsCard(title: "Sync") {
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
                CanopySettingValue(title: "Apple Health", value: "This \(UIDevice.current.model)")
            } else {
                CanopySettingRow(title: "Apple Health", detail: primaryHealthSourceStatusText) {
                    Button("Use this \(UIDevice.current.model)") { makeThisDevicePrimaryHealthSource() }
                        .canopyTap(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(Canopy.accent)
                }
            }
        }
    }

    private var canopyBackupSettings: some View {
        CanopySettingsCard(title: "Backups") {
            VStack(alignment: .leading, spacing: 0) {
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
                    Text(exportErrorMessage)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .padding([.horizontal, .bottom], 16)
                }
            }
            Button { isChoosingRestoreFile = true } label: {
                CanopySettingLink(title: "Restore from export", symbol: "square.and.arrow.down")
            }
            .canopyTap(.plain)
        }
    }

    private var canopyAppearanceSettings: some View {
        CanopySettingsPage(title: "Appearance") {
            CanopySettingsCard(title: "Theme") {
                CanopyThemePicker()
            }
            CanopySettingsCard(title: "Light or dark") {
                CanopyAppearancePicker()
            }
            CanopySettingsCard(title: "App icon") {
                HStack(spacing: 8) {
                    ForEach(AppIconChoice.allCases) { choice in
                        CanopyAppIconButton(choice: choice, isPicked: choice == selectedAppIconChoice) {
                            selectedAppIconChoiceRaw = choice.rawValue
                        }
                    }
                }
                .padding(10)
            }
        }
        .canopyPadHidesTabs()
        // iOS shows an alert after every icon change, so trying several themes changes the icon once, at the end.
        .onDisappear { AppIconManager.apply(selectedAppIconChoice, themeRaw: appThemeStyleRaw) }
    }

    private var canopyAboutSettings: some View {
        CanopySettingsPage(title: "About & setup") {
            CanopySettingsCard {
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
        .canopyPadHidesTabs()
    }
}

// MARK: - Pieces

/// A page of cards. The sheet's rounded corners stay in place while the cards scroll under them.
private struct CanopySettingsPage<Cards: View>: View {
    let title: String
    @ViewBuilder let cards: Cards

    var body: some View {
        CanopyScreen(title: title, showsHeader: false, isStill: true) {
            EmptyView()
        } rows: {
            VStack(spacing: 20) { cards }
                .padding(.horizontal, 16)
                .padding(.top, 18)
        }
        .overlay(alignment: .top) { CanopyPadCorners() }
    }
}

/// Settings that belong together, with a line between each.
private struct CanopySettingsCard<Rows: View>: View {
    var title: String?
    /// How far in the lines start.
    var lineInset: CGFloat = 16
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Canopy.secondary)
                    .padding(.horizontal, 16)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                Group(subviews: rows) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id {
                            Canopy.line
                                .frame(height: 1)
                                .padding(.leading, lineInset)
                                .padding(.trailing, 16)
                        }
                        row
                    }
                }
            }
            .background(Canopy.mealCard, in: .rect(cornerRadius: 22, style: .continuous))
        }
    }
}

extension View {
    /// The space around a setting in its card. It belongs inside a button's label, so all of the row can be tapped.
    fileprivate func canopySettingRow(minHeight: CGFloat = 52) -> some View {
        padding(.horizontal, 16)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .contentShape(.rect)
    }
}

private struct CanopySettingsChevron: View {
    @Environment(\.canopyFaint) private var faint

    var body: some View {
        Image(systemName: "chevron.forward")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(faint)
            .accessibilityHidden(true)
    }
}

/// One of the five sections, with how it is set at the end.
private struct CanopySettingsCategory: View {
    let title: String
    let symbol: String
    var value: String?
    var valueColor = Canopy.secondary
    /// Shown after the value.
    var picture: String?
    var spokenValue: String?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Canopy.accent)
                .frame(width: 24)
            CanopyStackingRow(spacing: 8) {
                Text(title).foregroundStyle(Canopy.ink)
                CanopyRowSpacer(minLength: 0)
                if let value { Text(value).foregroundStyle(valueColor) }
                if let picture {
                    Image(picture)
                        .resizable()
                        .frame(width: 30, height: 30)
                        .clipShape(.rect(cornerRadius: 7, style: .continuous))
                }
            }
            .multilineTextAlignment(.leading)
            CanopySettingsChevron()
        }
        .canopySettingRow(minHeight: 66)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(spokenValue ?? value ?? "")
    }
}

private struct CanopyAICategory: View {
    @AppStorage(AIConsent.food.rawValue, store: AIJobAPI.sharedDefaults) private var allowsFood = false
    @AppStorage(AIConsent.week.rawValue, store: AIJobAPI.sharedDefaults) private var allowsWeek = false

    var body: some View {
        CanopySettingsCategory(
            title: "AI & permissions", symbol: "sparkles",
            value: allowsFood && allowsWeek ? "On" : allowsFood || allowsWeek ? "Partly on" : "Off"
        )
    }
}

/// Each theme as a small copy of the arc on Today.
private struct CanopyThemePicker: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: typeSize.isAccessibilitySize ? 2 : typeSize > .xLarge ? 3 : 5)
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(CanopyTheme.allCases) { theme in
                let isPicked = theme == CanopyThemeStore.shared.theme
                Button { pick(theme) } label: {
                    VStack(spacing: 7) {
                        CanopyThemeSwatch(palette: CanopyThemeStore.palette(theme))
                        Text(theme.title)
                            .font(.caption.weight(isPicked ? .semibold : .regular))
                            .foregroundStyle(isPicked ? Canopy.ink : Canopy.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(isPicked ? Canopy.pickedOnCard : .clear, in: .rect(cornerRadius: 16, style: .continuous))
                    .contentShape(.rect)
                }
                .canopyTap(.plain)
                .accessibilityAddTraits(isPicked ? .isSelected : [])
            }
        }
        .padding(8)
        .sensoryFeedback(.selection, trigger: CanopyThemeStore.shared.theme)
    }

    private func pick(_ theme: CanopyTheme) {
        guard theme != CanopyThemeStore.shared.theme else { return }
        CanopyThemeStore.shared.pick(theme)
        CanopyThemeStore.shared.shareSoon()
    }
}

private struct CanopyAppearancePicker: View {
    var body: some View {
        let store = CanopyThemeStore.shared
        Picker("Light or dark", selection: Binding { store.appearance } set: { store.pick($0); store.shareSoon() }) {
            ForEach(CanopyAppearance.allCases) { Text($0.title).tag($0) }
        }
        .canopySegmented()
        .labelsHidden()
        .padding(14)
    }
}

private struct CanopyThemeSwatch: View {
    let palette: CanopyPalette

    var body: some View {
        let style = StrokeStyle(lineWidth: 5, lineCap: .round)
        ZStack {
            Circle().trim(from: 0.5, to: 1).stroke(palette.headTrack, style: style)
            Circle().trim(from: 0.5, to: 0.78).stroke(palette.arc, style: style)
        }
        .frame(width: 28, height: 28)
        // Only the top half of the circle is drawn.
        .offset(y: 7)
        .frame(width: 52, height: 52)
        .background(palette.head, in: .rect(cornerRadius: 14, style: .continuous))
        .accessibilityHidden(true)
    }
}

private struct CanopyAppIconButton: View {
    let choice: AppIconChoice
    let isPicked: Bool
    let onPick: () -> Void

    var body: some View {
        Button(action: onPick) {
            VStack(spacing: 8) {
                Image(choice.canopyPicture)
                    .resizable()
                    .frame(width: 68, height: 68)
                    .clipShape(.rect(cornerRadius: 16, style: .continuous))
                    .accessibilityHidden(true)
                Text(choice.title)
                    .font(.subheadline.weight(isPicked ? .semibold : .regular))
                    .foregroundStyle(isPicked ? Canopy.ink : Canopy.secondary)
            }
            .padding(.top, 14)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity)
            .background(isPicked ? Canopy.pickedOnCard : .clear, in: .rect(cornerRadius: 16, style: .continuous))
            .contentShape(.rect)
        }
        .canopyTap(.plain)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

extension AppIconChoice {
    /// The icon itself can't be shown inside the app, so this is a small copy of it.
    fileprivate var canopyPicture: String {
        switch self {
        case .standard:
            CanopyThemeStore.shared.theme == .blue
                ? "AppIconPictureStandard" : "AppIconPictureTheme\(CanopyThemeStore.shared.theme.title)"
        case .pink: "AppIconPicturePink"
        }
    }
}

/// A setting's name with its value at the end.
private struct CanopySettingValue: View {
    let title: String
    let value: String
    var showsChevron = false

    var body: some View {
        HStack(spacing: 8) {
            CanopyStackingRow(spacing: 8) {
                Text(title).foregroundStyle(Canopy.ink)
                CanopyRowSpacer(minLength: 0)
                Text(value).foregroundStyle(Canopy.secondary)
            }
            if showsChevron { CanopySettingsChevron() }
        }
        .canopySettingRow()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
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
        .canopySettingRow()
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
            .canopySettingRow()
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
        .canopySettingRow()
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
        VStack(alignment: .leading, spacing: 0) {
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
                    .padding([.horizontal, .bottom], 16)
            }
        }
    }
}
