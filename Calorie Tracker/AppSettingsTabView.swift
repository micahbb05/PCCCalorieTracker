import Photos
import SwiftUI

struct AppSettingsTabView: View {
    @Binding var trackedNutrientKeys: [String]
    let availableNutrients: [NutrientDefinition]
    @Binding var selectedAppIconChoiceRaw: String
    @Binding var useAIBaseServings: Bool
    @Binding var aiPortionMeasurementPreferenceRaw: String
    @Binding var smartMealRemindersEnabled: Bool
    @Binding var appThemeStyleRaw: String
    let cloudSyncStatusTitle: String
    let cloudSyncStatusDetail: String
    let cloudSyncStatusTint: Color
    let cloudSyncLastSuccessText: String
    let isCloudSyncInFlight: Bool
    let onRetryCloudSync: () -> Void
    let primaryHealthSourceStatusText: String
    let isCurrentDevicePrimaryHealthSource: Bool
    let onMakePrimaryHealthSource: () -> Void
    let chatGPTMirrorStatusMessage: String
    let chatGPTMirrorLastSyncText: String
    let chatGPTPairingCode: ChatGPTPairingCodeResponse?
    let chatGPTMirrorErrorMessage: String?
    let isChatGPTMirrorSyncInFlight: Bool
    let onCreateChatGPTPairingCode: () -> Void
    let onSyncChatGPTMirror: () -> Void
    let onRevokeChatGPTMirror: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(NutritionScreenshotDetector.enabledDefaultsKey) private var screenshotDetectionEnabled = false
    @State private var screenshotDetectionAccessMessage: String?

    private var isBlueprint: Bool { appThemeStyleRaw == AppThemeStyle.blueprint.rawValue }

    private var cardSurface: Color {
        AppTheme.cardSurface(for: activeThemeStyle)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(cardSurface)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(secondaryTextColor.opacity(0.18), lineWidth: 1)
            )
    }

    private var titleColor: Color {
        isBlueprint ? Color(red: 0.95, green: 0.96, blue: 0.98) : Color(red: 0.961, green: 0.941, blue: 0.902)
    }

    private var secondaryTextColor: Color {
        colorScheme == .dark ? AppTheme.secondaryText : Color(red: 0.45, green: 0.42, blue: 0.38)
    }

    private var activeThemeStyle: AppThemeStyle {
        AppThemeStyle(rawValue: appThemeStyleRaw) ?? .ember
    }

    private var nutritionAccentColor: Color {
        AppTheme.accent(for: activeThemeStyle)
    }

    private var nutritionNeutralColor: Color {
        AppTheme.neutral(for: activeThemeStyle)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard(
                title: "Nutrition Tracking",
                subtitle: "Choose which nutrients appear throughout the app."
            ) {
                NutrientSelectionList(
                    trackedNutrientKeys: $trackedNutrientKeys,
                    availableNutrients: availableNutrients,
                    accentColor: nutritionAccentColor,
                    neutralColor: nutritionNeutralColor
                )
            }

            settingsCard(title: "App Appearance") {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Theme")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(titleColor)

                        Picker("Theme", selection: $appThemeStyleRaw) {
                            ForEach(AppThemeStyle.allCases) { style in
                                Text(style.title).tag(style.rawValue)
                            }
                        }
                        .accessibilityLabel("App Theme")
                        .pickerStyle(.segmented)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Icon")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(titleColor)

                        Picker("Icon", selection: selectedAppIconBinding) {
                            ForEach(AppIconChoice.allCases) { option in
                                Text(option.title).tag(option.rawValue)
                            }
                        }
                        .accessibilityLabel("App Icon")
                        .pickerStyle(.segmented)
                    }
                }
            }

            settingsCard(title: "AI Features") {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Let AI adjust base servings")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(titleColor)
                        }

                        Spacer(minLength: 0)

                        settingsSwitchButton(isOn: $useAIBaseServings, label: "Let AI adjust base servings")
                    }

                    Text("Only affects AI plate estimates for items with unclear menu units like \"serving\" or \"each.\" When on, AI can infer the base serving. When off, the menu serving is used.")
                        .font(.caption)
                        .foregroundStyle(secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)

                    Divider()
                        .overlay(secondaryTextColor.opacity(0.2))

                    HStack(alignment: .top, spacing: 12) {
                        Text("Detect nutrition screenshots")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(titleColor)

                        Spacer(minLength: 0)

                        settingsSwitchButton(isOn: screenshotDetectionBinding, label: "Detect nutrition screenshots")
                    }

                    Text(screenshotDetectionAccessMessage ?? "When you open the app, screenshots from the last 20 minutes are checked on your iPhone for nutrition labels or calorie and macro lists. Only matching screenshots are sent to Smart Log. Needs full photo library access.")
                        .font(.caption)
                        .foregroundStyle(screenshotDetectionAccessMessage == nil ? secondaryTextColor : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)

                    Divider()
                        .overlay(secondaryTextColor.opacity(0.2))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("AI portion units")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(titleColor)

                        Picker("AI portion units", selection: aiPortionMeasurementPreferenceBinding) {
                            ForEach(AIPortionMeasurementPreference.allCases) { preference in
                                Text(preference.title).tag(preference.rawValue)
                            }
                        }
                        .accessibilityLabel("AI Portion Units")
                        .pickerStyle(.segmented)

                        Text("Applies to Smart Log, text meal logging, food photos, and nutrition label scans when AI has more than one reasonable way to describe a serving.")
                            .font(.caption)
                            .foregroundStyle(secondaryTextColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            settingsCard(title: "ChatGPT", subtitle: "Connect ChatGPT to log food, save quick adds, save recipes, and read recent weight and intake history.") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "sparkles.rectangle.stack")
                            .symbolRenderingMode(.monochrome)
                            .foregroundStyle(nutritionAccentColor)
                            .frame(width: 22)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(chatGPTMirrorStatusMessage)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(titleColor)

                            Text("Last sync: \(chatGPTMirrorLastSyncText)")
                                .font(.caption)
                                .foregroundStyle(secondaryTextColor)
                        }
                    }

                    if let chatGPTPairingCode {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(chatGPTPairingCode.code)
                                .font(.system(.title2, design: .monospaced).weight(.bold))
                                .foregroundStyle(titleColor)
                                .textSelection(.enabled)

                            Text("Expires \(chatGPTPairingCode.expiresAt.formatted(date: .omitted, time: .shortened)).")
                                .font(.caption)
                                .foregroundStyle(secondaryTextColor)
                        }
                    }

                    if let chatGPTMirrorErrorMessage, !chatGPTMirrorErrorMessage.isEmpty {
                        Text(chatGPTMirrorErrorMessage)
                            .font(.caption)
                            .foregroundStyle(AppTheme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: 10) {
                        Button {
                            onCreateChatGPTPairingCode()
                        } label: {
                            Label("Connect", systemImage: "link")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(nutritionAccentColor)

                        Button {
                            onSyncChatGPTMirror()
                        } label: {
                            Label("Sync", systemImage: "arrow.triangle.2.circlepath")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .disabled(isChatGPTMirrorSyncInFlight)

                    Button(role: .destructive) {
                        onRevokeChatGPTMirror()
                    } label: {
                        Label("Revoke ChatGPT Access", systemImage: "xmark.shield")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isChatGPTMirrorSyncInFlight)
                }
            }

            settingsCard(title: "Reminders") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Smart meal reminders")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(titleColor)
                        }

                        Spacer(minLength: 0)

                        settingsSwitchButton(isOn: $smartMealRemindersEnabled, label: "Smart meal reminders")
                    }

                    Text("Learns the meal types and times you usually log, then reminds you only after that meal appears to be missed.")
                        .font(.caption)
                        .foregroundStyle(secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            settingsCard(title: "Health Source", subtitle: "Choose which device supplies Health workouts and body details for synced calorie estimates.") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: isCurrentDevicePrimaryHealthSource ? "checkmark.circle.fill" : "iphone.gen3")
                            .symbolRenderingMode(.monochrome)
                            .foregroundStyle(isCurrentDevicePrimaryHealthSource ? AppTheme.success : nutritionAccentColor)
                            .frame(width: 22)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(primaryHealthSourceStatusText)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(titleColor)

                            Text("Use this when switching phones so workouts, steps, and Health profile data come from the phone you actually carry.")
                                .font(.caption)
                                .foregroundStyle(secondaryTextColor)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Button {
                        onMakePrimaryHealthSource()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.seal")
                            Text(isCurrentDevicePrimaryHealthSource ? "This Device Is Primary" : "Make This Device Primary")
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(nutritionAccentColor)
                    .disabled(isCurrentDevicePrimaryHealthSource)
                }
            }

        }
        .onAppear(perform: normalizePickerSelections)
    }

    private var selectedAppIconBinding: Binding<String> {
        Binding(
            get: {
                AppIconChoice(rawValue: selectedAppIconChoiceRaw)?.rawValue
                    ?? AppIconChoice.standard.rawValue
            },
            set: { newValue in
                selectedAppIconChoiceRaw = AppIconChoice(rawValue: newValue)?.rawValue
                    ?? AppIconChoice.standard.rawValue
            }
        )
    }

    private var aiPortionMeasurementPreferenceBinding: Binding<String> {
        Binding(
            get: {
                AIPortionMeasurementPreference(rawValue: aiPortionMeasurementPreferenceRaw)?.rawValue
                    ?? AIPortionMeasurementPreference.preferWeight.rawValue
            },
            set: { newValue in
                aiPortionMeasurementPreferenceRaw = AIPortionMeasurementPreference(rawValue: newValue)?.rawValue
                    ?? AIPortionMeasurementPreference.preferWeight.rawValue
            }
        )
    }

    private func normalizePickerSelections() {
        if AppIconChoice(rawValue: selectedAppIconChoiceRaw) == nil {
            selectedAppIconChoiceRaw = AppIconChoice.standard.rawValue
        }
        if AIPortionMeasurementPreference(rawValue: aiPortionMeasurementPreferenceRaw) == nil {
            aiPortionMeasurementPreferenceRaw = AIPortionMeasurementPreference.preferWeight.rawValue
        }
    }

    private var screenshotDetectionBinding: Binding<Bool> {
        Binding(
            get: { screenshotDetectionEnabled },
            set: { newValue in
                guard newValue else {
                    screenshotDetectionEnabled = false
                    screenshotDetectionAccessMessage = nil
                    return
                }
                Task { @MainActor in
                    let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                    if status == .authorized {
                        screenshotDetectionEnabled = true
                        screenshotDetectionAccessMessage = nil
                    } else {
                        screenshotDetectionEnabled = false
                        screenshotDetectionAccessMessage = status == .limited
                            ? "Limited photo access can't see new screenshots. Allow Full Access for Calorie Tracker in Settings → Privacy & Security → Photos."
                            : "Photo access is off. Allow Full Access for Calorie Tracker in Settings → Privacy & Security → Photos."
                    }
                }
            }
        )
    }

    private func settingsSwitchButton(isOn: Binding<Bool>, label: String) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            ZStack(alignment: isOn.wrappedValue ? .trailing : .leading) {
                Capsule(style: .continuous)
                    .fill(isOn.wrappedValue ? nutritionAccentColor : secondaryTextColor.opacity(0.24))
                    .frame(width: 52, height: 32)

                Circle()
                    .fill(Color.white)
                    .frame(width: 26, height: 26)
                    .shadow(color: Color.black.opacity(0.18), radius: 2, y: 1)
                    .padding(.horizontal, 3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn.wrappedValue ? "On" : "Off")
        .accessibilityHint("Toggles this setting")
    }

    private func settingsCard<Content: View>(
        title: String,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(titleColor)

            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(cardBackground)
    }
}
