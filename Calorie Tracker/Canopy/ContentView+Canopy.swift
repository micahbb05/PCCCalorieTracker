import SwiftUI

/// Navigation state used only by the Canopy interface.
struct CanopyState {
    enum Sheet: Identifiable {
        case manual
        case review(CanopyFood)
        case savedFood(QuickAddFood?)
        case recipe(Recipe?)
        case logRecipe(Recipe)

        var id: String {
            switch self {
            case .manual: "manual"
            case let .review(food): "review-\(food.id)"
            case let .savedFood(food): "saved-\(food?.id.uuidString ?? "new")"
            case let .recipe(recipe): "recipe-\(recipe?.id.uuidString ?? "new")"
            case let .logRecipe(recipe): "log-\(recipe.id)"
            }
        }
    }

    var sheet: Sheet?
    var isAddingWithAI = false
    var addShelf = CanopyAddView.Shelf.recent
    /// Screens pushed from the plus tab.
    var addPath: [ContentView.AddDestination] = []
    /// The day shown on Today. Nil means today, so it follows midnight.
    var shownDay: String?
    /// The bar picked on Progress. Nil means the latest day.
    var pickedDay: String?
    var isShowingAllJobs = false
    var isConfirmingReset = false
    var isConfirmingBalanceReset = false
    var isAdjustingBalance = false
    var isShowingAdjustmentInfo = false
    var setup = CanopySetup()
}

extension ContentView {

    // MARK: - Shell

    var canopyShell: some View {
        let jobs = aiJobStatusRows
        return TabView(selection: $selectedTab) {
            Tab("Today", systemImage: "fork.knife", value: AppTab.today) {
                NavigationStack { AnyView(canopyToday) }
            }
            Tab("Progress", systemImage: "chart.bar", value: AppTab.history) {
                NavigationStack { AnyView(canopyProgress) }
            }
            Tab("Goals", systemImage: "target", value: AppTab.profile) {
                NavigationStack { AnyView(canopyGoals) }
            }
            Tab("Add", systemImage: "plus", value: AppTab.add, role: canopyPlusRole) {
                NavigationStack(path: $canopy.addPath) {
                    canopyAdd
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
        .sheet(isPresented: $isCalorieChatPresented) {
            AnyView(CanopySheet(closesWithDone: true) { canopyAskLog }).interactiveDismissDisabled()
        }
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
    private var canopyToast: some View {
        let message: (text: String, isError: Bool)? = if let barcodeErrorToastMessage {
            (barcodeErrorToastMessage, true)
        } else if isQuickAddSaveConfirmationPresented {
            ("Saved to your foods", false)
        } else if isAddConfirmationPresented {
            ("Added to today", false)
        } else {
            nil
        }
        if let message {
            Label(message.text, systemImage: message.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .glassEffect(.regular, in: .capsule)
                .padding(.horizontal, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
        }
    }
}
