import SwiftUI
import UIKit

struct QuickAddEditorView: View {
    private struct AIImportCandidate: Identifiable {
        enum Origin {
            case photoReal
            case photoEstimated
            case nutritionLabel
            case statedMacros
            case textReal
            case textEstimated

            var subtitle: String {
                switch self {
                case .photoReal:
                    return "AI photo web match"
                case .photoEstimated:
                    return "AI photo estimate"
                case .nutritionLabel:
                    return "AI nutrition label"
                case .statedMacros:
                    return "Macros from screenshot"
                case .textReal:
                    return "AI text web match"
                case .textEstimated:
                    return "AI text estimate"
                }
            }
        }

        let id = UUID()
        let name: String
        let calories: Int
        let nutrientValues: [String: Int]
        let servingAmount: Double
        let servingUnit: String
        let origin: Origin
    }

    let item: QuickAddFood?
    let initialSection: QuickAddSectionClassifier.Section
    let trackedNutrientKeys: [String]
    let storedVenueMenus: [DiningVenue: [NutrisliceMenuService.MenuType: NutrisliceMenu]]
    let surfacePrimary: Color
    let surfaceSecondary: Color
    let textPrimary: Color
    let textSecondary: Color
    let accent: Color
    let onSave: (QuickAddFood, QuickAddSectionClassifier.Section) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var nameText: String
    @State private var caloriesText: String
    @State private var servingAmountText: String
    @State private var servingUnitText: String
    @State private var selectedSection: QuickAddSectionClassifier.Section
    @State private var nutrientTexts: [String: String]
    @State private var preservedHiddenNutrients: [String: Int]
    @State private var isKeyboardVisible = false
    @State private var selectedMenuVenue: DiningVenue = .fourWinds
    @State private var importedMenu: NutrisliceMenu = .empty
    @State private var isMenuLoading = false
    @State private var menuLoadError: String?
    @State private var isMenuImportPresented = false
    @State private var isBarcodeScannerPresented = false
    @State private var hasScannedBarcodeInCurrentSheet = false
    @State private var isBarcodeLookupInFlight = false
    @State private var barcodeLookupError: String?
    @State private var isUSDASearchPresented = false
    @State private var usdaSearchText = ""
    @State private var usdaSearchResults: [USDAFoodSearchResult] = []
    @State private var isUSDASearchLoading = false
    @State private var usdaSearchError: String?
    @State private var hasCompletedUSDASearch = false
    @State private var latestFoodSearchRequestID = 0
    @State private var usdaSearchDebounceTask: Task<Void, Never>?
    @State private var usdaSearchTask: Task<Void, Never>?
    @State private var isUSDASearchKeyboardVisible = false
    @State private var aiImportRequestedPickerSource: PlateImagePickerView.Source?
    @State private var isAITextImportPresented = false
    @State private var isAITextImportKeyboardVisible = false
    @State private var aiImportTextInput = ""
    @State private var isAIImportLoading = false
    @State private var aiImportError: String?
    @State private var aiImportCandidates: [AIImportCandidate] = []
    @State private var isAIImportSelectionPresented = false
    @State private var isBaseServingAdjustmentPresented = false

    private let menuService = NutrisliceMenuService()
    private let openFoodFactsService = OpenFoodFactsService()
    private let usdaFoodService = USDAFoodService()
    private let aiFoodPhotoService = AIFoodPhotoService()
    private let aiTextMealService = AITextMealService()
    @AppStorage("aiPortionMeasurementPreferenceRaw") private var aiPortionMeasurementPreferenceRaw: String = AIPortionMeasurementPreference.preferWeight.rawValue

    private var aiPortionMeasurementPreference: AIPortionMeasurementPreference {
        AIPortionMeasurementPreference(rawValue: aiPortionMeasurementPreferenceRaw) ?? .preferWeight
    }

    init(
        item: QuickAddFood?,
        initialSection: QuickAddSectionClassifier.Section,
        trackedNutrientKeys: [String],
        storedVenueMenus: [DiningVenue: [NutrisliceMenuService.MenuType: NutrisliceMenu]],
        surfacePrimary: Color,
        surfaceSecondary: Color,
        textPrimary: Color,
        textSecondary: Color,
        accent: Color,
        onSave: @escaping (QuickAddFood, QuickAddSectionClassifier.Section) -> Void
    ) {
        self.item = item
        self.initialSection = initialSection
        self.trackedNutrientKeys = trackedNutrientKeys
        self.storedVenueMenus = storedVenueMenus
        self.surfacePrimary = surfacePrimary
        self.surfaceSecondary = surfaceSecondary
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.accent = accent
        self.onSave = onSave
        _nameText = State(initialValue: item?.name ?? "")
        _caloriesText = State(initialValue: item.map { $0.calories == 0 ? "" : "\($0.calories)" } ?? "")
        _servingAmountText = State(initialValue: formatServingSelectorAmount(item?.servingAmount ?? 1))
        _servingUnitText = State(initialValue: item?.servingUnit ?? "serving")
        _selectedSection = State(initialValue: initialSection)
        let editableNutrients = QuickAddEditorView.editableNutrientDefinitions(for: item, trackedNutrientKeys: trackedNutrientKeys)
        _nutrientTexts = State(initialValue: editableNutrients.reduce(into: [:]) { partialResult, nutrient in
            let value = item?.nutrientValues[nutrient.key] ?? 0
            partialResult[nutrient.key] = value == 0 ? "" : "\(value)"
        })
        let editableKeys = Set(editableNutrients.map(\.key))
        _preservedHiddenNutrients = State(initialValue: (item?.nutrientValues ?? [:]).filter { !editableKeys.contains($0.key) })
    }

    private var editableNutrients: [NutrientDefinition] {
        Self.editableNutrientDefinitions(for: item, trackedNutrientKeys: trackedNutrientKeys)
    }

    private var isCreatingNewQuickAdd: Bool {
        item == nil
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: AppTheme.sheetBackgroundGradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            Button {
                                dismiss()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "chevron.left")
                                        .font(.caption.weight(.bold))
                                    Text("Cancel")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                            }
                            .buttonStyle(
                                QuickAddGhostCapsuleButtonStyle(
                                    surface: surfacePrimary,
                                    text: textPrimary,
                                    stroke: textSecondary
                                )
                            )
                            Spacer()
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(item == nil ? "New Quick Add" : "Edit Quick Add")
                                .font(.system(size: 32, weight: .bold, design: .default))
                                .foregroundStyle(textPrimary)
                            Text("Save a reusable food for one-tap adding.")
                                .font(.subheadline)
                                .foregroundStyle(textSecondary)
                        }

                        if isCreatingNewQuickAdd {
                            HStack(spacing: 10) {
                                Button {
                                    barcodeLookupError = nil
                                    hasScannedBarcodeInCurrentSheet = false
                                    isBarcodeScannerPresented = true
                                    Haptics.impact(.light)
                                } label: {
                                    Label("Scan Barcode", systemImage: "barcode.viewfinder")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                }
                                .buttonStyle(
                                    QuickAddSecondaryActionButtonStyle(
                                        surface: surfacePrimary,
                                        text: textPrimary,
                                        stroke: textSecondary
                                    )
                                )
                                .disabled(isBarcodeLookupInFlight)

                                Button {
                                    usdaSearchError = nil
                                    usdaSearchResults = []
                                    hasCompletedUSDASearch = false
                                    latestFoodSearchRequestID += 1
                                    usdaSearchText = ""
                                    isUSDASearchLoading = false
                                    usdaSearchDebounceTask?.cancel()
                                    usdaSearchTask?.cancel()
                                    usdaSearchDebounceTask = nil
                                    usdaSearchTask = nil
                                    isUSDASearchPresented = true
                                    Haptics.impact(.light)
                                } label: {
                                    Label("Search Food", systemImage: "magnifyingglass")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                }
                                .buttonStyle(
                                    QuickAddSecondaryActionButtonStyle(
                                        surface: surfacePrimary,
                                        text: textPrimary,
                                        stroke: textSecondary
                                    )
                                )
                            }

                            HStack(spacing: 10) {
                                Button {
                                    aiImportError = nil
                                    aiImportRequestedPickerSource = .camera
                                    Haptics.impact(.light)
                                } label: {
                                    Label("AI Camera", systemImage: "camera.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                }
                                .buttonStyle(
                                    QuickAddSecondaryActionButtonStyle(
                                        surface: surfacePrimary,
                                        text: textPrimary,
                                        stroke: textSecondary
                                    )
                                )
                                .disabled(isAIImportLoading)

                                Button {
                                    aiImportError = nil
                                    aiImportRequestedPickerSource = .photoLibrary
                                    Haptics.impact(.light)
                                } label: {
                                    Label("AI Library", systemImage: "photo.on.rectangle.angled")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                }
                                .buttonStyle(
                                    QuickAddSecondaryActionButtonStyle(
                                        surface: surfacePrimary,
                                        text: textPrimary,
                                        stroke: textSecondary
                                    )
                                )
                                .disabled(isAIImportLoading)
                            }

                            Button {
                                aiImportError = nil
                                isAITextImportPresented = true
                                Haptics.impact(.light)
                            } label: {
                                Label("AI Describe Food", systemImage: "text.bubble.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(
                                QuickAddSecondaryActionButtonStyle(
                                    surface: surfacePrimary,
                                    text: textPrimary,
                                    stroke: textSecondary
                                )
                            )
                            .disabled(isAIImportLoading)

                            if isAIImportLoading {
                                HStack(spacing: 10) {
                                    ProgressView()
                                        .controlSize(.small)
                                        .tint(accent)
                                    Text("Reading nutrition… you can keep editing.")
                                        .font(.caption)
                                        .foregroundStyle(textSecondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }

                            HStack(spacing: 10) {
                                ForEach(DiningVenue.allCases) { venue in
                                    Button {
                                        Haptics.impact(.light)
                                        Task {
                                            await loadPCCMenu(for: venue)
                                        }
                                    } label: {
                                        Text(venue.title)
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.82)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 10)
                                    }
                                    .buttonStyle(
                                        QuickAddVenueChipButtonStyle(
                                            isSelected: selectedMenuVenue == venue,
                                            accent: accent
                                        )
                                    )
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 14) {
                            labeledField("Food name") {
                                TextField("Food name", text: $nameText)
                                    .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
                            }

                            labeledField("Meal Group") {
                                Picker("Meal Group", selection: $selectedSection) {
                                    ForEach(QuickAddSectionClassifier.Section.allCases, id: \.self) { section in
                                        Text(section.title).tag(section)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }

                            if editableNutrients.isEmpty {
                                labeledField("Calories") {
                                    TextField("Calories", text: $caloriesText)
                                        .keyboardType(.numberPad)
                                        .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
                                }
                                servingFields
                            } else if editableNutrients.count.isMultiple(of: 2) {
                                labeledField("Calories") {
                                    TextField("Calories", text: $caloriesText)
                                        .keyboardType(.numberPad)
                                        .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
                                }
                                servingFields

                                Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                                    ForEach(Array(stride(from: 0, to: editableNutrients.count, by: 2)), id: \.self) { startIndex in
                                        GridRow {
                                            quickAddNutrientGridCell(at: startIndex)
                                            quickAddNutrientGridCell(at: startIndex + 1)
                                        }
                                    }
                                }
                            } else {
                                Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                                    GridRow {
                                        labeledField("Calories") {
                                            TextField("Calories", text: $caloriesText)
                                                .keyboardType(.numberPad)
                                                .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        quickAddNutrientGridCell(at: 0)
                                    }
                                    ForEach(Array(stride(from: 1, to: editableNutrients.count, by: 2)), id: \.self) { startIndex in
                                        GridRow {
                                            quickAddNutrientGridCell(at: startIndex)
                                            quickAddNutrientGridCell(at: startIndex + 1)
                                        }
                                    }
                                }
                                servingFields
                            }

                            Button {
                                dismissKeyboard()
                                isBaseServingAdjustmentPresented = true
                                Haptics.impact(.light)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "slider.horizontal.3")
                                    Text("Adjust Base Serving")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                            }
                            .buttonStyle(
                                QuickAddSecondaryActionButtonStyle(
                                    surface: surfacePrimary,
                                    text: textPrimary,
                                    stroke: textSecondary
                                )
                            )
                            .disabled(currentQuickAddDraft == nil)

                            if let errorText = validationError {
                                Text(errorText)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }

                            if let usdaSearchError, isCreatingNewQuickAdd {
                                Text(usdaSearchError)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }

                            if let menuLoadError, isCreatingNewQuickAdd {
                                Text(menuLoadError)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }

                            if let aiImportError, isCreatingNewQuickAdd {
                                Text(aiImportError)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(18)
                        .cardStyle(surface: surfacePrimary, stroke: textSecondary.opacity(0.18))
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                    .padding(.bottom, 120)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    save()
                } label: {
                    Text("Save Quick Add")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(QuickAddPrimaryButtonStyle(accent: accent))
                .disabled(!canSave)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 12)
                .background(
                    ZStack {
                        Rectangle().fill(.ultraThinMaterial)
                        LinearGradient(
                            colors: [surfacePrimary.opacity(0.24), surfacePrimary.opacity(0.96)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                    .ignoresSafeArea(edges: .bottom)
                )
            }
            .interactiveDismissDisabled(isKeyboardVisible)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
                let endFrame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .zero
                let keyboardHeight = max(0, UIScreen.main.bounds.height - endFrame.origin.y)
                isKeyboardVisible = keyboardHeight > 0
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isKeyboardVisible = false
            }
            .sheet(isPresented: $isMenuImportPresented) {
                QuickAddMenuImportView(
                    menu: $importedMenu,
                    sourceTitle: selectedMenuVenue.title,
                    mealTitle: menuService.currentMenuType().title,
                    isLoading: $isMenuLoading,
                    errorMessage: $menuLoadError,
                    surfacePrimary: surfacePrimary,
                    surfaceSecondary: surfaceSecondary,
                    textPrimary: textPrimary,
                    textSecondary: textSecondary,
                    accent: accent,
                    onRetry: {
                        await loadPCCMenu(for: selectedMenuVenue)
                    },
                    onSelect: { item in
                        applyImportedFood(
                            name: item.name,
                            calories: item.calories,
                            nutrientValues: item.nutrientValues,
                            servingAmount: item.servingAmount,
                            servingUnit: item.servingUnit
                        )
                        isMenuImportPresented = false
                    }
                )
            }
            .sheet(isPresented: $isBarcodeScannerPresented, onDismiss: {
                hasScannedBarcodeInCurrentSheet = false
            }) {
                quickAddBarcodeScannerSheet
            }
            .sheet(isPresented: $isUSDASearchPresented) {
                quickAddUSDASearchSheet
            }
            .fullScreenCover(item: $aiImportRequestedPickerSource) { source in
                PlateImagePickerView(
                    source: source,
                    onPicked: { data in
                        aiImportRequestedPickerSource = nil
                        Task {
                            await analyzeAIPhotoImport(data)
                        }
                    },
                    onCancel: {
                        aiImportRequestedPickerSource = nil
                    }
                )
                .ignoresSafeArea()
            }
            .sheet(isPresented: $isAITextImportPresented) {
                quickAddAITextImportSheet
            }
            .sheet(isPresented: $isAIImportSelectionPresented) {
                quickAddAIImportSelectionSheet
            }
            .sheet(isPresented: $isBaseServingAdjustmentPresented) {
                if let draft = currentQuickAddDraft {
                    QuickAddBaseServingSelectorSheetView(
                        item: draft,
                        trackedNutrientKeys: trackedNutrientKeys,
                        surfacePrimary: surfacePrimary,
                        surfaceSecondary: surfaceSecondary,
                        textPrimary: textPrimary,
                        textSecondary: textSecondary,
                        accent: accent
                    ) { adjustedItem in
                        applyAdjustedBaseServing(adjustedItem)
                    } onDismiss: {
                        isBaseServingAdjustmentPresented = false
                    }
                }
            }
        }
    }

    private func quickAddNutrientGridCell(at index: Int) -> some View {
        let nutrient = editableNutrients[index]
        let label = nutrient.unit.uppercased() == "CALORIES" ? nutrient.name : "\(nutrient.name) (\(nutrient.unit))"
        return labeledField(label, spacing: 8) {
            TextField(label, text: nutrientBinding(for: nutrient.key))
                .keyboardType(.numberPad)
                .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var parsedCalories: Int? {
        parseInput(caloriesText)
    }

    private var parsedServingAmount: Double? {
        parseServingAmount(servingAmountText)
    }

    private var parsedServingUnit: String? {
        let trimmed = servingUnitText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty ? "serving" : trimmed
    }

    private var editableNutrientKeys: Set<String> {
        Set(editableNutrients.map(\.key))
    }

    private var parsedNutrients: [String: Int]? {
        var result: [String: Int] = [:]
        for nutrient in editableNutrients {
            guard let parsed = parseInput(nutrientTexts[nutrient.key] ?? "") else {
                return nil
            }
            result[nutrient.key] = parsed
        }
        return result
    }

    private var currentQuickAddDraft: QuickAddFood? {
        guard
            let calories = parsedCalories,
            let nutrients = parsedNutrients,
            let servingAmount = parsedServingAmount,
            let servingUnit = parsedServingUnit
        else { return nil }

        let mergedNutrients = preservedHiddenNutrients.merging(nutrients) { _, new in new }
        return QuickAddFood(
            id: item?.id ?? UUID(),
            name: nameText,
            calories: calories,
            nutrientValues: mergedNutrients,
            servingAmount: servingAmount,
            servingUnit: servingUnit,
            createdAt: item?.createdAt ?? Date(),
            lastUsedAt: item?.lastUsedAt
        )
    }

    private var canSave: Bool {
        guard
            parsedCalories != nil,
            let nutrients = parsedNutrients
        else { return false }
        if parsedServingAmount == nil || parsedServingUnit == nil {
            return false
        }
        return (parsedCalories ?? 0) + nutrients.values.reduce(0, +) > 0 &&
            !nameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var validationError: String? {
        let hasAnyText = !nameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !caloriesText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            nutrientTexts.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        guard hasAnyText else { return nil }
        if nameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Enter a food name."
        }
        if parsedServingAmount == nil || parsedServingUnit == nil {
            return "Enter a valid base serving size and unit."
        }
        guard parsedCalories != nil, parsedNutrients != nil else {
            return "Use non-negative whole numbers."
        }
        return canSave ? nil : "Enter calories or nutrients above 0."
    }

    private func nutrientBinding(for key: String) -> Binding<String> {
        Binding(
            get: { nutrientTexts[key] ?? "" },
            set: { nutrientTexts[key] = $0 }
        )
    }

    private func labeledField<Content: View>(_ title: String, spacing: CGFloat = 6, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(textSecondary)
            content()
        }
    }

    private func parseInput(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return 0 }
        guard let value = Int(trimmed), value >= 0 else { return nil }
        return value
    }

    private func parseServingAmount(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return 1 }
        let normalized = trimmed.replacingOccurrences(of: ",", with: ".")
        guard let value = Double(normalized), value > 0 else { return nil }
        return value
    }

    @MainActor
    private func loadPCCMenu(for venue: DiningVenue) async {
        selectedMenuVenue = venue
        isMenuLoading = true
        menuLoadError = nil
        isMenuImportPresented = true

        let preferredMenuType = menuService.currentMenuType()
        let cachedMenusByType = storedVenueMenus[venue] ?? [:]

        if let preferredMenu = cachedMenusByType[preferredMenuType], !preferredMenu.lines.isEmpty {
            importedMenu = preferredMenu
        } else if let fallbackMenu = menuService
            .allMenuTypes
            .lazy
            .compactMap({ cachedMenusByType[$0] })
            .first(where: { !$0.lines.isEmpty }) {
            importedMenu = fallbackMenu
        } else {
            importedMenu = .empty
            menuLoadError = "No stored PCC menu is available yet for \(venue.title). Open the PCC Menu tab once to cache it."
        }

        isMenuLoading = false
    }

    @MainActor
    private func handleScannedBarcode(_ barcode: String) async {
        guard !isBarcodeLookupInFlight else { return }

        hasScannedBarcodeInCurrentSheet = true
        isBarcodeLookupInFlight = true
        barcodeLookupError = nil

        do {
            let product = try await openFoodFactsService.fetchProduct(for: barcode)
            applyImportedFood(
                name: product.name,
                calories: product.calories,
                nutrientValues: product.nutrientValues,
                servingAmount: product.servingAmount,
                servingUnit: product.servingUnit
            )
            isBarcodeLookupInFlight = false
            hasScannedBarcodeInCurrentSheet = false
            isBarcodeScannerPresented = false
            Haptics.notification(.success)
        } catch {
            isBarcodeLookupInFlight = false
            hasScannedBarcodeInCurrentSheet = false
            barcodeLookupError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Haptics.notification(.warning)
        }
    }

    private enum USDASearchTrigger {
        case automatic
        case manual
    }

    @MainActor
    private func scheduleUSDASearch(query: String? = nil, trigger: USDASearchTrigger) async {
        let resolvedQuery = (query ?? usdaSearchText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard resolvedQuery.count >= 2 else {
            latestFoodSearchRequestID += 1
            usdaSearchTask?.cancel()
            usdaSearchResults = []
            isUSDASearchLoading = false
            usdaSearchError = nil
            hasCompletedUSDASearch = false
            return
        }

        latestFoodSearchRequestID += 1
        let requestID = latestFoodSearchRequestID
        usdaSearchTask?.cancel()
        usdaSearchTask = Task {
            await runUSDASearch(query: resolvedQuery, requestID: requestID, trigger: trigger)
        }
    }

    @MainActor
    private func runUSDASearch(query: String, requestID: Int, trigger: USDASearchTrigger) async {
        isUSDASearchLoading = true
        usdaSearchError = nil

        do {
            let results = AppUI.isCanopy ? try await packagedFoods(query: query) : try await usdaFoodService.searchFoods(query: query)
            guard requestID == latestFoodSearchRequestID else { return }
            usdaSearchResults = results
            hasCompletedUSDASearch = true
            Haptics.selection()
        } catch {
            guard requestID == latestFoodSearchRequestID else { return }
            if isCancellationError(error) {
                isUSDASearchLoading = false
                return
            }

            usdaSearchResults = []
            hasCompletedUSDASearch = true
            if case USDAFoodError.noResults = error {
                usdaSearchError = nil
            } else if trigger == .automatic, case USDAFoodError.networkFailure = error {
                usdaSearchError = nil
            } else {
                usdaSearchError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                Haptics.notification(.warning)
            }
        }

        if requestID == latestFoodSearchRequestID {
            isUSDASearchLoading = false
        }
    }

    private func packagedFoods(query: String) async throws -> [USDAFoodSearchResult] {
        try await PackagedFoodSearch.shared.search(query).enumerated().map { index, food in
            USDAFoodSearchResult(
                fdcId: index,
                name: food.name,
                brand: food.brand,
                calories: food.calories,
                nutrientValues: food.nutrientValues,
                servingAmount: food.servingAmount,
                servingUnit: food.servingUnit,
                servingDescription: food.servingDescription
            )
        }
    }

    private func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError {
            return true
        }
        if let urlError = error as? URLError, urlError.code == .cancelled {
            return true
        }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == URLError.cancelled.rawValue
    }

    private func applyImportedFood(
        name: String,
        calories: Int,
        nutrientValues: [String: Int],
        servingAmount: Double? = nil,
        servingUnit: String? = nil
    ) {
        nameText = MealEntry.normalizedName(name)
        caloriesText = calories > 0 ? "\(calories)" : ""
        let editableKeys = Set(editableNutrients.map(\.key))
        preservedHiddenNutrients = nutrientValues.filter { !editableKeys.contains($0.key) }
        for nutrient in editableNutrients {
            let value = nutrientValues[nutrient.key] ?? 0
            nutrientTexts[nutrient.key] = value > 0 ? "\(value)" : ""
        }
        if let servingAmount, servingAmount > 0 {
            let normalizedServingUnit = (servingUnit ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if !normalizedServingUnit.isEmpty {
                servingAmountText = formatServingSelectorAmount(servingAmount)
                servingUnitText = normalizedServingUnit
            }
        }
        Haptics.notification(.success)
    }

    private func applyAdjustedBaseServing(_ adjustedItem: QuickAddFood) {
        caloriesText = adjustedItem.calories > 0 ? "\(adjustedItem.calories)" : ""
        servingAmountText = formatServingSelectorAmount(adjustedItem.servingAmount)
        servingUnitText = adjustedItem.servingUnit
        preservedHiddenNutrients = adjustedItem.nutrientValues.filter { !editableNutrientKeys.contains($0.key) }
        for nutrient in editableNutrients {
            let value = adjustedItem.nutrientValues[nutrient.key] ?? 0
            nutrientTexts[nutrient.key] = value == 0 ? "" : "\(value)"
        }
        isBaseServingAdjustmentPresented = false
        Haptics.notification(.success)
    }

    @MainActor
    private func analyzeAIPhotoImport(_ imageData: Data) async {
        guard !isAIImportLoading else { return }
        isAIImportLoading = true
        aiImportError = nil

        do {
            let result = try await aiFoodPhotoService.analyze(
                imageData: imageData,
                portionMeasurementPreference: aiPortionMeasurementPreference
            )
            let candidates = aiImportCandidates(from: result)
            handleAIImportCandidates(candidates)
        } catch {
            aiImportError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Haptics.notification(.warning)
        }

        isAIImportLoading = false
    }

    @MainActor
    private func analyzeAITextImport() async {
        guard !isAIImportLoading else { return }
        let prompt = aiImportTextInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else {
            aiImportError = "Describe what you ate."
            Haptics.notification(.warning)
            return
        }

        isAIImportLoading = true
        aiImportError = nil

        do {
            let result = try await aiTextMealService.analyze(
                mealText: prompt,
                portionMeasurementPreference: aiPortionMeasurementPreference
            )
            let candidates = aiImportCandidates(from: result)
            handleAIImportCandidates(candidates)
            if !candidates.isEmpty {
                isAITextImportPresented = false
            }
        } catch {
            aiImportError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Haptics.notification(.warning)
        }

        isAIImportLoading = false
    }

    private func aiImportCandidates(from result: AITextMealAnalysisResult) -> [AIImportCandidate] {
        result.items.map { item in
            var nutrientValues = NutrientCatalog.acceptedImportedNutrientValues(item.nutrients)
            if item.protein > 0, nutrientValues["g_protein"] == nil {
                nutrientValues["g_protein"] = item.protein
            }
            let baseCalories = max(item.calories, nutrientValues["calories"] ?? 0)
            nutrientValues.removeValue(forKey: "calories")
            let servingUnit = normalizedAIImportServingUnit(item.servingUnit)
            let scaledPortion = scaledAIPortion(
                name: item.name,
                baseServingAmount: item.servingAmount,
                servingUnit: servingUnit,
                servingItemsCount: item.servingItemsCount,
                estimatedServings: item.estimatedServings,
                estimatedItemCount: item.estimatedItemCount
            )
            return AIImportCandidate(
                name: item.name,
                calories: scaledImportedValue(baseCalories, by: scaledPortion.multiplier),
                nutrientValues: scaledImportedNutrients(nutrientValues, by: scaledPortion.multiplier),
                servingAmount: scaledPortion.servingAmount,
                servingUnit: servingUnit,
                origin: item.sourceType == "real" ? .textReal : .textEstimated
            )
        }
    }

    private func aiImportCandidates(from result: AIFoodPhotoAnalysisResult) -> [AIImportCandidate] {
        result.items.map { item in
            var nutrientValues = NutrientCatalog.acceptedImportedNutrientValues(item.nutrients)
            if item.protein > 0, nutrientValues["g_protein"] == nil {
                nutrientValues["g_protein"] = item.protein
            }
            let baseCalories = max(item.calories, nutrientValues["calories"] ?? 0)
            nutrientValues.removeValue(forKey: "calories")
            let labelServing = normalizedNutritionLabelImportServingIfNeeded(
                amount: item.servingAmount,
                unit: item.servingUnit,
                isNutritionLabel: result.mode == .nutritionLabel
            )
            let servingUnit = normalizedAIImportServingUnit(labelServing.unit)
            let scaledPortion = scaledAIPortion(
                name: item.name,
                baseServingAmount: labelServing.amount,
                servingUnit: servingUnit,
                servingItemsCount: item.servingItemsCount,
                estimatedServings: item.estimatedServings,
                estimatedItemCount: item.estimatedItemCount
            )
            let origin: AIImportCandidate.Origin
            if result.hasStatedMacros {
                origin = .statedMacros
            } else if result.mode == .nutritionLabel {
                origin = .nutritionLabel
            } else {
                origin = item.sourceType == .real ? .photoReal : .photoEstimated
            }
            return AIImportCandidate(
                name: item.name,
                calories: scaledImportedValue(baseCalories, by: scaledPortion.multiplier),
                nutrientValues: scaledImportedNutrients(nutrientValues, by: scaledPortion.multiplier),
                servingAmount: scaledPortion.servingAmount,
                servingUnit: servingUnit,
                origin: origin
            )
        }
    }

    private func scaledImportedValue(_ value: Int, by multiplier: Double) -> Int {
        Int((Double(max(value, 0)) * max(multiplier, 0.01)).rounded())
    }

    private func scaledImportedNutrients(_ nutrients: [String: Int], by multiplier: Double) -> [String: Int] {
        nutrients.reduce(into: [:]) { partialResult, entry in
            partialResult[entry.key] = scaledImportedValue(entry.value, by: multiplier)
        }
    }

    private func scaledAIPortion(
        name: String,
        baseServingAmount: Double,
        servingUnit: String,
        servingItemsCount: Double?,
        estimatedServings: Double,
        estimatedItemCount: Double?
    ) -> (servingAmount: Double, multiplier: Double) {
        let safeBaseServingAmount = max(baseServingAmount, 0.01)
        let safeEstimatedServings = max(min(estimatedServings, 100), 0.01)
        let safeServingItemsCount = (servingItemsCount ?? 0) > 0 ? servingItemsCount : nil
        let safeEstimatedItemCount = (estimatedItemCount ?? 0) > 0 ? estimatedItemCount : nil

        guard isLikelyCountServingUnit(name: name, unit: servingUnit) else {
            return (
                servingAmount: max(safeBaseServingAmount * safeEstimatedServings, 0.01),
                multiplier: safeEstimatedServings
            )
        }

        let baseItemCount = max(safeServingItemsCount ?? safeBaseServingAmount, 0.01)
        let consumedItemCount = max(safeEstimatedItemCount ?? (baseItemCount * safeEstimatedServings), 0.01)
        return (
            servingAmount: consumedItemCount,
            multiplier: max(consumedItemCount / baseItemCount, 0.01)
        )
    }

    private func isLikelyCountServingUnit(name: String, unit: String) -> Bool {
        let normalizedUnit = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let countUnits: Set<String> = [
            "piece", "pieces",
            "slice", "slices",
            "nugget", "nuggets",
            "sandwich", "sandwiches",
            "burger", "burgers",
            "taco", "tacos",
            "burrito", "burritos",
            "wrap", "wraps",
            "quesadilla", "quesadillas",
            "cookie", "cookies",
            "chip", "chips"
        ]
        if countUnits.contains(normalizedUnit) { return true }
        return normalizedName.contains("nugget")
            || normalizedName.contains("quesadilla")
            || normalizedName.contains("sandwich")
            || normalizedName.contains("burger")
            || normalizedName.contains("taco")
            || normalizedName.contains("burrito")
            || normalizedName.contains("wrap")
            || normalizedName.contains("cookie")
            || normalizedName.contains("chips")
            || normalizedName.hasSuffix(" chip")
    }

    private func normalizedAIImportServingUnit(_ servingUnit: String) -> String {
        let normalized = servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.isEmpty ? "serving" : normalized
    }

    private func normalizedNutritionLabelImportServingIfNeeded(
        amount: Double,
        unit: String,
        isNutritionLabel: Bool
    ) -> (amount: Double, unit: String) {
        let normalizedUnit = normalizedAIImportServingUnit(unit)
        let safeAmount = max(amount, 0.01)
        guard isNutritionLabel else { return (safeAmount, normalizedUnit) }
        let suspiciousHouseholdServing =
            (["cup", "cups"].contains(normalizedUnit) && safeAmount > 4)
            || (["tbsp", "tablespoon", "tablespoons"].contains(normalizedUnit) && safeAmount > 16)
            || (["tsp", "teaspoon", "teaspoons"].contains(normalizedUnit) && safeAmount > 48)
        return suspiciousHouseholdServing ? (1, "serving") : (safeAmount, normalizedUnit)
    }

    private func handleAIImportCandidates(_ candidates: [AIImportCandidate]) {
        guard !candidates.isEmpty else {
            aiImportError = "AI did not return any foods."
            Haptics.notification(.warning)
            return
        }

        if candidates.count == 1, let first = candidates.first {
            applyAIImportCandidate(first)
            return
        }

        aiImportCandidates = candidates
        isAIImportSelectionPresented = true
        Haptics.selection()
    }

    private func applyAIImportCandidate(_ candidate: AIImportCandidate) {
        applyImportedFood(
            name: candidate.name,
            calories: candidate.calories,
            nutrientValues: candidate.nutrientValues,
            servingAmount: candidate.servingAmount,
            servingUnit: candidate.servingUnit
        )
        aiImportCandidates = []
        isAIImportSelectionPresented = false
    }

    private func formattedUSDAFoodTitle(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return name }
        return trimmed.lowercased().localizedCapitalized
    }

    private func save() {
        guard
            let calories = parsedCalories,
            let nutrients = parsedNutrients
        else { return }
        guard
            let parsedServingAmount,
            let parsedServingUnit
        else { return }
        let servingAmount = parsedServingAmount
        let servingUnit = parsedServingUnit
        let mergedNutrients = preservedHiddenNutrients.merging(nutrients) { _, new in new }
        let saved = QuickAddFood(
            id: item?.id ?? UUID(),
            name: nameText,
            calories: calories,
            nutrientValues: mergedNutrients,
            servingAmount: servingAmount,
            servingUnit: servingUnit,
            createdAt: item?.createdAt ?? Date(),
            lastUsedAt: item?.lastUsedAt
        )
        onSave(saved, selectedSection)
        dismiss()
    }

    private var servingFields: some View {
        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                labeledField("Base serving amount", spacing: 8) {
                    TextField("1", text: $servingAmountText)
                        .keyboardType(.decimalPad)
                        .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                labeledField("Base serving unit", spacing: 8) {
                    TextField("serving", text: $servingUnitText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private var quickAddBarcodeScannerSheet: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: AppTheme.sheetBackgroundGradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                BarcodeScannerView(
                    onScan: { code in
                        Task {
                            await handleScannedBarcode(code)
                        }
                    },
                    didScan: hasScannedBarcodeInCurrentSheet
                )
                .ignoresSafeArea()

                if isBarcodeLookupInFlight {
                    VStack(spacing: 14) {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.15)
                        Text("Looking up nutrition data...")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 18)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.black.opacity(0.70))
                    )
                }

                VStack {
                    Spacer()

                    if let barcodeLookupError {
                        quickAddBarcodeErrorToast(message: barcodeLookupError)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 24)
                .allowsHitTesting(false)
            }
            .navigationTitle("Scan Barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") {
                        isBarcodeScannerPresented = false
                    }
                    .foregroundStyle(.white)
                }
            }
        }
    }

    private func quickAddBarcodeErrorToast(message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(Color(red: 0.604, green: 0.533, blue: 0.471))
            Text(message)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(textPrimary)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            Capsule(style: .continuous)
                .fill(surfacePrimary.opacity(0.98))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(textSecondary.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.2), radius: 18, y: 8)
        .padding(.bottom, 124)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var quickAddUSDASearchSheet: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: AppTheme.sheetBackgroundGradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            Button {
                                isUSDASearchPresented = false
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "chevron.left")
                                        .font(.caption.weight(.bold))
                                    Text("Close")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                            }
                            .buttonStyle(
                                QuickAddGhostCapsuleButtonStyle(
                                    surface: surfacePrimary,
                                    text: textPrimary,
                                    stroke: textSecondary
                                )
                            )
                            Spacer()
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Search Food")
                                .font(.system(size: 32, weight: .bold, design: .default))
                                .foregroundStyle(textPrimary)
                            Text(AppUI.isCanopy ? "Search packaged foods" : "Search USDA FoodData Central")
                                .font(.subheadline)
                                .foregroundStyle(textSecondary)
                        }

                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(textSecondary)
                            TextField("Search foods", text: $usdaSearchText)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.search)
                                .onSubmit {
                                    Task { @MainActor in
                                        await scheduleUSDASearch(trigger: .manual)
                                    }
                                }
                                .foregroundStyle(textPrimary)
                            Button {
                                guard !usdaSearchText.isEmpty else { return }
                                latestFoodSearchRequestID += 1
                                usdaSearchText = ""
                                usdaSearchResults = []
                                isUSDASearchLoading = false
                                usdaSearchError = nil
                                hasCompletedUSDASearch = false
                                usdaSearchDebounceTask?.cancel()
                                usdaSearchTask?.cancel()
                                usdaSearchDebounceTask = nil
                                usdaSearchTask = nil
                                Haptics.selection()
                            } label: {
                                Label("Clear search", systemImage: "xmark.circle.fill")
                                    .labelStyle(.iconOnly)
                                    .foregroundStyle(textSecondary)
                                    .opacity(usdaSearchText.isEmpty ? 0.35 : 1)
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.plain)
                            .disabled(usdaSearchText.isEmpty)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.18))

                        if let usdaSearchError {
                            Text(usdaSearchError)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }

                        if isUSDASearchLoading {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .progressViewStyle(.circular)
                                    .tint(accent)
                                Text(AppUI.isCanopy ? "Searching foods…" : "Searching USDA foods...")
                                    .font(.subheadline)
                                    .foregroundStyle(textSecondary)
                            }
                            .padding(.vertical, 4)
                            .accessibilityIdentifier("quickAdd.usdaSearch.loading")
                        } else if !usdaSearchResults.isEmpty {
                            LazyVStack(spacing: 12) {
                                ForEach(usdaSearchResults) { result in
                                    Button {
                                        let formattedName = formattedUSDAFoodTitle(result.name)
                                        applyImportedFood(
                                            name: formattedName,
                                            calories: result.calories,
                                            nutrientValues: result.nutrientValues,
                                            servingAmount: result.servingAmount,
                                            servingUnit: result.servingUnit
                                        )
                                        isUSDASearchPresented = false
                                    } label: {
                                        HStack(alignment: .top, spacing: 12) {
                                            VStack(alignment: .leading, spacing: 6) {
                                                Text(formattedUSDAFoodTitle(result.name))
                                                    .font(.headline.weight(.semibold))
                                                    .foregroundStyle(textPrimary)
                                                Text("\(result.calories) cal")
                                                    .font(.caption)
                                                    .foregroundStyle(textSecondary)
                                            }
                                            Spacer()
                                        }
                                        .padding(16)
                                        .background(
                                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                                .fill(surfacePrimary.opacity(0.95))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                                .stroke(textSecondary.opacity(0.12), lineWidth: 1)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        } else if !usdaSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isUSDASearchLoading && usdaSearchError == nil {
                            Text(hasCompletedUSDASearch ? "No results found. Try a broader search term." : "Type to see matching foods.")
                                .font(.subheadline)
                                .foregroundStyle(textSecondary)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
            let endFrame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .zero
            let visibleHeight = max(0, UIScreen.main.bounds.maxY - endFrame.minY)
            isUSDASearchKeyboardVisible = visibleHeight > 20
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isUSDASearchKeyboardVisible = false
        }
        .onDisappear {
            isUSDASearchKeyboardVisible = false
            usdaSearchDebounceTask?.cancel()
            usdaSearchTask?.cancel()
        }
        .interactiveDismissDisabled(isUSDASearchKeyboardVisible)
        .onChange(of: usdaSearchText) { _, newValue in
            usdaSearchDebounceTask?.cancel()
            let query = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard query.count >= 2 else {
                latestFoodSearchRequestID += 1
                usdaSearchTask?.cancel()
                usdaSearchResults = []
                isUSDASearchLoading = false
                usdaSearchError = nil
                hasCompletedUSDASearch = false
                return
            }
            usdaSearchDebounceTask = Task {
                try? await Task.sleep(nanoseconds: 550_000_000)
                guard !Task.isCancelled else { return }
                await scheduleUSDASearch(query: query, trigger: .automatic)
            }
        }
    }

    private var quickAddAITextImportSheet: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: AppTheme.sheetBackgroundGradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            Button {
                                isAITextImportPresented = false
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "chevron.left")
                                        .font(.caption.weight(.bold))
                                    Text("Close")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                            }
                            .buttonStyle(
                                QuickAddGhostCapsuleButtonStyle(
                                    surface: surfacePrimary,
                                    text: textPrimary,
                                    stroke: textSecondary
                                )
                            )
                            Spacer()
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("AI Describe Food")
                                .font(.system(size: 32, weight: .bold, design: .default))
                                .foregroundStyle(textPrimary)
                            Text("Describe what you ate to import calories and nutrients.")
                                .font(.subheadline)
                                .foregroundStyle(textSecondary)
                        }

                        TextEditor(text: $aiImportTextInput)
                            .frame(minHeight: 132)
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(surfaceSecondary.opacity(0.95))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(textSecondary.opacity(0.16), lineWidth: 1)
                            )
                            .foregroundStyle(textPrimary)
                            .scrollContentBackground(.hidden)

                        Button {
                            Task { @MainActor in
                                await analyzeAITextImport()
                            }
                        } label: {
                            if isAIImportLoading {
                                ProgressView()
                                    .tint(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            } else {
                                Text("Analyze Description")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                        .disabled(isAIImportLoading || aiImportTextInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                    .padding(.bottom, 40)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
            isAITextImportKeyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isAITextImportKeyboardVisible = false
        }
        .onDisappear {
            isAITextImportKeyboardVisible = false
        }
        .interactiveDismissDisabled(isAITextImportKeyboardVisible)
    }

    private var quickAddAIImportSelectionSheet: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: AppTheme.sheetBackgroundGradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            Button {
                                isAIImportSelectionPresented = false
                                aiImportCandidates = []
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "chevron.left")
                                        .font(.caption.weight(.bold))
                                    Text("Close")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                            }
                            .buttonStyle(
                                QuickAddGhostCapsuleButtonStyle(
                                    surface: surfacePrimary,
                                    text: textPrimary,
                                    stroke: textSecondary
                                )
                            )
                            Spacer()
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Select AI Result")
                                .font(.system(size: 32, weight: .bold, design: .default))
                                .foregroundStyle(textPrimary)
                            Text("Choose one item to import into this quick add.")
                                .font(.subheadline)
                                .foregroundStyle(textSecondary)
                        }

                        LazyVStack(spacing: 12) {
                            ForEach(aiImportCandidates) { candidate in
                                Button {
                                    applyAIImportCandidate(candidate)
                                } label: {
                                    HStack(alignment: .top, spacing: 12) {
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(MealEntry.normalizedName(candidate.name))
                                                .font(.headline.weight(.semibold))
                                                .foregroundStyle(textPrimary)
                                            Text("\(candidate.calories) cal • \(formatServingSelectorAmount(candidate.servingAmount)) \(candidate.servingUnit)")
                                                .font(.caption)
                                                .foregroundStyle(textSecondary)
                                            Text(candidate.origin.subtitle)
                                                .font(.caption2.weight(.medium))
                                                .foregroundStyle(accent.opacity(0.92))
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(textSecondary)
                                    }
                                    .padding(16)
                                    .background(
                                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                                            .fill(surfacePrimary.opacity(0.95))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                                            .stroke(textSecondary.opacity(0.12), lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                    .padding(.bottom, 40)
                }
            }
        }
    }

    static func editableNutrientDefinitions(for item: QuickAddFood?, trackedNutrientKeys: [String]) -> [NutrientDefinition] {
        let tracked = Set(trackedNutrientKeys.map { $0.lowercased() })
        let stored = Set(
            (item?.nutrientValues ?? [:]).compactMap { key, value in
                let normalized = key.lowercased()
                return value > 0 ? normalized : nil
            }
        )
        let keys = tracked.union(stored)
        return keys
            .filter { $0 != "calories" }
            .map { NutrientCatalog.definition(for: $0) }
            .sorted { lhs, rhs in
                let lhsRank = NutrientCatalog.preferredOrder.firstIndex(of: lhs.key) ?? Int.max
                let rhsRank = NutrientCatalog.preferredOrder.firstIndex(of: rhs.key) ?? Int.max
                if lhsRank != rhsRank {
                    return lhsRank < rhsRank
                }
                return lhs.name < rhs.name
            }
    }
}

private struct QuickAddBaseServingSelectorSheetView: View {
    let item: QuickAddFood
    let trackedNutrientKeys: [String]
    let surfacePrimary: Color
    let surfaceSecondary: Color
    let textPrimary: Color
    let textSecondary: Color
    let accent: Color
    let onConfirm: (QuickAddFood) -> Void
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedMultiplierValue = 1.0
    @State private var selectedServingBaselineAmount = 1.0
    @State private var selectedServingAmountText = ""
    @State private var isUpdatingServingTextFromSlider = false
    @State private var isServingKeyboardVisible = false
    @FocusState private var isServingAmountFieldFocused: Bool

    private let minMultiplier = 0.25
    private let maxMultiplier = 1.75
    private let multiplierStep = 0.25

    private var backgroundTop: Color {
        if AppUI.isCanopy { return Canopy.background }
        return colorScheme == .dark ? Color(red: 0.059, green: 0.051, blue: 0.039) : Color(red: 0.97, green: 0.95, blue: 0.92)
    }

    private var backgroundBottom: Color {
        if AppUI.isCanopy { return Canopy.background }
        return colorScheme == .dark ? Color(red: 0.078, green: 0.063, blue: 0.039) : Color(red: 0.93, green: 0.90, blue: 0.86)
    }

    private var baseServingAmount: Double {
        max(roundToServingSelectorIncrement(item.servingAmount), 0.01)
    }

    private var baseServingUnit: String {
        let unit = item.servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return unit.isEmpty ? "serving" : unit
    }

    private var currentSelectedServingAmount: Double {
        max(
            roundToServingSelectorIncrement(selectedServingBaselineAmount * selectedMultiplierValue),
            isCountBased ? 0.25 : 0.01
        )
    }

    private var effectiveMultiplier: Double {
        max(currentSelectedServingAmount / baseServingAmount, 0)
    }

    private var isCountBased: Bool {
        let unit = baseServingUnit
        let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if normalizedRecipeMeasurement(amount: item.servingAmount, unit: item.servingUnit) != nil {
            return false
        }

        if unit.contains("cup") || unit.contains("oz")
            || unit == "g" || unit == "gram" || unit == "grams" || unit == "grms"
            || unit.contains("tbsp") || unit.contains("tablespoon")
            || unit.contains("tsp") || unit.contains("teaspoon")
            || unit == "ml" || unit == "l" || unit == "lb" || unit == "lbs" {
            return false
        }

        if ["piece", "pieces", "slice", "slices", "nugget", "nuggets",
            "sandwich", "sandwiches", "burger", "burgers", "taco", "tacos",
            "burrito", "burritos", "wrap", "wraps",
            "quesadilla", "quesadillas", "cookie", "cookies",
            "chip", "chips", "gummy", "gummies"].contains(unit) { return true }

        if name.contains("nugget") || name.contains("quesadilla") { return true }
        if name.contains("cookie") || name.contains("chips") || name.hasSuffix(" chip") { return true }
        if name.contains("sandwich") || name.contains("burger") || name.contains("burrito")
            || name.contains("taco") || name.contains("wrap") { return true }

        let ambiguous: Set<String> = ["", "serving", "servings", "each", "ea", "item", "items", "portion", "portions"]
        if !ambiguous.contains(unit) {
            let letters = CharacterSet.letters
            let unitChars = CharacterSet(charactersIn: unit)
            return !unit.contains(" ") && !unit.isEmpty && letters.isSuperset(of: unitChars)
        }
        return false
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [backgroundTop, backgroundBottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Adjust Base Serving")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(accent)

                            Text(item.name)
                                .font(.system(size: 28, weight: .bold, design: .default))
                                .foregroundStyle(textPrimary)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)

                            Text("Current base: \(formattedDisplayServingWithUnit(baseServingAmount, unit: baseServingUnit))")
                                .font(.subheadline)
                                .foregroundStyle(textSecondary)
                        }

                        if isCountBased {
                            countServingControl
                        } else {
                            sliderServingControl
                        }

                        ServingNutrientGridCard(
                            title: "New Base Nutrition",
                            calories: item.calories,
                            nutrientValues: item.nutrientValues,
                            multiplier: effectiveMultiplier,
                            trackedNutrientKeys: trackedNutrientKeys,
                            displayedNutrientKeys: nil,
                            surface: surfacePrimary.opacity(0.95),
                            stroke: textSecondary.opacity(0.18),
                            titleColor: textPrimary,
                            labelColor: textSecondary,
                            valueColor: textPrimary
                        )
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 24)
                    .padding(.bottom, 120)
                }
                .scrollBounceBehavior(.always)
                .scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.hidden)
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    confirmSelection()
                } label: {
                    Text("Use as Base Serving")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 12)
                .background(
                    ZStack {
                        Rectangle().fill(.ultraThinMaterial)
                        LinearGradient(
                            colors: [surfacePrimary.opacity(0.24), surfacePrimary.opacity(0.96)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                    .ignoresSafeArea(edges: .bottom)
                )
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { onDismiss() } label: {
                        Image(systemName: "chevron.left")
                    }
                    .foregroundStyle(textPrimary)
                }
            }
            .onAppear {
                isServingKeyboardVisible = false
                isServingAmountFieldFocused = false
                initializeState()
            }
            .onDisappear {
                isServingKeyboardVisible = false
            }
            .onChange(of: selectedMultiplierValue) { _, _ in
                if !isServingAmountFieldFocused {
                    syncAmountText()
                }
            }
            .onChange(of: selectedServingBaselineAmount) { _, _ in
                if !isServingAmountFieldFocused {
                    syncAmountText()
                }
            }
            .onChange(of: selectedServingAmountText) { _, newValue in
                if isCountBased {
                    applyTypedCountServing(newValue)
                } else {
                    applyTypedServing(text: newValue)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
                let endFrame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .zero
                let visibleHeight = max(0, UIScreen.main.bounds.maxY - endFrame.minY)
                isServingKeyboardVisible = visibleHeight > 20
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isServingKeyboardVisible = false
            }
            .interactiveDismissDisabled(isServingKeyboardVisible)
        }
    }

    private var sliderServingControl: some View {
        let minAmount = formatServingSelectorAmount(selectedServingBaselineAmount * minMultiplier)
        let maxAmount = formatServingSelectorAmount(selectedServingBaselineAmount * maxMultiplier)
        let displayUnit = isGramUnit(baseServingUnit) ? "g" : baseServingUnit
        let minUnit = inflectServingUnitToken(displayUnit, quantity: selectedServingBaselineAmount * minMultiplier)
        let maxUnit = inflectServingUnitToken(displayUnit, quantity: selectedServingBaselineAmount * maxMultiplier)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("\(minAmount) \(minUnit)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(textSecondary)
                Spacer()
                Text("\(maxAmount) \(maxUnit)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(textSecondary)
            }

            HorizontalServeSlider(
                value: $selectedMultiplierValue,
                range: minMultiplier...maxMultiplier,
                step: multiplierStep
            ) {
                Haptics.selection()
            }
            .frame(height: 52)

            VStack(alignment: .leading, spacing: 8) {
                Text("Serve")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(textSecondary)

                TextField("", text: $selectedServingAmountText)
                    .keyboardType(.decimalPad)
                    .focused($isServingAmountFieldFocused)
                    .padding(.trailing, 52)
                    .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
                    .overlay(alignment: .trailing) {
                        Text(inflectedTextFieldUnit(for: baseServingUnit, amountText: selectedServingAmountText))
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(textSecondary)
                            .padding(.trailing, 14)
                            .allowsHitTesting(false)
                    }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(surfacePrimary.opacity(0.94))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(textSecondary.opacity(0.12), lineWidth: 1)
            )
        }
    }

    private var countServingControl: some View {
        let quantity = max(roundToServingSelectorIncrement(selectedServingBaselineAmount * selectedMultiplierValue), 0.25)
        let unit = inflectCountUnitToken(baseServingUnit, quantity: quantity)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Quantity")
                .font(.caption.weight(.semibold))
                .foregroundStyle(textSecondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)

            HStack(spacing: 18) {
                Button {
                    setCountQuantity(nextDecrementCount(from: quantity))
                    Haptics.selection()
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.title2)
                }
                .foregroundStyle(quantity > 0.25 ? accent : textSecondary.opacity(0.5))
                .disabled(quantity <= 0.25)

                TextField("", text: $selectedServingAmountText)
                    .font(.headline.weight(.semibold))
                    .keyboardType(.decimalPad)
                    .focused($isServingAmountFieldFocused)
                    .multilineTextAlignment(.leading)
                    .frame(width: 102)
                    .padding(.leading, 10)
                    .padding(.vertical, 8)
                    .padding(.trailing, 56)
                    .foregroundStyle(textPrimary)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(surfacePrimary.opacity(0.95))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(textSecondary.opacity(0.18), lineWidth: 1)
                    )
                    .overlay(alignment: .trailing) {
                        Text(unit)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(textSecondary)
                            .padding(.trailing, 10)
                            .allowsHitTesting(false)
                    }

                Button {
                    setCountQuantity(nextIncrementCount(from: quantity))
                    Haptics.selection()
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                }
                .foregroundStyle(accent)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(surfacePrimary.opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(textSecondary.opacity(0.12), lineWidth: 1)
        )
    }

    private func initializeState() {
        selectedServingBaselineAmount = baseServingAmount
        selectedMultiplierValue = 1.0
        syncAmountText()
    }

    private func confirmSelection() {
        let adjustedItem = QuickAddFood(
            id: item.id,
            name: item.name,
            calories: Int((Double(item.calories) * effectiveMultiplier).rounded()),
            nutrientValues: item.nutrientValues.mapValues { Int((Double($0) * effectiveMultiplier).rounded()) },
            servingAmount: currentSelectedServingAmount,
            servingUnit: baseServingUnit,
            createdAt: item.createdAt,
            lastUsedAt: item.lastUsedAt
        )
        Haptics.notification(.success)
        onConfirm(adjustedItem)
    }

    private func syncAmountText() {
        let amount = formatServingSelectorAmount(currentSelectedServingAmount)
        if selectedServingAmountText != amount {
            isUpdatingServingTextFromSlider = true
            selectedServingAmountText = amount
        }
    }

    private func applyTypedServing(text: String) {
        if isUpdatingServingTextFromSlider {
            isUpdatingServingTextFromSlider = false
            return
        }
        guard let typedAmount = parsedAmount(text), typedAmount >= 0 else { return }
        let rounded = roundToServingSelectorIncrement(typedAmount)
        let current = currentSelectedServingAmount
        if abs(rounded - current) > 0.0005 {
            selectedServingBaselineAmount = rounded
            selectedMultiplierValue = 1.0
        }
    }

    private func applyTypedCountServing(_ text: String) {
        if isUpdatingServingTextFromSlider {
            isUpdatingServingTextFromSlider = false
            return
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalizedText = trimmed.replacingOccurrences(of: ",", with: ".")
        guard let parsed = Double(normalizedText), parsed >= 0.25 else { return }
        let rounded = roundToServingSelectorIncrement(parsed)
        let current = currentSelectedServingAmount
        if abs(rounded - current) > 0.0005 {
            setCountQuantity(rounded)
        }
    }

    private func setCountQuantity(_ quantity: Double) {
        let clamped = min(max(roundToServingSelectorIncrement(quantity), 0.25), 99)
        selectedServingBaselineAmount = clamped
        selectedMultiplierValue = 1.0
        let amount = formatServingSelectorAmount(clamped)
        if selectedServingAmountText != amount {
            isUpdatingServingTextFromSlider = true
            selectedServingAmountText = amount
        }
    }

    private func nextDecrementCount(from quantity: Double) -> Double {
        let normalized = min(max(roundToServingSelectorIncrement(quantity), 0.25), 99)
        return normalized > 1 ? max(1, normalized - 1) : max(0.25, normalized - 0.25)
    }

    private func nextIncrementCount(from quantity: Double) -> Double {
        let normalized = min(max(roundToServingSelectorIncrement(quantity), 0.25), 99)
        return normalized < 1 ? min(1, normalized + 0.25) : min(99, normalized + 1)
    }

    private func parsedAmount(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Double(trimmed.replacingOccurrences(of: ",", with: "."))
    }

    private func formattedDisplayServingWithUnit(_ amount: Double, unit: String) -> String {
        let displayUnit = isGramUnit(unit) ? "g" : unit
        let unitText = inflectServingUnitToken(displayUnit, quantity: amount)
        return "\(formatServingSelectorAmount(amount)) \(unitText)"
    }

    private func inflectedTextFieldUnit(for unit: String, amountText: String) -> String {
        let displayUnit = isGramUnit(unit) ? "g" : unit
        guard let amount = parsedAmount(amountText), amount >= 0.01 else { return displayUnit }
        return inflectServingUnitToken(displayUnit, quantity: amount)
    }

    private func isGramUnit(_ unit: String) -> Bool {
        let n = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return n == "g" || n == "gram" || n == "grams" || n == "grms"
    }
}

struct QuickAddBaseServingSheetView: View {
    let item: QuickAddFood
    let trackedNutrientKeys: [String]
    let surfacePrimary: Color
    let surfaceSecondary: Color
    let textPrimary: Color
    let textSecondary: Color
    let accent: Color
    let onConfirm: (QuickAddFood) -> Void
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedServingBaselineAmount = 1.0
    @State private var selectedServingAmountText = ""
    @State private var selectedServingUnitText = ""
    @State private var caloriesText = ""
    @State private var nutrientTexts: [String: String] = [:]
    @State private var isServingKeyboardVisible = false
    @FocusState private var isServingAmountFieldFocused: Bool
    @FocusState private var isServingUnitFieldFocused: Bool

    private var backgroundTop: Color {
        if AppUI.isCanopy { return Canopy.background }
        return colorScheme == .dark ? Color(red: 0.059, green: 0.051, blue: 0.039) : Color(red: 0.97, green: 0.95, blue: 0.92)
    }

    private var backgroundBottom: Color {
        if AppUI.isCanopy { return Canopy.background }
        return colorScheme == .dark ? Color(red: 0.078, green: 0.063, blue: 0.039) : Color(red: 0.93, green: 0.90, blue: 0.86)
    }

    private var adjustedServingAmount: Double {
        let typedAmount = parsedAmount(selectedServingAmountText)
        return roundToServingSelectorIncrement(typedAmount ?? selectedServingBaselineAmount)
    }

    private var adjustedServingUnit: String {
        let trimmed = selectedServingUnitText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty ? "serving" : trimmed
    }

    private var editableNutrients: [NutrientDefinition] {
        trackedNutrientKeys
            .map { $0.lowercased() }
            .filter { $0 != "calories" && !NutrientCatalog.nonTrackableKeys.contains($0) }
            .reduce(into: [String]()) { keys, key in
                if !keys.contains(key) {
                    keys.append(key)
                }
            }
            .map { NutrientCatalog.definition(for: $0) }
            .sorted { lhs, rhs in
                let lhsRank = NutrientCatalog.preferredOrder.firstIndex(of: lhs.key) ?? Int.max
                let rhsRank = NutrientCatalog.preferredOrder.firstIndex(of: rhs.key) ?? Int.max
                if lhsRank != rhsRank {
                    return lhsRank < rhsRank
                }
                return lhs.name < rhs.name
            }
    }

    private var editableNutrientKeys: Set<String> {
        Set(editableNutrients.map(\.key))
    }

    private var adjustedCalories: Int? {
        parsedWholeNumber(caloriesText)
    }

    private var adjustedNutrients: [String: Int]? {
        var result: [String: Int] = [:]
        for nutrient in editableNutrients {
            guard let parsed = parsedWholeNumber(nutrientTexts[nutrient.key] ?? "") else {
                return nil
            }
            result[nutrient.key] = parsed
        }
        return result
    }

    private var canConfirmSelection: Bool {
        guard let typedAmount = parsedAmount(selectedServingAmountText) else { return false }
        guard typedAmount > 0 && !selectedServingUnitText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        guard let calories = adjustedCalories, let nutrients = adjustedNutrients else { return false }
        return calories + nutrients.values.reduce(0, +) > 0
    }

    private var baseServingSummaryText: String {
        guard canConfirmSelection, let calories = adjustedCalories else { return "Enter base serving and nutrition." }
        return "\(calories) cal per \(formattedDisplayServingWithUnit(adjustedServingAmount, unit: adjustedServingUnit))"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [backgroundTop, backgroundBottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Adjust Info")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(accent)

                            Text(item.name)
                                .font(.system(size: 28, weight: .bold, design: .default))
                                .foregroundStyle(textPrimary)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)

                            Text("Current base: \(formattedDisplayServingWithUnit(item.servingAmount, unit: item.servingUnit))")
                                .font(.subheadline)
                                .foregroundStyle(textSecondary)

                            Text(baseServingSummaryText)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(textPrimary)
                        }

                        baseServingEditorControl
                        nutritionEditorControl
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 24)
                    .padding(.bottom, 120)
                }
                .scrollBounceBehavior(.always)
                .scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.hidden)
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    confirmSelection()
                } label: {
                    Text("Use Adjusted Info")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .disabled(!canConfirmSelection)
                .opacity(canConfirmSelection ? 1 : 0.55)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 12)
                .background(
                    ZStack {
                        Rectangle().fill(.ultraThinMaterial)
                        LinearGradient(
                            colors: [surfacePrimary.opacity(0.24), surfacePrimary.opacity(0.96)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                    .ignoresSafeArea(edges: .bottom)
                )
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { onDismiss() } label: {
                        Image(systemName: "chevron.left")
                    }
                    .foregroundStyle(textPrimary)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
                let endFrame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .zero
                let visibleHeight = max(0, UIScreen.main.bounds.maxY - endFrame.minY)
                isServingKeyboardVisible = visibleHeight > 20
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isServingKeyboardVisible = false
            }
            .onAppear {
                isServingKeyboardVisible = false
                isServingAmountFieldFocused = false
                isServingUnitFieldFocused = false
                initializeState()
            }
            .onDisappear {
                isServingKeyboardVisible = false
            }
            .interactiveDismissDisabled(isServingKeyboardVisible)
        }
    }

    private var baseServingEditorControl: some View {
        return VStack(alignment: .leading, spacing: 10) {
            Text("Base Serving")
                .font(.caption.weight(.semibold))
                .foregroundStyle(textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Amount")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(textSecondary)

                    TextField("1", text: $selectedServingAmountText)
                        .keyboardType(.decimalPad)
                        .focused($isServingAmountFieldFocused)
                        .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Unit")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(textSecondary)

                    TextField("serving", text: $selectedServingUnitText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($isServingUnitFieldFocused)
                        .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
                }
                .frame(maxWidth: 138)
            }

            Text("This defines the serving size those nutrition values belong to.")
                .font(.footnote)
                .foregroundStyle(textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(surfacePrimary.opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(textSecondary.opacity(0.12), lineWidth: 1)
        )
    }

    private var nutritionEditorControl: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Nutrition")
                .font(.caption.weight(.semibold))
                .foregroundStyle(textSecondary)

            labeledNumberField(title: "Calories", text: $caloriesText, placeholder: "0", suffix: "cal")

            ForEach(editableNutrients) { nutrient in
                labeledNumberField(
                    title: nutrient.name,
                    text: nutrientTextBinding(for: nutrient.key),
                    placeholder: "0",
                    suffix: nutrient.unit
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(surfacePrimary.opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(textSecondary.opacity(0.12), lineWidth: 1)
        )
    }

    private func labeledNumberField(title: String, text: Binding<String>, placeholder: String, suffix: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(suffix.isEmpty ? title : "\(title) (\(suffix))")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(textSecondary)

            TextField(placeholder, text: text)
                .keyboardType(.numberPad)
                .inputStyle(surface: surfaceSecondary, text: textPrimary, secondary: textSecondary)
        }
    }

    private func initializeState() {
        selectedServingBaselineAmount = max(roundToServingSelectorIncrement(item.servingAmount), 0)
        selectedServingUnitText = item.servingUnit
        caloriesText = item.calories > 0 ? "\(item.calories)" : ""
        for nutrient in editableNutrients {
            let value = item.nutrientValues[nutrient.key] ?? 0
            nutrientTexts[nutrient.key] = value > 0 ? "\(value)" : ""
        }
        syncAmountText()
    }

    private func confirmSelection() {
        guard
            canConfirmSelection,
            let calories = adjustedCalories,
            let nutrients = adjustedNutrients
        else { return }
        let preservedHiddenNutrients = item.nutrientValues.filter { !editableNutrientKeys.contains($0.key) }
        let mergedNutrients = preservedHiddenNutrients.merging(nutrients) { _, new in new }
        let adjustedItem = QuickAddFood(
            id: item.id,
            name: item.name,
            calories: calories,
            nutrientValues: mergedNutrients,
            servingAmount: max(adjustedServingAmount, 0.01),
            servingUnit: adjustedServingUnit,
            createdAt: item.createdAt,
            lastUsedAt: item.lastUsedAt
        )
        Haptics.notification(.success)
        onConfirm(adjustedItem)
    }

    private func syncAmountText() {
        let amount = formattedServingAmount(adjustedServingAmount)
        if selectedServingAmountText != amount {
            selectedServingAmountText = amount
        }
    }

    private func parsedAmount(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Double(trimmed.replacingOccurrences(of: ",", with: "."))
    }

    private func parsedWholeNumber(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return 0 }
        guard let value = Int(trimmed), value >= 0 else { return nil }
        return value
    }

    private func nutrientTextBinding(for key: String) -> Binding<String> {
        Binding(
            get: { nutrientTexts[key] ?? "" },
            set: { nutrientTexts[key] = $0 }
        )
    }

    private func formattedServingAmount(_ amount: Double) -> String {
        formatServingSelectorAmount(amount)
    }

    private func formattedDisplayServingWithUnit(_ amount: Double, unit: String) -> String {
        let displayUnit = isGramUnit(unit) ? "g" : unit
        let unitText = inflectServingUnitToken(displayUnit, quantity: amount)
        return "\(formatServingSelectorAmount(amount)) \(unitText)"
    }

    private func isGramUnit(_ unit: String) -> Bool {
        let n = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return n == "g" || n == "gram" || n == "grams" || n == "grms"
    }
}

private struct QuickAddGhostCapsuleButtonStyle: ButtonStyle {
    let surface: Color
    let text: Color
    let stroke: Color

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? text : text.opacity(0.48))
            .frame(minHeight: 44)
            .background(
                Capsule(style: .continuous)
                    .fill(surface.opacity(configuration.isPressed ? 0.86 : 0.94))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(stroke.opacity(isEnabled ? 0.22 : 0.12), lineWidth: 1)
            )
            .shadow(
                color: .black.opacity(configuration.isPressed ? 0.08 : 0.16),
                radius: configuration.isPressed ? 6 : 10,
                y: 4
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct QuickAddSecondaryActionButtonStyle: ButtonStyle {
    let surface: Color
    let text: Color
    let stroke: Color

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? text : text.opacity(0.42))
            .frame(minHeight: 46)
            .background(
                Capsule(style: .continuous)
                    .fill(surface.opacity(configuration.isPressed ? 0.84 : 0.92))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(stroke.opacity(isEnabled ? 0.26 : 0.12), lineWidth: 1)
            )
            .shadow(
                color: .black.opacity(configuration.isPressed ? 0.10 : 0.18),
                radius: configuration.isPressed ? 6 : 12,
                y: 5
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct QuickAddVenueChipButtonStyle: ButtonStyle {
    let isSelected: Bool
    let accent: Color

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let fill = isSelected
            ? accent.opacity(configuration.isPressed ? 0.76 : 0.88)
            : AppTheme.contrast.opacity(configuration.isPressed ? 0.13 : 0.10)
        let border = isSelected
            ? accent.opacity(isEnabled ? 0.95 : 0.45)
            : AppTheme.contrast.opacity(isEnabled ? 0.24 : 0.12)

        return configuration.label
            .foregroundStyle(
                isEnabled
                    ? (isSelected ? Color.white : accent)
                    : AppTheme.contrast.opacity(0.45)
            )
            .frame(minHeight: 44)
            .background(
                Capsule(style: .continuous)
                    .fill(fill)
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(border, lineWidth: isSelected ? 1.2 : 1)
            )
            .shadow(
                color: .black.opacity(configuration.isPressed ? 0.05 : (isSelected ? 0.20 : 0.12)),
                radius: isSelected ? 10 : 6,
                y: isSelected ? 5 : 3
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct QuickAddPrimaryButtonStyle: ButtonStyle {
    let accent: Color

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white.opacity(isEnabled ? 1 : 0.62))
            .frame(minHeight: 50)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: primaryColors(pressed: configuration.isPressed),
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(Color.white.opacity(isEnabled ? 0.14 : 0.08), lineWidth: 1)
            )
            .shadow(
                color: accent.opacity(isEnabled ? (configuration.isPressed ? 0.28 : 0.40) : 0.0),
                radius: configuration.isPressed ? 10 : 18,
                y: configuration.isPressed ? 4 : 8
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    private func primaryColors(pressed: Bool) -> [Color] {
        guard isEnabled else {
            return [AppTheme.contrast.opacity(0.18), AppTheme.contrast.opacity(0.14)]
        }
        let top = accent.opacity(pressed ? 0.80 : 0.95)
        let bottom = accent.opacity(pressed ? 0.70 : 0.84)
        return [top, bottom]
    }
}
