import SwiftUI

/// Navigation state used only by the Canopy interface.
struct CanopyState {
    enum Sheet: Identifiable {
        case manual
        case review(CanopyFood)
        case savedFood(QuickAddFood?)
        case recipe(Recipe?)
        /// A copy of a recipe, not saved yet.
        case newRecipe(Recipe)
        case logRecipe(Recipe)
        /// Recipe text from Siri or Shortcuts.
        case importRecipe(RecipeImportRequest)
        /// Logging food to a past day.
        case addToDay(String)
        /// Logging food from any day to today.
        case logAgain(MealEntry)
        /// Changing an exercise already logged.
        case exercise(ExerciseEntry)
        /// Correcting a workout from Health, as Health has it.
        case healthWorkout(ExerciseEntry)
        /// Where a past day's calories burned came from.
        case burned(String)
        /// Asking whether a corrected food should change recipes too.
        case fixRecipes(CanopyRecipeFix)
        /// The steps of a recipe with a timer going.
        case cooking(CanopyCooking.Running)

        var id: String {
            switch self {
            case .manual: "manual"
            case let .review(food): "review-\(food.id)"
            case let .savedFood(food): "saved-\(food?.id.uuidString ?? "new")"
            case let .recipe(recipe): "recipe-\(recipe?.id.uuidString ?? "new")"
            case let .newRecipe(recipe): "new-recipe-\(recipe.id)"
            case let .logRecipe(recipe): "log-\(recipe.id)"
            case let .importRecipe(request): "import-\(request.id)"
            case let .addToDay(day): "add-\(day)"
            case let .logAgain(entry): "again-\(entry.id)"
            case let .exercise(exercise): "exercise-\(exercise.id)"
            case let .healthWorkout(workout): "workout-\(workout.id)"
            case let .burned(day): "burned-\(day)"
            case let .fixRecipes(fix): "fix-\(fix.id)"
            case let .cooking(running): "cooking-\(running.recipe.id)"
            }
        }
    }

    /// One setting opened from a row on Goals.
    enum GoalSheet: Hashable, Identifiable {
        /// On an iPad.
        case settings
        case basis
        case nutrientList
        case nutrient(String)
        case suggestedGoals
        case weekends
        case balance
        case saveUp
        case takeBreak
        case adjustment
        case burned

        var id: Self { self }
    }

    var sheet: Sheet?
    /// Shown once the food editor has closed.
    var recipeFix: CanopyRecipeFix?
    var addShelf = CanopyAddView.Shelf.recent
    /// Text to put in the plus tab's search bar.
    var searchRequest: String?
    /// The AI job for the words in the plus tab's search bar, while its answer is awaited there.
    var lookupID: String?
    /// The words it was asked about.
    var lookupText = ""
    /// The meal to open the plus tab on, from a reminder.
    var mealRequest: MealGroup?
    /// Screens pushed from the plus tab.
    /// The barcode scanner, over everything like the camera.
    var isScanning = false
    /// The day shown on Today. Nil means today, so it follows midnight.
    var shownDay: String?
    /// Steps and workouts read from Health for past days.
    var dayActivity: [String: CanopyDayActivity] = [:]
    /// The time covered by everything on Progress.
    var progressRange = ContentView.NetHistoryRange.sevenDays
    /// The full weight history is read from Health once per launch.
    var hasLoadedWeights = false
    /// Kept between redraws, since working them out goes through every day.
    let learnedWeights = CanopyLearnedWeights.Memory()
    /// Foods on a day's page whose separate logs are showing, by the id of each log.
    var foodsShowingLogs: Set<UUID> = []
    var undo: CanopyUndo?
    /// What was just saved is a recipe, not a food.
    var savedRecipe = false
    /// Goes up when a past day's food changes, so the foods offered are worked out again.
    var pastEdits = 0
    var isShowingAllJobs = false
    var goalSheet: GoalSheet?
    /// Settings, over Goals on an iPhone.
    var isSettingsPushed = false
    /// The pace being dragged or typed on Goals, before it is saved.
    var goalPreview: Double?
    var setup = CanopySetup()
    var stepAccess = CanopyStepAccess()
    /// The goal can't be worked out until body details are added again, in place of the tabs.
    var isAskingForDetails = false
    /// What's new in 2.0, in place of the tabs.
    var isShowingWhatsNew = CanopyWhatsNew.isDue()
    /// Finished requests waiting for a yes before they are thrown away together.
    var discardingJobIDs: [String] = []
}

extension ContentView {

    // MARK: - Shell

    var canopyShell: some View {
        let jobs = aiJobStatusRows, timers = CanopyCooking.shared.running
        let isWorking = !jobs.isEmpty || !timers.isEmpty
        return TabView(selection: canopyTab) {
            Tab("Today", systemImage: "fork.knife", value: AppTab.today) {
                NavigationStack { PausedWhenHidden(isShown: selectedTab == .today) { AnyView(canopyToday) }.equatable() }
                    .canopyOlderAccessory(isShown: isWorking) { canopyWorkBar(jobs: jobs, timers: timers) }
            }
            Tab("Progress", systemImage: "chart.bar", value: AppTab.history) {
                NavigationStack { PausedWhenHidden(isShown: selectedTab == .history) { AnyView(canopyProgress) }.equatable() }
                    .canopyOlderAccessory(isShown: isWorking) { canopyWorkBar(jobs: jobs, timers: timers) }
            }
            Tab("Goals", systemImage: "target", value: AppTab.profile) {
                NavigationStack { PausedWhenHidden(isShown: selectedTab == .profile) { AnyView(canopyGoals) }.equatable() }
                    .canopyOlderAccessory(isShown: isWorking) { canopyWorkBar(jobs: jobs, timers: timers) }
            }
            Tab(value: AppTab.add, role: canopyPlusRole) {
                NavigationStack {
                    PausedWhenHidden(isShown: selectedTab == .add) { canopyAdd }.equatable()
                }
                .canopyOlderAccessory(isShown: isWorking) { canopyWorkBar(jobs: jobs, timers: timers) }
                .overlay { if CanopyPlusLabel.canBeCamera { CanopyPlusCameraSource() } }
                .environment(\.canopyCameraZoom, canopyCameraZoom)
            } label: {
                CanopyPlusLabel(isCamera: isCanopyPlusCamera, isLocked: CanopyAIAccess.shared.isLocked, isDark: colorScheme == .dark)
            }
        }
        .sensoryFeedback(.selection, trigger: selectedTab)
        .task { await CanopyAIAccess.shared.startStoreKit(); await CanopyAIAccess.shared.syncDescriptions() }
        // Apple Intelligence may have been turned on or off in iOS Settings.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                CanopyAIAccess.shared.tellShareSheet()
                Task { await CanopyAIAccess.shared.startStoreKit(); await CanopyAIAccess.shared.syncDescriptions() }
            }
        }
        .canopyAINotice(Bindable(CanopyAIAccess.shared).notice)
        .onChange(of: aiJobs.movedJobID) { _, id in
            if let id { tellAboutPhoneEstimates(id) }
        }
        .onChange(of: aiJobs.jobs.last { $0.problem != nil }?.serverID) { _, id in
            if let job = aiJobs.jobs.first(where: { $0.serverID == id }) { showPhotoProblem(job, asked: false) }
        }
        // Leaving a past day ends looking at it, so the tab opens on today.
        .onChange(of: selectedTab) { old, new in
            // Only when there is a change, as any would build the tab being opened a second time.
            if old == .today, canopy.shownDay != nil { canopy.shownDay = nil }
            if new == .add { CanopyPlusLabel.addOpenedAt = .now }
        }
        .modifier(CanopyBottomBar(isShown: isWorking) { canopyWorkBar(jobs: jobs, timers: timers) })
        .overlay(alignment: .bottom) {
            CanopyToastPlace(isOverBar: !jobs.isEmpty || !timers.isEmpty) { canopyToast }
        }
        .background {
            // For a keyboard attached to an iPad.
            ForEach(Array([AppTab.today, .history, .profile, .add].enumerated()), id: \.offset) { index, tab in
                Button("") { canopyTab.wrappedValue = tab }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            .hidden()
            .accessibilityHidden(true)
        }
        .background { CanopyPadTabs().accessibilityHidden(true) }
        .canopyPadPages()
        .sheet(isPresented: $canopy.isShowingAllJobs) { AnyView(canopyJobList) }
        .modifier(canopyDiscardAlert(isOnList: false))
        .sheet(isPresented: $isWeeklyInsightPresented) { AnyView(CanopySheet(closesWithDone: true) { canopyWeeklyInsight }) }
        .canopySheet(item: Binding(
            // Over the scanner, the scanner opens it.
            get: { canopy.isScanning ? nil : canopy.sheet },
            set: { canopy.sheet = $0 }
        ), onDismiss: offerCanopyRecipeFix) { AnyView(canopySheet($0)) }
    }

    private func canopyWorkBar(jobs: [AIJobStatusRow], timers: [CanopyCooking.Running]) -> some View {
        HStack(spacing: 0) {
            if !timers.isEmpty {
                CanopyCookingBar(running: timers, isCompact: !jobs.isEmpty) {
                    Haptics.impact(.light)
                    canopy.sheet = .cooking($0)
                }
                .padding(.leading, 16)
                .padding(.trailing, jobs.isEmpty ? 16 : 0)
            }
            if let first = jobs.first {
                canopyJobAccessory(first, others: jobs.count - 1)
            }
        }
    }

    /// On an iPhone's Add page the plus takes a photo. An iPad's tabs are at the top, so its camera stays beside search.
    private var isCanopyPlusCamera: Bool {
        CanopyPlusLabel.canBeCamera && selectedTab == .add
    }

    /// Tapping Today while on a past day returns to today, and the plus again opens the camera.
    private var canopyTab: Binding<AppTab> {
        Binding {
            selectedTab
        } set: { tab in
            if tab == .today, selectedTab == .today, canopy.shownDay != nil {
                withAnimation(.snappy) { canopy.shownDay = nil }
            }
            if tab == .add, isCanopyPlusCamera, Date.now.timeIntervalSince(CanopyPlusLabel.addOpenedAt) > 0.5 {
                Haptics.impact(.light)
                openCanopyCamera()
            }
            selectedTab = tab
        }
    }

    /// The role that sets the plus apart from the other tabs as its own round button.
    private var canopyPlusRole: TabRole {
        if #available(iOS 27.0, *) { .prominent } else { .search }
    }

    /// Opens the steps of the recipe whose timer ends next, from the Lock Screen. Anything already open stays,
    /// which is often those same steps.
    func openCanopyCooking() {
        guard hasCompletedOnboarding, let timer = CanopyCooking.next(in: CanopyCooking.shared.running) else { return }
        let isShowingSheet = UIApplication.shared.connectedScenes.contains {
            ($0 as? UIWindowScene)?.keyWindow?.rootViewController?.presentedViewController != nil
        }
        if !isShowingSheet { canopy.sheet = .cooking(timer) }
    }

    // MARK: - AI work in progress

    private func canopyJobAccessory(_ row: AIJobStatusRow, others: Int) -> some View {
        HStack(spacing: 10) {
            Group {
                switch row.style {
                case .working: ProgressView().controlSize(.small)
                case .ready: Image(systemName: "checkmark.circle.fill").foregroundStyle(Canopy.accent)
                case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            .accessibilityHidden(true)
            // There is only room for one line, and this is the part to know.
            let isWaiting = row.style == .working && aiJobs.isOffline && aiJobs.job(row.id)?.state != .onDevice
            Text(isWaiting ? "Waiting for a connection" : row.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 4)
            if others > 0 {
                Button("\(others) more") { Haptics.impact(.light); canopy.isShowingAllJobs = true }
                    .font(.subheadline)
            }
            if let action = row.action, !isWaiting {
                Button(action.title, action: action.perform)
                    .font(.subheadline.weight(.semibold))
            }
            if let dismiss = row.dismiss {
                Button(row.style == .working ? "Cancel" : "Discard", systemImage: "xmark", action: dismiss)
                    .labelStyle(.iconOnly)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        // The system keeps this bar one line tall.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 16)
    }

    private var canopyJobList: some View {
        NavigationStack {
            List(aiJobStatusRows) { row in
                aiJobStatusRowView(AIJobStatusRow(
                    id: row.id,
                    style: row.style,
                    title: row.title,
                    detail: row.detail,
                    action: row.action.map { action in
                        (action.title, {
                            canopy.isShowingAllJobs = false
                            // The review opens from the root, which can only show one sheet at a time.
                            Task {
                                try? await Task.sleep(for: .milliseconds(450))
                                action.perform()
                            }
                        })
                    },
                    dismiss: row.dismiss
                ))
                .listRowInsets(EdgeInsets())
            }
            .navigationTitle("Smart Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { Haptics.impact(.light); canopy.isShowingAllJobs = false }
                }
            }
        }
        .modifier(canopyDiscardAlert(isOnList: true))
        .presentationDetents([.medium, .large])
    }

    /// Asked from the bar or the list over it, whichever is in front.
    private func canopyDiscardAlert(isOnList: Bool) -> CanopyDiscardAlert {
        let ids = canopy.discardingJobIDs
        return CanopyDiscardAlert(
            foodCount: ids.reduce(0) { $0 + (aiJobs.job($1)?.foodNames?.count ?? 0) },
            isPresented: Binding(
                get: { !canopy.discardingJobIDs.isEmpty && canopy.isShowingAllJobs == isOnList },
                set: { if !$0 { canopy.discardingJobIDs = [] } }
            )
        ) { discardAIJobs(ids) }
    }

    // MARK: - Confirmation

    @ViewBuilder
    var canopyToast: some View {
        let message: (text: String, isError: Bool)? = if let barcodeErrorToastMessage {
            (barcodeErrorToastMessage, true)
        } else if isQuickAddSaveConfirmationPresented {
            (canopy.savedRecipe ? "Saved to your recipes" : "Saved to your foods", false)
        } else if isAddConfirmationPresented {
            ("Added to today", false)
        } else {
            nil
        }
        if let message {
            Label(message.text, systemImage: message.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .canopyGlass(in: .capsule)
                .padding(.horizontal, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
        } else if let undo = canopy.undo {
            HStack(spacing: 14) {
                if undo.isAdded {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Canopy.ink)
                        .padding(.trailing, -6)
                        .accessibilityHidden(true)
                }
                Text(undo.text)
                    .foregroundStyle(Canopy.ink)
                    .canopyLineLimit(1)
                Button("Undo") { performCanopyUndo(undo) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Canopy.accent)
                    .padding(.vertical, 12)
                    .contentShape(.rect)
            }
            .font(.subheadline.weight(.semibold))
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .padding(.horizontal, 18)
            .canopyGlass(in: .capsule)
            .padding(.horizontal, 20)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(undo.id)
        }
    }
}

/// The AI work and timers in progress. The system's bar is as wide as the screen on an iPad, which leaves its few words at
/// opposite ends, so there it is a short one over the rows.
private struct CanopyBottomBar<Bar: View>: ViewModifier {
    let isShown: Bool
    @ViewBuilder let bar: Bar
    @Environment(\.canopyPad) private var pad

    func body(content: Content) -> some View {
        content
            .canopyTabAccessory(isShown: isShown && pad == nil) { bar }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isShown, pad != nil {
                    bar
                        .frame(maxWidth: 340)
                        .frame(height: 48)
                        .canopyGlass(in: .capsule)
                        .padding(.vertical, 8)
                        .canopyPadFloating()
                }
            }
    }
}

/// Above the tab bar, which an iPad has at the top instead.
private struct CanopyToastPlace<Toast: View>: View {
    let isOverBar: Bool
    @ViewBuilder let toast: Toast
    @Environment(\.canopyPad) private var pad

    var body: some View {
        toast
            .padding(.bottom, (isOverBar ? 134 : 74) - (pad == nil ? 0 : 50))
            .canopyPadFloating()
    }
}

private struct CanopyDiscardAlert: ViewModifier {
    let foodCount: Int
    @Binding var isPresented: Bool
    let onDiscard: () -> Void

    func body(content: Content) -> some View {
        content.alert(foodCount == 1 ? "Discard 1 food?" : "Discard \(foodCount) foods?", isPresented: $isPresented) {
            Button("Discard", role: .destructive, action: onDiscard)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They haven't been logged yet.")
        }
    }
}

/// The plus, or the camera it turns into on the Add page.
struct CanopyPlusLabel: View {
    static let canBeCamera = UIDevice.current.userInterfaceIdiom == .phone
    /// When the Add tab was last opened, so a double tap on the plus doesn't also open the camera. Kept out of the
    /// app's state, where saving it would build the whole page a second time just as it opens.
    @MainActor static var addOpenedAt = Date.distantPast

    let isCamera: Bool
    /// A photo needs a subscription.
    let isLocked: Bool
    let isDark: Bool

    var body: some View {
        if !isCamera {
            // Drawn ahead of time, so it's ready when the page opens.
            let _ = Self.canBeCamera ? Self.filledCamera(isDark: isDark) : nil
            Label("Add", systemImage: "plus")
        } else if isLocked {
            Label { Text(Self.isRoundButton ? "Use a photo, needs a subscription" : "Photo") } icon: { Image(uiImage: Self.lockedCamera) }
        } else {
            Label { Text(Self.isRoundButton ? "Use a photo" : "Photo") } icon: { Image(uiImage: Self.filledCamera(isDark: isDark)) }
        }
    }

    /// The size of the round button the system puts the plus in on an iPhone.
    static let buttonSize: CGFloat = 62

    /// Before iOS 26 the plus is a tab like the others, with its title under a small image.
    private static let isRoundButton = if #available(iOS 26.0, *) { true } else { false }

    @MainActor private static var filledCameras: [UIColor: UIImage] = [:]

    /// A white camera on the theme's color. A tab can't have a background, so the image is as large as its button.
    @MainActor private static func filledCamera(isDark: Bool) -> UIImage {
        // The accent is too light under white in dark mode, where filled buttons have a color of their own.
        let fill = UIColor(isDark ? Canopy.button : Canopy.accent)
            .resolvedColor(with: UITraitCollection(userInterfaceStyle: isDark ? .dark : .light))
        if let made = filledCameras[fill] { return made }
        let camera = UIImage(systemName: "camera", withConfiguration: UIImage.SymbolConfiguration(pointSize: isRoundButton ? 22 : 13, weight: .medium))?
            .withTintColor(.white, renderingMode: .alwaysOriginal) ?? UIImage()
        let side = isRoundButton ? buttonSize : 28
        let size = CGSize(width: side, height: side)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            fill.setFill()
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: size)).fill()
            camera.draw(at: CGPoint(x: (size.width - camera.size.width) / 2, y: (size.height - camera.size.height) / 2))
        }
        .withRenderingMode(.alwaysOriginal)
        filledCameras[fill] = image
        return image
    }

    /// A tab only draws an image, so the lock is part of it, in a gap cut from the camera's corner.
    private static let lockedCamera: UIImage = {
        let camera = UIImage(systemName: "camera", withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)) ?? UIImage()
        let lock = UIImage(systemName: "lock.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)) ?? UIImage()
        let size = CGSize(width: camera.size.width + 8, height: camera.size.height + 8)
        return UIGraphicsImageRenderer(size: size).image { context in
            camera.draw(at: CGPoint(x: 4, y: 4))
            let place = CGRect(
                x: size.width - lock.size.width, y: size.height - lock.size.height,
                width: lock.size.width, height: lock.size.height
            )
            context.cgContext.setBlendMode(.clear)
            UIBezierPath(roundedRect: place.insetBy(dx: -2, dy: -2), cornerRadius: 4).fill()
            context.cgContext.setBlendMode(.normal)
            lock.draw(in: place)
        }
        .withRenderingMode(.alwaysTemplate)
    }()
}
