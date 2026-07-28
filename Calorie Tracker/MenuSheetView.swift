import SwiftUI

struct MenuSheetView: View {
    private struct MultiplierSheetContext: Identifiable {
        let id = UUID()
        let item: MenuItem
    }

    private struct MenuStatusState {
        let systemImage: String
        let title: String
        let message: String
        let showsProgress: Bool
        let showsRetry: Bool
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let menu: NutrisliceMenu
    let venue: DiningVenue
    let sourceTitle: String
    let mealTitle: String
    let selectedMenuType: NutrisliceMenuService.MenuType
    let availableMenuTypes: [NutrisliceMenuService.MenuType]
    let trackedNutrientKeys: [String]
    @Binding var selectedItemQuantities: [String: Int]
    @Binding var selectedItemMultipliers: [String: Double]
    let isLoading: Bool
    let errorMessage: String?
    let onRetry: () async -> Void
    let onAddSelected: () -> Void
    let onPhotoPlate: (([MenuItem], Data) -> Void)?
    @Binding var plateEstimateItems: [MenuItem]?
    @Binding var plateEstimateOzByItemId: [String: Double]
    let plateEstimateBaseOzByItemId: [String: Double]
    let mealGroup: MealGroup
    let onPlateEstimateConfirm: ([(MenuItem, oz: Double, baseOz: Double)]) -> Void
    let onPlateEstimateDismiss: () -> Void
    let onVenueChange: (DiningVenue) -> Void
    let onMenuTypeChange: (NutrisliceMenuService.MenuType) -> Void
    let onClose: (() -> Void)?
    let bottomOverlayClearance: CGFloat
    let onRequestExternalAIPopup: (() -> Void)?
    let requestedExternalAIPickerSource: PlateImagePickerView.Source?
    let clearRequestedExternalAIPickerSource: () -> Void
    var onAddToQuickAdd: ((QuickAddFood) -> Void)?
    var quickAddFoodNames: Set<String> = []

    @State private var isQuickAddSaveToastPresented = false
    @State private var quickAddSaveToastTask: Task<Void, Never>?

    @State private var isRetrying = false
    @State private var showImagePickerSource = false
    @State private var requestedImagePickerSource: PlateImagePickerView.Source?
    @State private var expandedLineIDs: Set<String> = []
    @State private var searchText = ""
    @State private var multiplierSheetContext: MultiplierSheetContext?
    @State private var selectedMultiplierValue = 1.0
    @State private var selectedServingBaselineAmount = 1.0
    @State private var servingSliderBaselineByItemId: [String: Double] = [:]
    @State private var servingSliderValueByItemId: [String: Double] = [:]
    @State private var selectedServingAmountText = ""
    @State private var isUpdatingServingTextFromSlider = false
    @State private var isMultiplierKeyboardVisible = false
    @State private var bottomCTAHeight: CGFloat = 0
    @FocusState private var isSearchFieldFocused: Bool
    @FocusState private var isServingAmountFieldFocused: Bool
    private let minMultiplier = 0.25
    private let maxMultiplier = 1.75
    private let multiplierStep = 0.25
    private let minimumBottomLineClearance: CGFloat = 96

    private var selectedServingEffectiveMultiplier: Double {
        guard let item = multiplierSheetContext?.item else { return 1.0 }
        let baseAmount = convertedServingAmount(item.servingAmount, unit: item.servingUnit)
        guard baseAmount > 0 else { return 1.0 }
        let selectedAmount = roundToServingSelectorIncrement(selectedServingBaselineAmount * selectedMultiplierValue)
        return max(selectedAmount / baseAmount, 0)
    }

    @AppStorage("appThemeStyle") private var appThemeStyleRaw: String = AppThemeStyle.ember.rawValue

    private var isBlueprint: Bool { appThemeStyleRaw == AppThemeStyle.blueprint.rawValue }

    private var surfacePrimary: Color {
        colorScheme == .dark
            ? (isBlueprint ? Color(red: 0.13, green: 0.15, blue: 0.20) : Color(red: 0.140, green: 0.118, blue: 0.094))
            : Color.white
    }

    private var surfaceSecondary: Color {
        colorScheme == .dark
            ? (isBlueprint ? Color(red: 0.17, green: 0.19, blue: 0.25) : Color(red: 0.170, green: 0.143, blue: 0.114))
            : (isBlueprint ? Color(red: 0.96, green: 0.97, blue: 0.99) : Color(red: 0.97, green: 0.96, blue: 0.94))
    }

    private var textPrimary: Color {
        colorScheme == .dark
            ? (isBlueprint ? Color(red: 0.95, green: 0.96, blue: 0.98) : Color(red: 0.961, green: 0.941, blue: 0.902))
            : (isBlueprint ? Color(red: 0.10, green: 0.11, blue: 0.14) : Color(red: 0.12, green: 0.10, blue: 0.08))
    }

    private var textSecondary: Color {
        colorScheme == .dark
            ? (isBlueprint ? Color(red: 0.78, green: 0.81, blue: 0.86) : Color(red: 0.62, green: 0.60, blue: 0.58))
            : (isBlueprint ? Color(red: 0.45, green: 0.47, blue: 0.52) : Color(red: 0.45, green: 0.42, blue: 0.38))
    }

    private var accent: Color { AppTheme.accent }

    private var backgroundTop: Color {
        colorScheme == .dark
            ? (isBlueprint ? Color(red: 0.07, green: 0.08, blue: 0.12) : Color(red: 0.059, green: 0.051, blue: 0.039))
            : (isBlueprint ? Color(red: 0.96, green: 0.97, blue: 0.99) : Color(red: 0.97, green: 0.95, blue: 0.92))
    }

    private var backgroundBottom: Color {
        colorScheme == .dark
            ? (isBlueprint ? Color(red: 0.10, green: 0.11, blue: 0.17) : Color(red: 0.078, green: 0.063, blue: 0.039))
            : (isBlueprint ? Color(red: 0.92, green: 0.93, blue: 0.97) : Color(red: 0.93, green: 0.90, blue: 0.86))
    }

    private var scrollContentBottomPadding: CGFloat {
        if onClose == nil {
            return bottomOverlayClearance + 24
        }
        return bottomCTAHeight + minimumBottomLineClearance
    }

    private var selectedCount: Int {
        selectedItemQuantities.values.reduce(0, +)
    }

    private var isSelectionActionEnabled: Bool {
        selectedCount > 0 && !isLoading && errorMessage == nil
    }

    private var selectedMenuItems: [MenuItem] {
        let ids = Set(selectedItemQuantities.filter { $0.value > 0 }.map(\.key))
        let allSelected = menu.lines.flatMap(\.items).filter { ids.contains($0.id) }

        // Only one card per food name on the plate estimate screen.
        var seenNames = Set<String>()
        return allSelected.filter { item in
            let key = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if seenNames.contains(key) { return false }
            seenNames.insert(key)
            return true
        }
    }

    private var filteredLines: [MenuLine] {
        guard !trimmedSearchText.isEmpty else {
            return menu.lines
        }

        return menu.lines.compactMap { line in
            let items = line.items.filter { item in
                item.name.localizedCaseInsensitiveContains(trimmedSearchText)
            }
            guard !items.isEmpty else {
                return nil
            }
            return MenuLine(id: line.id, name: line.name, items: items)
        }
    }

    private var trimmedSearchText: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var searchStatusState: MenuStatusState? {
        guard !trimmedSearchText.isEmpty else { return nil }
        if let errorMessage, !errorMessage.isEmpty {
            return MenuStatusState(
                systemImage: "exclamationmark.triangle.fill",
                title: "Could not search menu",
                message: errorMessage,
                showsProgress: false,
                showsRetry: true
            )
        }
        if isLoading {
            return MenuStatusState(
                systemImage: "magnifyingglass",
                title: "Searching menu",
                message: "Checking today's items for matches.",
                showsProgress: true,
                showsRetry: false
            )
        }
        if filteredLines.isEmpty {
            return MenuStatusState(
                systemImage: "magnifyingglass",
                title: "No results found",
                message: "Try a broader search term or check spelling.",
                showsProgress: false,
                showsRetry: false
            )
        }
        return nil
    }

    private var browsingStatusState: MenuStatusState? {
        guard trimmedSearchText.isEmpty else { return nil }
        if let errorMessage, !errorMessage.isEmpty {
            return MenuStatusState(
                systemImage: "exclamationmark.triangle.fill",
                title: "Could not load menu",
                message: errorMessage,
                showsProgress: false,
                showsRetry: true
            )
        }
        if isLoading {
            return MenuStatusState(
                systemImage: "fork.knife.circle",
                title: "Loading menu",
                message: "Pulling today's dining options and nutrition data.",
                showsProgress: true,
                showsRetry: false
            )
        }
        if filteredLines.isEmpty {
            return MenuStatusState(
                systemImage: "fork.knife",
                title: "No menu items available",
                message: "Today's menu has not been published yet.",
                showsProgress: false,
                showsRetry: false
            )
        }
        return nil
    }

    var body: some View {
        ZStack {
            ZStack {
                LinearGradient(
                    colors: [backgroundTop, backgroundBottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        venuePicker
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 28)

                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 18) {
                                searchCard
                                content
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, scrollContentBottomPadding)
                        }
                        .accessibilityIdentifier("pccMenu.scrollView")
                        .scrollBounceBehavior(.basedOnSize)
                        .scrollIndicators(.hidden)
                        .scrollDismissesKeyboard(.immediately)
                        .ignoresSafeArea(.keyboard, edges: .bottom)
                    }
                }
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .overlay(alignment: .bottom) {
                bottomCTA
            }
            .overlay {
                if showImagePickerSource && onRequestExternalAIPopup == nil {
                    Color.black.opacity(0.28)
                        .ignoresSafeArea()
                }
            }
            .allowsHitTesting(!showImagePickerSource)
        }
        .overlay {
            if showImagePickerSource && onRequestExternalAIPopup == nil {
                aiPortionDialog
            }
        }
        .onChange(of: requestedExternalAIPickerSource) { _, newValue in
            guard let newValue else { return }
            requestedImagePickerSource = newValue
            clearRequestedExternalAIPickerSource()
        }
        .onChange(of: searchText) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                expandedLineIDs = []
            }
        }
        .sheet(item: $multiplierSheetContext, onDismiss: {
            multiplierSheetContext = nil
        }) { context in
            multiplierSheet(item: context.item)
        }
        .fullScreenCover(item: $requestedImagePickerSource) { source in
            PlateImagePickerView(source: source, onPicked: { data in
                requestedImagePickerSource = nil
                let items = selectedMenuItems
                if !items.isEmpty {
                    onPhotoPlate?(items, data)
                }
            }, onCancel: {
                requestedImagePickerSource = nil
            })
        }
        .fullScreenCover(isPresented: Binding(
            get: { plateEstimateItems != nil },
            set: { if !$0 { onPlateEstimateDismiss() } }
        )) {
            if let items = plateEstimateItems {
                PlateEstimateResultView(
                    items: items,
                    ozByItemId: $plateEstimateOzByItemId,
                    baseOzByItemId: plateEstimateBaseOzByItemId,
                    trackedNutrientKeys: trackedNutrientKeys,
                    mealGroup: mealGroup,
                    onConfirm: onPlateEstimateConfirm,
                    onDismiss: onPlateEstimateDismiss
                )
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if !trimmedSearchText.isEmpty {
            if let status = searchStatusState {
                statusView(status)
            } else {
                searchResultsContent
            }
        } else if let status = browsingStatusState {
            statusView(status)
        } else {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(filteredLines) { line in
                    lineCard(for: line)
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            if let onClose {
                Button {
                    Haptics.selection()
                    onClose()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(textPrimary)
                        .frame(width: 42, height: 42)
                        .background(
                            Circle()
                                .fill(surfacePrimary.opacity(0.94))
                        )
                        .overlay(
                            Circle()
                                .stroke(textSecondary.opacity(0.16), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            } else {
                EmptyView()
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Menu")
                    .font(.system(size: 36, weight: .bold, design: .default))
                    .foregroundStyle(textPrimary)
                    .padding(.top, -4)
                Menu {
                    ForEach(availableMenuTypes, id: \.self) { menuType in
                        Button {
                            guard menuType != selectedMenuType else { return }
                            Haptics.selection()
                            onMenuTypeChange(menuType)
                        } label: {
                            if menuType == selectedMenuType {
                                Label(menuType.title, systemImage: "checkmark")
                            } else {
                                Text(menuType.title)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(mealTitle)
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(.ultraThinMaterial)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(textSecondary.opacity(0.16), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }

            Spacer()

            if onClose == nil {
                HStack(spacing: 10) {
                    if onPhotoPlate != nil && venue != .grabNGo {
                        compactAIButton
                    }

                    compactAddSelectedButton
                }
            } else {
                VStack(alignment: .trailing, spacing: 4) {
                    Text("\(selectedCount)")
                        .font(.system(size: 22, weight: .bold, design: .default))
                        .foregroundStyle(textPrimary)
                        .monospacedDigit()
                    Text("selected")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(textSecondary)
                }
            }
        }
    }

    private var venuePicker: some View {
        HStack(spacing: 8) {
            ForEach(DiningVenue.allCases) { v in
                let isSelected = v == venue
                Button {
                    if !isSelected {
                        Haptics.selection()
                        onVenueChange(v)
                    }
                } label: {
                    Text(v.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .foregroundStyle(isSelected ? .white : textSecondary)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? accent : surfacePrimary.opacity(0.6))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(isSelected ? Color.clear : textSecondary.opacity(0.2), lineWidth: 1)
                )
            }
        }
    }

    private var searchCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(textSecondary)

            TextField(
                "",
                text: $searchText,
                prompt: Text("Search menu")
                    .foregroundStyle(textSecondary)
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .focused($isSearchFieldFocused)
            .onSubmit {
                isSearchFieldFocused = false
            }
            .foregroundStyle(textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 22)
            .accessibilityIdentifier("pccMenu.searchField")

            Button {
                guard !searchText.isEmpty else { return }
                searchText = ""
                Haptics.selection()
            } label: {
                Label("Clear search", systemImage: "xmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(textSecondary)
                    .opacity(searchText.isEmpty ? 0.35 : 1)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(searchText.isEmpty)
            .accessibilityLabel("Clear search")
            .accessibilityIdentifier("pccMenu.clearSearchButton")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.18))
        .accessibilityIdentifier("pccMenu.searchCard")
    }

    private var searchResultsContent: some View {
        LazyVStack(alignment: .leading, spacing: 18) {
            if let status = searchStatusState {
                statusView(status)
            } else {
                ForEach(filteredLines) { line in
                    searchLineCard(for: line)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pccMenu.searchResults")
    }

    private func searchLineCard(for line: MenuLine) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                FoodLogIconView(
                    token: FoodIconMLMapper.icon(for: line.name),
                    accent: accent,
                    size: 30
                )
                .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 5) {
                    Text(line.name)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(textPrimary)
                }

                Spacer()
            }
            .padding(.horizontal, 4)
            .padding(.top, 2)
            .padding(.bottom, 8)
            .accessibilityIdentifier("pccMenu.searchLine.\(line.id)")

            Divider()
                .overlay(textSecondary.opacity(0.10))

            VStack(spacing: 8) {
                if venue == .grabNGo {
                    grabNGoSelectAllRow(for: line)
                }
                ForEach(line.items) { item in
                    searchMenuItemRow(item)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .accessibilityIdentifier("pccMenu.searchLineContent.\(line.id)")
        }
        .padding(.vertical, 0)
    }

    private func statusView(_ status: MenuStatusState) -> some View {
        statusCard(
            systemImage: status.systemImage,
            title: status.title,
            message: status.message
        ) {
            if status.showsRetry {
                Button {
                    Task {
                        isRetrying = true
                        await onRetry()
                        isRetrying = false
                    }
                } label: {
                    if isRetrying {
                        ProgressView()
                            .tint(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    } else {
                        Text("Retry")
                            .font(.headline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(accent)
                )
                .disabled(isRetrying)
            } else if status.showsProgress {
                ProgressView()
                    .tint(accent)
            }
        }
    }

    private func lineCard(for line: MenuLine) -> some View {
        let expanded = isLineExpandedBinding(for: line.id)

        return VStack(spacing: 0) {
            Button {
                expanded.wrappedValue.toggle()
                Haptics.selection()
            } label: {
                HStack(spacing: 12) {
                    FoodLogIconView(
                        token: FoodIconMLMapper.icon(for: line.name),
                        accent: accent,
                        size: 30
                    )
                    .frame(width: 36, height: 36)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(line.name)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(textPrimary)
                        Text("\(line.items.count) options")
                            .font(.caption)
                            .foregroundStyle(textSecondary)
                    }

                    Spacer()

                    Image(systemName: expanded.wrappedValue ? "chevron.up" : "chevron.down")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(textSecondary.opacity(0.95))
                }
                .padding(18)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("pccMenu.line.\(line.id)")

            if expanded.wrappedValue {
                Divider()
                    .overlay(textSecondary.opacity(0.10))
                    .padding(.horizontal, 18)

                VStack(spacing: 8) {
                    if venue == .grabNGo {
                        grabNGoSelectAllRow(for: line)
                    }
                    ForEach(line.items) { item in
                        searchMenuItemRow(item)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 14)
                .id("pccMenu.lineContent.\(line.id)")
                .accessibilityIdentifier("pccMenu.lineContent.\(line.id)")
            }
        }
        .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.15))
    }

    private func grabNGoSelectAllRow(for line: MenuLine) -> some View {
        let allSelected = areAllItemsSelected(in: line)

        return Button {
            selectAllItems(in: line)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: allSelected ? "checkmark.circle.fill" : "checkmark.circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(allSelected ? accent : textSecondary)

                VStack(alignment: .leading, spacing: 3) {
                    Text(allSelected ? "All items selected" : "Select all")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(textPrimary)
                    Text("\(line.items.count) item\(line.items.count == 1 ? "" : "s") in this section")
                        .font(.caption)
                        .foregroundStyle(textSecondary)
                }

                Spacer()

                Text(allSelected ? "Done" : "Add All")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(accent.opacity(0.12))
                    )
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(surfaceSecondary.opacity(0.82))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(textSecondary.opacity(0.10), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(allSelected)
    }

    private func statusCard<Accessory: View>(systemImage: String, title: String, message: String, @ViewBuilder accessory: () -> Accessory) -> some View {
        VStack(spacing: 16) {
            Image(systemName: systemImage)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(systemImage.contains("exclamationmark") ? Color(red: 0.604, green: 0.533, blue: 0.471) : accent)

            VStack(spacing: 6) {
                Text(title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(textPrimary)
                Text(message)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(textSecondary)
            }

            accessory()
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .cardStyle(surface: surfacePrimary.opacity(0.95), stroke: textSecondary.opacity(0.18))
    }

    private func statusCard(systemImage: String, title: String, message: String) -> some View {
        statusCard(systemImage: systemImage, title: title, message: message) {
            EmptyView()
        }
    }

    private var bottomCTA: some View {
        guard onClose != nil else {
            return AnyView(EmptyView())
        }

        return AnyView(VStack(spacing: 0) {
            let spacing: CGFloat = 12
            let aiButtonWidth: CGFloat = 56
            HStack(spacing: spacing) {
                    Button {
                    dismissKeyboard()
                    guard selectedCount > 0 else {
                        Haptics.notification(.warning)
                        return
                    }
                    Haptics.impact(.medium)
                    onAddSelected()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Add Selected")
                                .font(.headline.weight(.semibold))
                            Text("\(selectedCount) item\(selectedCount == 1 ? "" : "s") ready")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.78))
                        }

                        Spacer()

                        Text("\(selectedCount)")
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(.white.opacity(0.14))
                            )
                    }
                    .foregroundStyle(.white)
                    .frame(height: 52)
                    .padding(.horizontal, 18)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(isSelectionActionEnabled ? accent : surfaceSecondary.opacity(0.98))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(
                                isSelectionActionEnabled ? accent.opacity(0.0) : textSecondary.opacity(0.18),
                                lineWidth: 1
                            )
                    )
                }
                .buttonStyle(.plain)
                .disabled(!isSelectionActionEnabled)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("pccMenu.addSelectedButton")
                .transaction { txn in
                    txn.animation = nil
                }

                    // Show AI plate photo capture only for Four Winds and Varsity, not Grab N Go. Placed to the right of Add Selected.
                    if onPhotoPlate != nil && venue != .grabNGo {
                        Button {
                            dismissKeyboard()
                            guard selectedCount > 0 else {
                                Haptics.notification(.warning)
                                return
                            }
                            Haptics.impact(.light)
                            if let onRequestExternalAIPopup {
                                onRequestExternalAIPopup()
                            } else {
                                showImagePickerSource = true
                            }
                        } label: {
                            Image(systemName: "sparkles")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(isSelectionActionEnabled ? .white : textSecondary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 52)
                                .background(
                                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                                        .fill(isSelectionActionEnabled ? accent : surfaceSecondary.opacity(0.98))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                                        .stroke(
                                            isSelectionActionEnabled ? Color.clear : textSecondary.opacity(0.18),
                                            lineWidth: 1
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(!isSelectionActionEnabled)
                        .frame(width: aiButtonWidth)
                        .transaction { txn in
                            txn.animation = nil
                        }
                    }
                }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(
            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)
                LinearGradient(
                    colors: [surfacePrimary.opacity(0.24), surfacePrimary.opacity(0.96)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .ignoresSafeArea(edges: .bottom)
        )
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomCTAHeight = $1 }
        .accessibilityIdentifier("pccMenu.bottomCTA"))
    }

    private var compactAddSelectedButton: some View {
        Button {
            dismissKeyboard()
            guard selectedCount > 0 else {
                Haptics.notification(.warning)
                return
            }
            Haptics.impact(.medium)
            onAddSelected()
        } label: {
            HStack(spacing: 8) {
                Text("Add")
                    .font(.subheadline.weight(.semibold))

                Text("\(selectedCount)")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(.white.opacity(0.14))
                    )
            }
            .foregroundStyle(isSelectionActionEnabled ? .white : textSecondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelectionActionEnabled ? accent : surfaceSecondary.opacity(0.98))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(
                        isSelectionActionEnabled ? Color.clear : textSecondary.opacity(0.18),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(!isSelectionActionEnabled)
        .transaction { txn in
            txn.animation = nil
        }
    }

    private var compactAIButton: some View {
        Button {
            dismissKeyboard()
            guard selectedCount > 0 else {
                Haptics.notification(.warning)
                return
            }
            Haptics.impact(.light)
            if let onRequestExternalAIPopup {
                onRequestExternalAIPopup()
            } else {
                showImagePickerSource = true
            }
        } label: {
            Image(systemName: "sparkles")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isSelectionActionEnabled ? .white : textSecondary)
                .frame(width: 40, height: 40)
                .background(
                    Circle()
                        .fill(isSelectionActionEnabled ? accent : surfaceSecondary.opacity(0.98))
                )
                .overlay(
                    Circle()
                        .stroke(
                            isSelectionActionEnabled ? Color.clear : textSecondary.opacity(0.18),
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
        .disabled(!isSelectionActionEnabled)
        .transaction { txn in
            txn.animation = nil
        }
    }

    private var aiPortionDialog: some View {
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture {
                    showImagePickerSource = false
                }

            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("AI portion estimation")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(textPrimary)
                    Text("Add a plate photo from camera or library.")
                        .font(.body)
                        .foregroundStyle(textSecondary)
                }

                VStack(spacing: 12) {
                    aiPortionDialogButton(title: "Use camera") {
                        showImagePickerSource = false
                        requestedImagePickerSource = .camera
                    }

                    aiPortionDialogButton(title: "Choose from library") {
                        showImagePickerSource = false
                        requestedImagePickerSource = .photoLibrary
                    }
                }
            }
            .padding(22)
            .frame(maxWidth: 340)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(surfacePrimary.opacity(0.98))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(textSecondary.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.22), radius: 24, y: 10)
            .padding(.horizontal, 24)
        }
    }

    private func aiPortionDialogButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    Capsule(style: .continuous)
                        .fill(surfaceSecondary.opacity(0.96))
                )
        }
        .buttonStyle(.plain)
    }

    private func quantity(for id: String) -> Int {
        selectedItemQuantities[id] ?? 0
    }

    private func multiplier(for id: String) -> Double {
        selectedItemMultipliers[id] ?? 1.0
    }

    private func increment(_ id: String) {
        selectedItemQuantities[id] = quantity(for: id) + 1
        Haptics.selection()
    }

    private func decrement(_ id: String) {
        let next = quantity(for: id) - 1
        if next <= 0 {
            var updatedQuantities = selectedItemQuantities
            var updatedMultipliers = selectedItemMultipliers
            updatedQuantities.removeValue(forKey: id)
            updatedMultipliers.removeValue(forKey: id)
            selectedItemQuantities = updatedQuantities
            selectedItemMultipliers = updatedMultipliers
        } else {
            selectedItemQuantities[id] = next
        }
        Haptics.selection()
    }

    private func openMultiplierSheet(for item: MenuItem) {
        let baseAmount = convertedServingAmount(item.servingAmount, unit: item.servingUnit)
        if let savedBaseline = servingSliderBaselineByItemId[item.id],
           let savedSlider = servingSliderValueByItemId[item.id] {
            selectedServingBaselineAmount = max(roundToServingSelectorIncrement(savedBaseline), 0)
            selectedMultiplierValue = min(max(savedSlider, minMultiplier), maxMultiplier)
        } else {
            let absoluteMultiplier = multiplier(for: item.id)
            selectedServingBaselineAmount = max(roundToServingSelectorIncrement(baseAmount * absoluteMultiplier), 0)
            selectedMultiplierValue = 1.0
        }
        syncSelectedServingAmountText()
        dismissKeyboard()
        multiplierSheetContext = nil
        Haptics.impact(.light)
        DispatchQueue.main.async {
            multiplierSheetContext = MultiplierSheetContext(item: item)
        }
    }

    private func applySelectedMultiplier() {
        guard let item = multiplierSheetContext?.item else { return }
        let baseAmount = convertedServingAmount(item.servingAmount, unit: item.servingUnit)
        let selectedAmount = roundToServingSelectorIncrement(selectedServingBaselineAmount * selectedMultiplierValue)
        let effectiveMultiplier: Double
        if baseAmount > 0 {
            effectiveMultiplier = max(selectedAmount / baseAmount, 0)
        } else {
            effectiveMultiplier = 1.0
        }
        selectedItemMultipliers[item.id] = effectiveMultiplier
        servingSliderBaselineByItemId[item.id] = max(roundToServingSelectorIncrement(selectedServingBaselineAmount), 0)
        servingSliderValueByItemId[item.id] = min(max(selectedMultiplierValue, minMultiplier), maxMultiplier)
        if quantity(for: item.id) == 0 {
            selectedItemQuantities[item.id] = 1
        }
        Haptics.notification(.success)
        multiplierSheetContext = nil
    }

    private func areAllItemsSelected(in line: MenuLine) -> Bool {
        !line.items.isEmpty && line.items.allSatisfy { quantity(for: $0.id) > 0 }
    }

    private func selectAllItems(in line: MenuLine) {
        var changed = false

        for item in line.items where quantity(for: item.id) == 0 {
            selectedItemQuantities[item.id] = 1
            if selectedItemMultipliers[item.id] == nil {
                selectedItemMultipliers[item.id] = 1.0
            }
            changed = true
        }

        if changed {
            Haptics.notification(.success)
        } else {
            Haptics.selection()
        }
    }

    private func isLineExpandedBinding(for id: String) -> Binding<Bool> {
        Binding(
            get: {
                return expandedLineIDs.contains(id)
            },
            set: { expanded in
                if expanded {
                    expandedLineIDs.insert(id)
                } else {
                    expandedLineIDs.remove(id)
                }
            }
        )
    }

    private func menuItemRow(_ item: MenuItem) -> some View {
        let currentMultiplier = multiplier(for: item.id)
        let displayedCalories = displayedCalories(for: item, multiplier: currentMultiplier)
        let displayedProtein = displayedProtein(for: item, multiplier: currentMultiplier)

        return HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(textPrimary)
                HStack(spacing: 6) {
                    Text("\(displayedCalories) cal • \(displayedProtein)g protein")
                    if abs(currentMultiplier - 1.0) > 0.001 {
                        Text(formattedDisplayServingWithUnit(item.servingAmount * currentMultiplier, unit: item.servingUnit))
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.cyan)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous).fill(.cyan.opacity(0.14))
                            )
                    }
                }
                .font(.caption)
                .foregroundStyle(textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                openMultiplierSheet(for: item)
            }

            Spacer()
            HStack(spacing: 10) {
                Button {
                    decrement(item.id)
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white.opacity(quantity(for: item.id) > 0 ? 0.92 : 0.35))
                        .frame(width: 28, height: 28)
                        .background(
                            Circle()
                                .fill(Color.white.opacity(quantity(for: item.id) > 0 ? 0.10 : 0.05))
                        )
                }
                .buttonStyle(.plain)
                .disabled(quantity(for: item.id) == 0)

                Text("\(quantity(for: item.id))")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .frame(minWidth: 28)
                    .foregroundStyle(textPrimary)

                Button {
                    increment(item.id)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white.opacity(0.96))
                        .frame(width: 28, height: 28)
                        .background(
                            Circle()
                                .fill(accent)
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .background(
                Capsule(style: .continuous).fill(Color.white.opacity(0.05))
            )
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(surfaceSecondary)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(textSecondary.opacity(0.12), lineWidth: 1)
        )
        .accessibilityIdentifier("pccMenu.item.\(item.id)")
    }

    private func searchMenuItemRow(_ item: MenuItem) -> some View {
        let currentMultiplier = multiplier(for: item.id)
        let displayedCalories = displayedCalories(for: item, multiplier: currentMultiplier)
        let displayedProtein = displayedProtein(for: item, multiplier: currentMultiplier)

        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(textPrimary)
                HStack(spacing: 6) {
                    Text("\(displayedCalories) cal • \(displayedProtein)g protein")
                    if abs(currentMultiplier - 1.0) > 0.001 {
                        Text(formattedDisplayServingWithUnit(item.servingAmount * currentMultiplier, unit: item.servingUnit))
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.cyan)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous).fill(.cyan.opacity(0.12))
                            )
                    }
                }
                .font(.caption)
                .foregroundStyle(textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                openMultiplierSheet(for: item)
            }

            Spacer()
            HStack(spacing: 8) {
                Button {
                    decrement(item.id)
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white.opacity(quantity(for: item.id) > 0 ? 0.92 : 0.35))
                        .frame(width: 26, height: 26)
                        .background(
                            Circle()
                                .fill(Color.white.opacity(quantity(for: item.id) > 0 ? 0.08 : 0.04))
                        )
                }
                .buttonStyle(.plain)
                .disabled(quantity(for: item.id) == 0)

                Text("\(quantity(for: item.id))")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .frame(minWidth: 24)
                    .foregroundStyle(textPrimary)

                Button {
                    increment(item.id)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white.opacity(0.96))
                        .frame(width: 26, height: 26)
                        .background(
                            Circle()
                                .fill(accent)
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                Capsule(style: .continuous).fill(Color.white.opacity(0.04))
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(surfaceSecondary.opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(textSecondary.opacity(0.12), lineWidth: 1)
        )
        .accessibilityIdentifier("pccMenu.item.\(item.id)")
    }

    private func multiplierSheet(item: MenuItem) -> some View {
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
                            Text("Adjust Serving")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(accent)

                            Text(item.name)
                                .font(.system(size: 28, weight: .bold, design: .default))
                                .foregroundStyle(textPrimary)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)

                            Text("Base serve: \(formattedDisplayServingWithUnit(item.servingAmount, unit: item.servingUnit))")
                                .font(.subheadline)
                                .foregroundStyle(textSecondary)
                        }

                        if item.isCountBased {
                            pccCountServingControl(for: item)
                        } else {
                            VStack(alignment: .leading, spacing: 14) {
                                let minServingAmount = formattedServingAmount(selectedServingBaselineAmount * minMultiplier)
                                let maxServingAmount = formattedServingAmount(selectedServingBaselineAmount * maxMultiplier)
                                let minServingUnit = inflectedUnit(displayServingUnit(for: item.servingUnit), quantity: selectedServingBaselineAmount * minMultiplier)
                                let maxServingUnit = inflectedUnit(displayServingUnit(for: item.servingUnit), quantity: selectedServingBaselineAmount * maxMultiplier)
                                HStack {
                                    Text("\(minServingAmount) \(minServingUnit)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(textSecondary)
                                    Spacer()
                                    Text("\(maxServingAmount) \(maxServingUnit)")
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
                                            Text(inflectedTextFieldUnit(for: item.servingUnit, amountText: selectedServingAmountText))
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

                        ServingNutrientGridCard(
                            title: "Nutrition Info",
                            calories: item.calories,
                            nutrientValues: item.nutrientValues,
                            multiplier: selectedServingEffectiveMultiplier,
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
                    applySelectedMultiplier()
                } label: {
                    Text("Set Serving Size")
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
                        Rectangle()
                            .fill(.ultraThinMaterial)
                        LinearGradient(
                            colors: [surfacePrimary.opacity(0.24), surfacePrimary.opacity(0.96)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                    .ignoresSafeArea(edges: .bottom)
                )
            }
            .overlay(alignment: .bottom) {
                if isQuickAddSaveToastPresented {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(accent)
                            .symbolEffect(.bounce, value: isQuickAddSaveToastPresented)
                        Text("Added to Quick Add")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(textPrimary)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 13)
                    .background(Capsule(style: .continuous).fill(.ultraThinMaterial))
                    .overlay(Capsule(style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
                    .shadow(color: accent.opacity(0.22), radius: 20, y: 8)
                    .shadow(color: Color.black.opacity(0.18), radius: 8, y: 4)
                    .padding(.bottom, 124)
                    .transition(.asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.88)),
                        removal: .move(edge: .bottom).combined(with: .opacity)
                    ))
                    .allowsHitTesting(false)
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: isQuickAddSaveToastPresented)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        multiplierSheetContext = nil
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .foregroundStyle(textPrimary)
                }
                if let onAddToQuickAdd {
                    ToolbarItem(placement: .topBarTrailing) {
                        let alreadySaved = quickAddFoodNames.contains(MealEntry.normalizedName(item.name))
                        Button {
                            let selectedServingAmount = max(
                                roundToServingSelectorIncrement(selectedServingBaselineAmount * selectedMultiplierValue),
                                item.isCountBased ? 0.25 : 0.01
                            )
                            let effectiveMultiplier = max(selectedServingEffectiveMultiplier, 0)
                            let food = QuickAddFood(
                                id: UUID(),
                                name: item.name,
                                calories: Int((Double(item.calories) * effectiveMultiplier).rounded()),
                                nutrientValues: item.nutrientValues.mapValues { Int((Double($0) * effectiveMultiplier).rounded()) },
                                servingAmount: selectedServingAmount,
                                servingUnit: item.servingUnit,
                                createdAt: Date()
                            )
                            onAddToQuickAdd(food)
                            quickAddSaveToastTask?.cancel()
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                isQuickAddSaveToastPresented = true
                            }
                            quickAddSaveToastTask = Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.35))
                                guard !Task.isCancelled else { return }
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
                                    isQuickAddSaveToastPresented = false
                                }
                            }
                        } label: {
                            Text(alreadySaved ? "Saved to Quick Add" : "Save to Quick Add")
                        }
                        .tint(accent)
                        .disabled(alreadySaved)
                        .opacity(alreadySaved ? 0.4 : 1)
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
                let endFrame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .zero
                let visibleHeight = max(0, UIScreen.main.bounds.maxY - endFrame.minY)
                isMultiplierKeyboardVisible = visibleHeight > 20
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isMultiplierKeyboardVisible = false
            }
            .onAppear {
                isMultiplierKeyboardVisible = false
                isServingAmountFieldFocused = false
                syncSelectedServingAmountText()
            }
            .onDisappear {
                isMultiplierKeyboardVisible = false
            }
            .onChange(of: selectedMultiplierValue) { _, _ in
                if !isServingAmountFieldFocused {
                    syncSelectedServingAmountText()
                }
            }
            .onChange(of: selectedServingBaselineAmount) { _, _ in
                if !isServingAmountFieldFocused {
                    syncSelectedServingAmountText()
                }
            }
            .onChange(of: selectedServingAmountText) { _, newValue in
                if item.isCountBased {
                    applyTypedCountServingIfPossible(newValue)
                } else {
                    applyTypedServingAmountIfPossible(for: item, text: newValue)
                }
            }
            .interactiveDismissDisabled(isMultiplierKeyboardVisible)
        }
    }

    private func pccCountServingControl(for item: MenuItem) -> some View {
        let quantity = max(roundToServingSelectorIncrement(selectedServingBaselineAmount * selectedMultiplierValue), 0.25)
        let unit = displayCountUnit(for: item, quantity: quantity)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Quantity")
                .font(.caption.weight(.semibold))
                .foregroundStyle(textSecondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)

            HStack(spacing: 18) {
                Button {
                    setSelectedCountQuantity(nextDecrementCountQuantity(from: quantity))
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
                    setSelectedCountQuantity(nextIncrementCountQuantity(from: quantity))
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

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func syncSelectedServingAmountText() {
        let amount = formattedServingAmount(selectedServingBaselineAmount * selectedMultiplierValue)
        if selectedServingAmountText != amount {
            isUpdatingServingTextFromSlider = true
            selectedServingAmountText = amount
        }
    }

    private func applyTypedServingAmountIfPossible(for item: MenuItem, text: String) {
        if isUpdatingServingTextFromSlider {
            isUpdatingServingTextFromSlider = false
            return
        }
        guard let typedAmount = parsedDecimalAmount(text), typedAmount >= 0 else { return }
        let roundedTypedAmount = roundToServingSelectorIncrement(typedAmount)
        let currentAmount = roundToServingSelectorIncrement(selectedServingBaselineAmount * selectedMultiplierValue)
        if abs(roundedTypedAmount - currentAmount) > 0.0005 {
            selectedServingBaselineAmount = roundedTypedAmount
            selectedMultiplierValue = 1.0
        }
    }

    private func setSelectedCountQuantity(_ quantity: Double) {
        let clamped = min(max(roundToServingSelectorIncrement(quantity), 0.25), 99)
        selectedServingBaselineAmount = clamped
        selectedMultiplierValue = 1.0
        let amount = formattedServingAmount(clamped)
        if selectedServingAmountText != amount {
            isUpdatingServingTextFromSlider = true
            selectedServingAmountText = amount
        }
    }

    private func nextDecrementCountQuantity(from quantity: Double) -> Double {
        let normalized = min(max(roundToServingSelectorIncrement(quantity), 0.25), 99)
        if normalized > 1 {
            return max(1, normalized - 1)
        }
        return max(0.25, normalized - 0.25)
    }

    private func nextIncrementCountQuantity(from quantity: Double) -> Double {
        let normalized = min(max(roundToServingSelectorIncrement(quantity), 0.25), 99)
        if normalized < 1 {
            return min(1, normalized + 0.25)
        }
        return min(99, normalized + 1)
    }

    private func applyTypedCountServingIfPossible(_ text: String) {
        if isUpdatingServingTextFromSlider {
            isUpdatingServingTextFromSlider = false
            return
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalized = trimmed.replacingOccurrences(of: ",", with: ".")
        guard let parsed = Double(normalized), parsed >= 0.25 else { return }
        let rounded = roundToServingSelectorIncrement(parsed)
        let currentAmount = roundToServingSelectorIncrement(selectedServingBaselineAmount * selectedMultiplierValue)
        if abs(rounded - currentAmount) > 0.0005 {
            setSelectedCountQuantity(rounded)
        }
    }

    private func parsedDecimalAmount(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed.replacingOccurrences(of: ",", with: ".")
        return Double(normalized)
    }

    private func formattedServingAmount(_ amount: Double) -> String {
        formatServingSelectorAmount(amount)
    }

    private func formattedDisplayServingAmount(_ amount: Double, unit: String) -> String {
        formattedServingAmount(convertedServingAmount(amount, unit: unit))
    }

    private func formattedDisplayServingWithUnit(_ amount: Double, unit: String) -> String {
        let convertedAmount = convertedServingAmount(amount, unit: unit)
        let formattedAmount = formattedServingAmount(convertedAmount)
        let unitText = inflectedUnit(displayServingUnit(for: unit), quantity: convertedAmount)
        return "\(formattedAmount) \(unitText)"
    }

    private func displayServingUnit(for unit: String) -> String {
        if isGramUnit(unit) {
            return "g"
        }
        return unit
    }

    private func inflectedTextFieldUnit(for unit: String, amountText: String) -> String {
        let displayUnit = displayServingUnit(for: unit)
        guard let amount = parsedDecimalAmount(amountText) else { return displayUnit }
        return inflectedUnit(displayUnit, quantity: amount)
    }

    private func inflectedUnit(_ unit: String, quantity: Double) -> String {
        inflectServingUnitToken(unit, quantity: quantity)
    }

    private func displayCountUnit(for item: MenuItem, quantity: Double) -> String {
        inflectCountUnitToken(item.servingUnit, quantity: quantity)
    }

    private func convertedServingAmount(_ amount: Double, unit: String) -> Double {
        return amount
    }

    private func displayedCalories(for item: MenuItem, multiplier: Double) -> Int {
        let scaledCaloriesFromNutrients = item.nutrientValues["calories"].map { Int((Double($0) * multiplier).rounded()) }
        let scaledCaloriesFromItem = Int((Double(item.calories) * multiplier).rounded())
        return max(0, scaledCaloriesFromNutrients ?? scaledCaloriesFromItem)
    }

    private func displayedProtein(for item: MenuItem, multiplier: Double) -> Int {
        let baseProtein = item.nutrientValues["g_protein"] ?? item.protein
        return max(0, Int((Double(baseProtein) * multiplier).rounded()))
    }

    private func isGramUnit(_ unit: String) -> Bool {
        let normalized = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized == "g" || normalized == "gram" || normalized == "grams" || normalized == "grms"
    }
}
