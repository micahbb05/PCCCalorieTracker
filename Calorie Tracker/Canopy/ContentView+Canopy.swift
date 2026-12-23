import SwiftUI

/// Navigation state used only by the Canopy interface.
struct CanopyState {
    enum Sheet: Identifiable {
        case manual
        case review(CanopyFood)
        case savedFood(QuickAddFood?)
        case recipe(Recipe?)
        case logRecipe(Recipe)
        /// Logging food to a past day.
        case addToDay(String)

        var id: String {
            switch self {
            case .manual: "manual"
            case let .review(food): "review-\(food.id)"
            case let .savedFood(food): "saved-\(food?.id.uuidString ?? "new")"
            case let .recipe(recipe): "recipe-\(recipe?.id.uuidString ?? "new")"
            case let .logRecipe(recipe): "log-\(recipe.id)"
            case let .addToDay(day): "add-\(day)"
            }
        }
    }

    /// One setting opened from a row on Goals.
    enum GoalSheet: Hashable, Identifiable {
        case basis
        case nutrientList
        case nutrient(String)
        case weekends
        case balance
        case adjustment
        case burned

        var id: Self { self }
    }

    var sheet: Sheet?
    var addShelf = CanopyAddView.Shelf.recent
    /// Screens pushed from the plus tab.
    var addPath: [ContentView.AddDestination] = []
    /// The day shown on Today. Nil means today, so it follows midnight.
    var shownDay: String?
    /// The time covered by everything on Progress.
    var progressRange = ContentView.NetHistoryRange.sevenDays
    /// The full weight history is read from Health once per launch.
    var hasLoadedWeights = false
    var undo: CanopyUndo?
    /// Goes up when a past day's food changes, so the foods offered are worked out again.
    var pastEdits = 0
    /// The past day food was just added to. Nil means today.
    var addedDay: String?
    var isShowingAllJobs = false
    var isShowingAdjustmentInfo = false
    var goalSheet: GoalSheet?
    /// The pace being dragged or typed on Goals, before it is saved.
    var goalPreview: Double?
    var setup = CanopySetup()
}

extension ContentView {

    // MARK: - Shell

    var canopyShell: some View {
        let jobs = aiJobStatusRows
        return TabView(selection: $selectedTab) {
            Tab("Today", systemImage: "fork.knife", value: AppTab.today) {
                NavigationStack { PausedWhenHidden(isShown: selectedTab == .today) { AnyView(canopyToday) }.equatable() }
            }
            Tab("Progress", systemImage: "chart.bar", value: AppTab.history) {
                NavigationStack { PausedWhenHidden(isShown: selectedTab == .history) { AnyView(canopyProgress) }.equatable() }
            }
            Tab("Goals", systemImage: "target", value: AppTab.profile) {
                NavigationStack { PausedWhenHidden(isShown: selectedTab == .profile) { AnyView(canopyGoals) }.equatable() }
            }
            Tab("Add", systemImage: "plus", value: AppTab.add, role: canopyPlusRole) {
                NavigationStack(path: $canopy.addPath) {
                    PausedWhenHidden(isShown: selectedTab == .add) { canopyAdd }
                        .equatable()
                        .navigationDestination(for: AddDestination.self) { AnyView(canopyAddScreen($0)) }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selectedTab)
        .tabViewBottomAccessory(isEnabled: !jobs.isEmpty) {
            if let first = jobs.first {
                canopyJobAccessory(first, others: jobs.count - 1)
            }
        }
        .overlay(alignment: .bottom) {
            canopyToast.padding(.bottom, jobs.isEmpty ? 74 : 134)
        }
        .sheet(isPresented: $canopy.isShowingAllJobs) { AnyView(canopyJobList) }
        .sheet(isPresented: $isWeeklyInsightPresented) { AnyView(CanopySheet(closesWithDone: true) { canopyWeeklyInsight }) }
        .sheet(item: $canopy.sheet) { AnyView(canopySheet($0)) }
    }

    /// The role that sets the plus apart from the other tabs as its own round button.
    private var canopyPlusRole: TabRole {
        if #available(iOS 27.0, *) { .prominent } else { .search }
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
            Text(row.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 4)
            if others > 0 {
                Button("\(others) more") { Haptics.impact(.light); canopy.isShowingAllJobs = true }
                    .font(.subheadline)
            }
            if let action = row.action {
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
        .presentationDetents([.medium, .large])
    }

    // MARK: - Confirmation

    @ViewBuilder
    var canopyToast: some View {
        let message: (text: String, isError: Bool)? = if let barcodeErrorToastMessage {
            (barcodeErrorToastMessage, true)
        } else if isQuickAddSaveConfirmationPresented {
            ("Saved to your foods", false)
        } else if isAddConfirmationPresented {
            ("Added to \(canopy.addedDay.map(canopyDayPhrase) ?? "today")", false)
        } else {
            nil
        }
        if let message {
            Label(message.text, systemImage: message.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .glassEffect(.regular, in: .capsule)
                .padding(.horizontal, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
        } else if let undo = canopy.undo {
            HStack(spacing: 14) {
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
            .glassEffect(.regular, in: .capsule)
            .padding(.horizontal, 20)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(undo.id)
        }
    }
}
