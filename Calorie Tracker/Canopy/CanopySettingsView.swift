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
                        picture: CanopyThemeStore.shared.theme.iconPicture,
                        spokenValue: "\(CanopyThemeStore.shared.theme.title) theme"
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
                NavigationLink { canopyNutrientPicker.canopyBackHaptic() } label: {
                    CanopySettingValue(title: "Nutrients", value: activeNutrients.count.formatted(), showsChevron: true)
                }
                .canopyTap(.plain)
                // Other devices show the primary's totals and don't read workouts themselves.
                if isCurrentDevicePrimaryHealthSource {
                    NavigationLink { canopyWorkoutCaloriesSettings } label: { CanopyWorkoutCaloriesRow() }
                        .canopyTap(.plain)
                }
                CanopySettingToggle(title: "Meal reminders", detail: "When you miss a meal you usually log", isOn: $smartMealRemindersEnabled)
                CanopyMenuSetting()
            }
        }
    }

    private var canopyWorkoutCaloriesSettings: some View {
        CanopySettingsPage(title: "Workout calories") {
            // Today's workouts are read again, so they count the new way.
            CanopyWorkoutFormulas { Task { await healthKitService.refreshWorkouts() } }
        }
    }

    /// Settings for AI show only to someone who can use it, and the ones that run by themselves only when uses aren't counted.
    private var canopyAISettings: some View {
        let access = CanopyAIAccess.shared
        return CanopySettingsPage(title: "AI & permissions") {
            // Always here: the plans must be findable even when the plan couldn't be checked.
            CanopySettingsCard(title: "Subscription") { CanopySubscriptionSettings() }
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
            if !access.isLocked {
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
                    if access.runsByItself {
                        CanopySettingToggle(title: "Estimate unclear servings", detail: "When a label only says “serving” or “each”", isOn: $useAIBaseServings)
                    }
                }
            }
            // Nothing is left for this card once the free estimates are gone.
            if access.runsByItself || (!access.usesPhone && !access.isLocked) {
                CanopySettingsCard(title: "On this \(UIDevice.current.model)") {
                    // With a plan, everyone's labels are read on the iPhone.
                    if access.plan == .open { CanopyOnDeviceSetting() }
                    // Without Pro estimates, the iPhone is used with or without a connection.
                    if !access.usesPhone, !access.isLocked { CanopyOfflineSetting() }
                    if access.runsByItself { CanopyScreenshotSetting() }
                }
            }
        }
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
    }

    private var canopySyncSettings: some View {
        CanopySettingsCard(title: "Sync") {
            Observing {
                let showsRecovery = cloudSyncStatus.level == .warning || cloudSyncStatus.level == .error
                let status = showsRecovery ? cloudSyncStatus.title + "\n" + cloudSyncStatus.detail : cloudSyncStatus.title
                let isSyncing = cloudSyncStatus.isInFlight && !cloudSyncStatus.isSwitchingPrimary
                CanopySettingRow(title: "iCloud", detail: isSyncing ? "Syncing…" : status) {
                    Button("Sync now") { Task(priority: .utility) { await bootstrapCloudSync(trigger: .manual) } }
                        .canopyTap(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(Canopy.accent)
                        .disabled(cloudSyncStatus.isInFlight)
                }
            }
            if isCurrentDevicePrimaryHealthSource {
                CanopySettingValue(title: "Primary device", value: "This \(UIDevice.current.model)")
            } else {
                Observing {
                    let failure = cloudSyncStatus.primarySwitchFailure
                    let detail = failure.map { primaryHealthSourceStatusText + "\n" + $0.title + "\n" + $0.detail }
                    let status = cloudSyncStatus.isSwitchingPrimary ? "Checking Apple Health and iCloud…" : detail ?? primaryHealthSourceStatusText
                    CanopySettingRow(title: "Primary device", detail: status) {
                        Button("Make primary") { makeThisDevicePrimaryHealthSource() }
                            .canopyTap(.bordered)
                            .buttonBorderShape(.capsule)
                            .tint(Canopy.accent)
                            .disabled(cloudSyncStatus.isInFlight)
                            .accessibilityLabel("Make this device primary")
                    }
                }
                if cloudProgressUpdatedAt > 0 {
                    CanopySettingValue(
                        title: "Goals updated",
                        value: Date(timeIntervalSince1970: cloudProgressUpdatedAt).formatted(.relative(presentation: .named))
                    )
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
        CanopySettingsPage(title: "Appearance", usesSolidBar: true) {
            CanopySettingsCard(title: "Theme", titleDetail: CanopyThemeStore.shared.theme.title) {
                CanopyThemePicker()
            }
            CanopySettingsCard(title: "Light or dark") {
                CanopyAppearancePicker()
            }
        }
        .toolbarBackground(Canopy.head, for: .navigationBar)
        // iOS shows an alert after every icon change, so trying several themes changes the icon once, at the end.
        // Leaving the app from here changes it too, in `handleScenePhaseChange`.
        .onAppear { AppIconManager.isPickingTheme = true }
        .onDisappear {
            AppIconManager.isPickingTheme = false
            AppIconManager.apply(selectedAppIconChoice, themeRaw: appThemeStyleRaw)
        }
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
    }
}

// MARK: - Pieces

/// A page of cards. The sheet's rounded corners stay in place while the cards scroll under them.
private struct CanopySettingsPage<Cards: View>: View {
    let title: String
    var usesSolidBar = false
    @ViewBuilder let cards: Cards

    var body: some View {
        CanopyScreen(title: title, showsHeader: false, isStill: true, usesSolidBar: usesSolidBar) {
            EmptyView()
        } rows: {
            VStack(spacing: 20) { cards }
                .padding(.horizontal, 16)
                .padding(.top, 18)
        }
        .overlay(alignment: .top) { CanopyPadCorners() }
        .canopyBackHaptic()
    }
}

/// Settings that belong together, with a line between each.
private struct CanopySettingsCard<Rows: View>: View {
    var title: String?
    /// What is picked, beside the title.
    var titleDetail: String?
    /// How far in the lines start.
    var lineInset: CGFloat = 16
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                HStack(spacing: 8) {
                    Text(title).fontWeight(.semibold)
                    if let titleDetail { Text(titleDetail) }
                }
                .font(.subheadline)
                .foregroundStyle(Canopy.secondary)
                .padding(.horizontal, 16)
                .accessibilityElement(children: .combine)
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

private struct CanopyWorkoutCaloriesRow: View {
    @AppStorage(WorkoutCalorieRules.key) private var storedRules = ""

    var body: some View {
        CanopySettingValue(
            title: "Workout calories",
            value: (WorkoutCalorieRules(data: storedRules) ?? WorkoutCalorieRules()).summary, showsChevron: true
        )
    }
}

/// The workouts that use the app's formulas, each with a checkmark.
private struct CanopyWorkoutFormulas: View {
    let onChange: () -> Void

    @AppStorage(WorkoutCalorieRules.key) private var storedRules = ""

    private var rules: WorkoutCalorieRules { WorkoutCalorieRules(data: storedRules) ?? WorkoutCalorieRules() }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CanopySettingsCard(title: "Use the app’s formulas for") {
                ForEach(WorkoutCalorieRules.Kind.choices) { kind in
                    let isOn = rules.source(for: kind) == .estimate
                    Button { set(kind, to: isOn ? .health : .estimate) } label: {
                        HStack(spacing: 12) {
                            Text(kind.title).foregroundStyle(Canopy.ink)
                            Spacer(minLength: 0)
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(Canopy.accent)
                                .opacity(isOn ? 1 : 0)
                                .accessibilityHidden(true)
                        }
                        .canopySettingRow()
                    }
                    .canopyTap(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            Text("All other workouts use Apple Health.")
                .font(.subheadline)
                .foregroundStyle(Canopy.secondary)
                .padding(.horizontal, 16)
        }
        .sensoryFeedback(.selection, trigger: storedRules)
    }

    private func set(_ kind: WorkoutCalorieRules.Kind, to source: WorkoutCalorieRules.Source) {
        var rules = rules
        rules.set(source, for: kind, from: CalorieModelEngine.dayIdentifier())
        guard let data = StableJSON.string(rules) else { return }
        storedRules = data
        onChange()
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

/// Each theme as a dot of its two main colors. The small pages under Light or dark show the rest of the picked one.
struct CanopyThemePicker: View {
    /// Around the picked one.
    var ring = Canopy.accent

    var body: some View {
        HStack(spacing: 0) {
            ForEach(CanopyTheme.allCases) { theme in
                let isPicked = theme == CanopyThemeStore.shared.theme
                Button { pick(theme) } label: {
                    CanopyThemeDot(palette: CanopyThemeStore.palette(theme))
                        .frame(width: 40, height: 40)
                        .padding(6)
                        .overlay {
                            if isPicked { Circle().strokeBorder(ring, lineWidth: 3) }
                        }
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .contentShape(.rect)
                }
                .canopyTap(.plain)
                .accessibilityLabel(theme.title)
                .accessibilityAddTraits(isPicked ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 12)
        .sensoryFeedback(.selection, trigger: CanopyThemeStore.shared.theme)
    }

    private func pick(_ theme: CanopyTheme) {
        guard theme != CanopyThemeStore.shared.theme else { return }
        CanopyThemeStore.shared.pick(theme)
        CanopyThemeStore.shared.shareSoon()
    }
}

/// The header's color with the arc's across one half, the same in light and dark.
private struct CanopyThemeDot: View {
    let palette: CanopyPalette

    var body: some View {
        palette.head
            .overlay {
                Path { path in
                    path.addLines([CGPoint(x: 40, y: 0), CGPoint(x: 40, y: 40), CGPoint(x: 0, y: 40)])
                    path.closeSubpath()
                }
                .fill(palette.arc)
            }
            .clipShape(.circle)
            .environment(\.colorScheme, .light)
    }
}

/// Light, dark or the device's own, each as a small Today page in the picked theme.
private struct CanopyAppearancePicker: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let store = CanopyThemeStore.shared
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: typeSize.isAccessibilitySize ? 2 : 3)
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(CanopyAppearance.allCases) { appearance in
                let isPicked = appearance == store.appearance
                Button {
                    guard !isPicked else { return }
                    Haptics.impact(.light)
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { store.pick(appearance) }
                    store.shareSoon()
                } label: {
                    VStack(spacing: 9) {
                        CanopyAppearancePicture(appearance: appearance)
                        Text(appearance.title)
                            .font(.subheadline.weight(isPicked ? .semibold : .regular))
                            .foregroundStyle(isPicked ? Canopy.ink : Canopy.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                    .frame(maxWidth: .infinity)
                    .background(isPicked ? Canopy.pickedOnCard : .clear, in: .rect(cornerRadius: 16, style: .continuous))
                    .contentShape(.rect)
                }
                .buttonStyle(AppearanceButtonStyle())
                .accessibilityAddTraits(isPicked ? .isSelected : [])
            }
        }
        .padding(8)
    }
}

// Keep the preview colors stable while the window changes appearance.
private struct AppearanceButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

/// Today in one appearance, or half in each for the device's own.
private struct CanopyAppearancePicture: View {
    let appearance: CanopyAppearance

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        CanopySmallToday()
            .environment(\.colorScheme, appearance == .dark ? .dark : .light)
            .overlay {
                if appearance == .system {
                    CanopySmallToday()
                        .environment(\.colorScheme, .dark)
                        .mask(alignment: .trailing) { Rectangle().frame(width: CanopySmallToday.size.width / 2) }
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(Canopy.ink.opacity(0.14), lineWidth: 1) }
            .accessibilityHidden(true)
    }
}

/// The header with its arc, and two meals under it.
private struct CanopySmallToday: View {
    static let size = CGSize(width: 76, height: 112)

    var body: some View {
        let style = StrokeStyle(lineWidth: 5, lineCap: .round)
        VStack(spacing: 0) {
            ZStack {
                Circle().trim(from: 0.5, to: 1).stroke(Canopy.headTrack, style: style)
                Circle().trim(from: 0.5, to: 0.81).stroke(Canopy.arc, style: style)
            }
            .frame(width: 46, height: 46)
            .padding(.top, 13)
            // Only the top half of the circle is drawn.
            .frame(height: 45, alignment: .top)
            VStack(spacing: 5) {
                meal(Canopy.breakfast)
                meal(Canopy.lunch)
            }
            .padding(.horizontal, 6)
            .padding(.top, 7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Canopy.background, in: .rect(topLeadingRadius: 9, topTrailingRadius: 9))
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Canopy.head)
    }

    private func meal(_ tint: CanopyPalette.Tint) -> some View {
        VStack(spacing: 0) {
            tint.bar.frame(height: 9)
            HStack {
                Capsule().fill(Canopy.secondary.opacity(0.55)).frame(width: 29, height: 4)
                Spacer(minLength: 0)
                Capsule().fill(Canopy.ink.opacity(0.75)).frame(width: 12, height: 4)
            }
            .padding(.horizontal, 6)
            .frame(height: 18)
        }
        .background(Canopy.mealCard)
        .clipShape(.rect(cornerRadius: 6, style: .continuous))
    }
}

extension CanopyTheme {
    /// The app icon can't be shown inside the app, so this is a small copy of the theme's.
    fileprivate var iconPicture: String { self == .blue ? "AppIconPictureStandard" : "AppIconPictureTheme\(title)" }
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

/// The subscription: what someone has, and the way to get it or change it.
private struct CanopySubscriptionSettings: View {
    @State private var asking: CanopyAILock?
    @Environment(\.openURL) private var openURL
    @State private var restoreMessage: String?
    @State private var restoring = false
    @State private var hasCopiedID = false

    var body: some View {
        let access = CanopyAIAccess.shared
        switch access.plan {
        case .open, .free:
            CanopySettingRow(title: "AI subscription", detail: access.freeLeft.map(status) ?? "Monthly or yearly") {
                Button("See plans") { asking = .settings }
                    .canopyTap(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Canopy.accent)
            }
            .canopySubscribeSheet($asking)
            // Not known yet, or the check at launch failed.
            .task { if access.plan == .open { await access.refreshAccess(force: await CanopyStoreKit.hasEntitlement()) } }
            Button {
                Task {
                    restoring = true
                    defer { restoring = false }
                    do { restoreMessage = try await access.restorePurchases() ? "Subscription restored." : "No active subscription found." }
                    catch { restoreMessage = "Could not restore purchases. Try again." }
                }
            } label: { CanopySettingLink(title: restoring ? "Restoring…" : "Restore purchases", symbol: "arrow.counterclockwise") }
                .canopyTap(.plain)
                .disabled(restoring)
            if let restoreMessage { Text(restoreMessage).font(.footnote).foregroundStyle(Canopy.secondary).canopySettingRow() }
        case let .subscribed(plan):
            CanopySettingRow(title: "AI subscription", detail: "\(plan.rawValue)\(renewal())") {
                Button("Manage") { openURL(URL(string: "https://apps.apple.com/account/subscriptions")!) }
                    .canopyTap(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Canopy.accent)
            }
        case .included:
            CanopySettingValue(title: "AI subscription", value: "Included for you")
        }
        if access.plan != .open { accountID }
    }

    /// Someone sends this to have their account included, or to get help with a subscription.
    @ViewBuilder
    private var accountID: some View {
        if let supportID = CanopyAIAccess.shared.supportID ?? (CanopyStoreKit.isPreview ? "7F3K-92QD" : nil) {
            Button {
                UIPasteboard.general.string = supportID
                Haptics.notification(.success)
                hasCopiedID = true
            } label: {
                CanopySettingRow(title: "Your ID", detail: hasCopiedID ? "Copied" : "Send this if you need help with AI") {
                    Image(systemName: hasCopiedID ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(Canopy.accent)
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .canopyTap(.plain)
            .accessibilityHint("Copies it")
            .task(id: hasCopiedID) {
                guard hasCopiedID, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
                hasCopiedID = false
            }
        }
    }

    private func status(_ left: Int) -> String {
        let access = CanopyAIAccess.shared
        if access.usesPhone { return "Free estimates on this iPhone" }
        if access.phone == .missing { return left > 0 ? "\(left) free \(left == 1 ? "try" : "tries") left" : "Free tries used" }
        return left > 0 ? "\(left) \(CanopyPro.name) \(left == 1 ? "estimate" : "estimates") left" : "Free \(CanopyPro.estimates) used"
    }

    private func renewal() -> String {
        guard let date = CanopyAIAccess.shared.subscriptionExpiration else { return "" }
        let verb = CanopyAIAccess.shared.subscriptionRenews ? "renews" : "ends"
        return ", \(verb) \(date.formatted(.dateTime.month(.abbreviated).day().year()))"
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
            isOn: Binding(get: { isEnabled }, set: { FoodSharing.answer($0) })
        )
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
