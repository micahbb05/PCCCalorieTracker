// Calorie Tracker 2026

import SwiftUI

/// One line of the status card that floats above the tab bar while AI works.
struct AIJobStatusRow: Identifiable {
    enum Style {
        case working, ready, failed
    }

    let id: String
    let style: Style
    let title: String
    let detail: String?
    var action: (title: String, perform: () -> Void)?
    var dismiss: (() -> Void)?
}

extension ContentView {

    // MARK: - Starting work

    /// `details` is what the user wrote about the food. Pass `arePrepared` for photos already shrunk for upload.
    func analyzeAIFoodPhotos(_ imagesData: [Data], details: String = "", arePrepared: Bool = false) {
        guard !imagesData.isEmpty else { return }
        var fields: [String: Any] = ["portionMeasurementPreference": aiPortionMeasurementPreference.rawValue, "acceptsRecipes": true]
        if !details.isEmpty { fields["details"] = details }
        aiJobs.submit(
            .photo,
            fields: fields,
            images: imagesData.map { AIJobImage(data: $0, mimeType: AIFoodPhotoUploadPreparer.mimeType(for: $0)) },
            needsPreparation: !arePrepared
        )
        Haptics.selection()
    }

    /// Takes or picks the photos to analyze.
    func aiFoodPhotoCapture(_ source: PlateImagePickerView.Source) -> AnyView {
        let close = { aiFoodPhotoRequestedPickerSource = nil }
        if AppUI.isCanopy {
            return AnyView(CanopyPhotoScreen(
                onBarcode: { close(); openAddDestination(.barcode) },
                onCancel: close
            ) { photos, details in
                close()
                analyzeAIFoodPhotos(photos, details: details, arePrepared: true)
            })
        }
        return AnyView(PlateImagePickerView(
            source: source,
            onPicked: { close(); analyzeAIFoodPhotos([$0]) },
            onCancel: close,
            selectionLimit: AIFoodPhotoService.maxImagesPerRequest,
            onPickedMultiple: { close(); analyzeAIFoodPhotos($0) }
        ))
    }

    func analyzeAITextMeal() {
        let mealText = aiMealTextInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mealText.isEmpty else { return }
        dismissKeyboard()
        aiJobs.submit(.text, fields: [
            "mealText": mealText,
            "portionMeasurementPreference": aiPortionMeasurementPreference.rawValue,
        ])
        aiMealTextInput = ""
        Haptics.selection()
    }

    func handlePhotoPlate(items: [MenuItem], imageData: Data) {
        let context = PlateEstimateContext(items: items, mealGroup: mealGroup(for: selectedMenuType))
        aiJobs.submit(
            .plate,
            fields: ["foodItems": items.map { item -> [String: Any] in
                [
                    "name": item.name,
                    "calories": item.calories,
                    "servingAmount": item.servingAmount,
                    "servingUnit": item.servingUnit,
                ]
            }],
            images: [AIJobImage(data: imageData, mimeType: AIFoodPhotoUploadPreparer.mimeType(for: imageData))],
            context: try? JSONEncoder().encode(context)
        )
        // The estimate has its own copy of the selection now, and the status card is behind the menu sheet.
        clearMenuSelection()
        isMenuSheetPresented = false
        Haptics.selection()
    }

    /// Picks up shares and results from while the app was away, then looks for new screenshots.
    func resumeAIJobs() async {
        await aiJobs.refresh()
        // A shared screenshot is often also a recent one; don't analyze it twice.
        nutritionScreenshotDetector.noteSharedFingerprints(aiJobs.takeSharedFingerprints())
        nutritionScreenshotDetector.scanIfNeeded(portionMeasurementPreference: aiPortionMeasurementPreference)
    }

    // MARK: - Reviewing results

    private func reviewAIJobs(_ jobs: [AIJob]) {
        guard let first = jobs.first else { return }
        if first.isRecipe == true {
            guard var recipe = aiJobs.result(ImportedRecipe.Response.self, for: first.id)?.recipe.recipe else { return }
            (recipe.steps, recipe.link) = (first.recipeSteps, first.recipeLink)
            Haptics.selection()
            openRecipeImport(RecipeImportRequest(recipe: recipe, jobID: first.id))
            return
        }
        reviewingAIJobIDs = jobs.map(\.id)
        switch first.kind {
        case .photo:
            let results = jobs.compactMap { aiJobs.result(AIFoodPhotoAnalysisResult.self, for: $0.id) }
            guard let result = AIFoodPhotoAnalysisResult.merged(results) else { return }
            handleAIFoodPhotoResult(result)
        case .text:
            guard let result = aiJobs.result(AITextMealAnalysisResult.self, for: first.id) else { return }
            presentAITextPlateResults(result.items)
        case .plate:
            guard let response = aiJobs.result(PlateEstimateResponse.self, for: first.id),
                  let context = aiJobs.context(PlateEstimateContext.self, for: first.id) else { return }
            aiPlateReview = plateEstimateReview(response, context: context)
        case .chat:
            openSmartLogChat()
        case .recipe:
            break // Handled above.
        }
        Haptics.selection()
    }

    /// When the food being reviewed was sent, which is when it was eaten. Nil when nothing AI read is open.
    var aiReviewSentAt: Date? {
        reviewingAIJobIDs.compactMap { aiJobs.job($0)?.createdAt }.min().map { min($0, Date()) }
    }

    // MARK: - Adding details

    /// True while the foods open for review are being corrected.
    var isUpdatingAIReview: Bool {
        reviewingAIJobIDs.contains { aiJobs.job($0)?.isInFlight == true }
    }

    var aiReviewError: String? {
        reviewingAIJobIDs.lazy.compactMap { aiJobs.job($0)?.errorMessage }.first
    }

    var canAddDetailsToAIReview: Bool {
        !reviewingAIJobIDs.isEmpty && reviewingAIJobIDs.allSatisfy(aiJobs.canAddDetails)
    }

    /// Sends the user's correction with the foods as they now stand, keyed by menu item id.
    func addDetailsToAIReview(_ text: String, foods: [String: AIJobDraft.Item]) {
        let ids = reviewingAIJobIDs
        guard ids.count > 1 else {
            guard let id = ids.first else { return }
            let listed = (aiPhotoItems ?? aiTextPlateItems ?? []).map(\.id)
            // A lone nutrition label is reviewed outside those lists.
            let items = listed.isEmpty ? Array(foods.values) : listed.compactMap { foods[$0] }
            aiJobs.addDetails(text, to: id, draft: AIJobDraft(items: items))
            return
        }
        // Shares reviewed together are separate jobs, listed in order, so each gets back only its own foods.
        var remaining = (aiPhotoItems ?? []).map(\.id)[...]
        for (index, id) in ids.enumerated() {
            let count = aiJobs.result(AIFoodPhotoAnalysisResult.self, for: id)?.items.count ?? 0
            let own = remaining.prefix(count)
            remaining = remaining.dropFirst(count)
            aiJobs.addDetails(text, to: id, draft: AIJobDraft(items: own.compactMap { foods[$0] }, index: index, count: ids.count))
        }
    }

    /// Shows the corrected foods in the review that is already open.
    func refreshAIReview() {
        guard aiPhotoItems != nil || aiTextPlateItems != nil else { return }
        let jobs = reviewingAIJobIDs.compactMap { aiJobs.job($0) }
        guard !jobs.isEmpty, jobs.allSatisfy({ $0.state == .ready }) else { return }
        if jobs.allSatisfy({ $0.errorMessage != nil }) {
            Haptics.notification(.error) // The review keeps its foods and says what went wrong.
        } else {
            reviewAIJobs(jobs)
        }
    }

    /// The reviewed foods were logged, so their results are no longer needed.
    func finishAIJobReview() {
        aiJobs.discard(reviewingAIJobIDs)
        reviewingAIJobIDs = []
    }

    /// The review was closed without logging. The results stay on the status card.
    func cancelAIJobReview() {
        reviewingAIJobIDs = []
    }

    func handleAIJobReviewRequest() {
        guard let id = aiJobs.requestedReviewID, scenePhase == .active else { return }
        aiJobs.requestedReviewID = nil
        guard !isShowingModal else { return }
        if let job = aiJobs.job(id) {
            if job.state == .ready { reviewAIJobs([job]) }
        } else if smartLogChatStore.hasUnreadReply, !AppUI.isCanopy {
            openSmartLogChat()
        }
    }

    private func openSmartLogChat() {
        isSmartLogChatPresented = true
        Haptics.selection()
    }

    private var isShowingModal: Bool {
        !hasCompletedOnboarding
            || aiPhotoItems != nil
            || aiTextPlateItems != nil
            || aiPlateReview != nil
            || foodReviewItem != nil
            || aiFoodPhotoRequestedPickerSource != nil
            || aiDetailsRequest != nil
            || editingEntry != nil
            || foodLogEntryPickerContext != nil
            || presentedHistoryDaySummary != nil
            || isSmartLogChatPresented
            || isMenuSheetPresented
            || isUSDASearchPresented
            || isExpandedHistoryChartPresented
            || isWeightChangeComparisonPresented
            || isQuickAddManagerPresented
            || isQuickAddPickerPresented
            || isAddExerciseSheetPresented
            || isAddDestinationPickerPresented
            || isResetConfirmationPresented
            || recipeImport != nil
            || canopy.sheet != nil
    }

    private func plateEstimateReview(_ response: PlateEstimateResponse, context: PlateEstimateContext) -> PlateEstimateReview {
        var ozById: [String: Double] = [:]
        var baseOzById: [String: Double] = [:]
        for item in context.items {
            let unit = item.servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let ambiguousUnit = unit.isEmpty || unit == "serving" || unit == "servings" || unit == "each" || unit == "ea" || unit == "item"
            // Missing or zero = not on plate. Count-based items use quantity; others use oz.
            if item.isCountBased {
                ozById[item.id] = (response.countByFoodName?[item.name] ?? 0).rounded(.down)
            } else {
                ozById[item.id] = response.ozByFoodName?[item.name] ?? 0
                // Only let Gemini override base serving when:
                // 1) The user has enabled AI base servings in Settings, and
                // 2) The menu unit is ambiguous ("1 each", "1 serving", etc).
                // For explicit weights/volumes like cups/oz/g, or when the toggle is off,
                // keep the Nutrislice base serving instead of Gemini's.
                if useAIBaseServings, ambiguousUnit, let base = response.baseOzByFoodName?[item.name] {
                    baseOzById[item.id] = base
                }
            }
        }
        return PlateEstimateReview(
            items: context.items,
            mealGroup: context.mealGroup,
            ozByItemId: ozById,
            baseOzByItemId: baseOzById
        )
    }

    // MARK: - Status card

    /// Floats above the tab bar on every tab, so nothing has to wait for AI to finish.
    @ViewBuilder
    var aiJobStatusCard: some View {
        let rows = aiJobStatusRows
        if !rows.isEmpty {
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    if row.id != rows.first?.id {
                        Divider().overlay(textSecondary.opacity(0.18))
                    }
                    aiJobStatusRowView(row)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(surfacePrimary)
                    .shadow(color: .black.opacity(0.28), radius: 16, y: 8)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(textSecondary.opacity(0.18), lineWidth: 1)
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { aiJobStatusCardHeight = $0 }
            .onDisappear { aiJobStatusCardHeight = 0 }
            .padding(.bottom, Self.bottomTabBarClearance)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    func aiJobStatusRowView(_ row: AIJobStatusRow) -> some View {
        HStack(spacing: 12) {
            Group {
                switch row.style {
                case .working:
                    ProgressView().controlSize(.small).tint(accent)
                case .ready:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
                case .failed:
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            .frame(width: 22)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(textPrimary)
                    .lineLimit(1)
                if let detail = row.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(textSecondary)
                        .lineLimit(row.style == .failed ? 2 : 1)
                }
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 0)

            if let action = row.action {
                Button(action.title, action: action.perform)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
                    .tint(accent)
            }
            if let dismiss = row.dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(textSecondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(row.style == .working ? "Cancel" : "Discard")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, row.dismiss == nil ? 16 : 8)
        .padding(.vertical, 10)
        .accessibilityIdentifier("aiJobStatus.\(row.id)")
    }

    var aiJobStatusRows: [AIJobStatusRow] {
        // Its answer is about to appear on the page being looked at.
        let shownOnPage = selectedTab == .add ? canopy.lookupID : nil
        let foodJobs = aiJobs.jobs.filter { $0.kind != .chat && $0.id != shownOnPage }
        return workingRows(foodJobs.filter(\.isInFlight))
            + readyRows(foodJobs.filter { $0.state == .ready })
            + foodJobs.filter { $0.state == .failed }.map(failedRow)
            + chatRows
    }

    private func discardAIJobs(_ ids: [String]) {
        aiJobs.discard(ids)
        Haptics.removal()
    }

    private func workingRows(_ jobs: [AIJob]) -> [AIJobStatusRow] {
        guard let first = jobs.first else { return [] }
        // Canopy lists extra rows on their own screen; the classic card would cover the page.
        if jobs.count > 1, AppUI.isCanopy || jobs.count <= 3 { return jobs.flatMap { workingRows([$0]) } }
        let detail: String
        if aiJobs.isOffline {
            detail = "Waiting for a connection"
        } else if jobs.contains(where: { $0.state == .uploading }) {
            detail = "Uploading…"
        } else if first.hasAddedDetails == true {
            detail = "Using your details"
        } else {
            detail = "You can close the app"
        }
        return [AIJobStatusRow(
            id: jobs.count == 1 ? first.id : "working",
            style: .working,
            title: jobs.count == 1 ? workingTitle(first) : "Analyzing \(jobs.count) requests…",
            detail: detail,
            action: jobs.count == 1 && aiJobs.canAddDetails(to: first.id)
                ? (title: "Add details", perform: { aiDetailsRequest = AIDetailsRequest(id: first.id) })
                : nil,
            dismiss: jobs.count == 1 ? { discardAIJobs([first.id]) } : nil
        )]
    }

    private func workingTitle(_ job: AIJob) -> String {
        if job.foodNames != nil { return "Updating your food…" }
        switch job.kind {
        case .text: return "Analyzing description…"
        case .plate: return "Estimating portions…"
        case .recipe: return "Reading the recipe…"
        case .photo, .chat: return job.imageCount > 1 ? "Analyzing \(job.imageCount) photos…" : "Analyzing photo…"
        }
    }

    /// Shared photos are reviewed together, however many separate shares they came in.
    private func readyRows(_ jobs: [AIJob]) -> [AIJobStatusRow] {
        let sharedPhotos = jobs.filter { $0.origin == .share && $0.kind == .photo && $0.isRecipe != true }
        let others = jobs.filter { job in !sharedPhotos.contains { $0.id == job.id } }
        let groups = (sharedPhotos.isEmpty ? [] : [sharedPhotos]) + others.map { [$0] }
        return groups.map { group in
            let names = group.flatMap { $0.foodNames ?? [] }
            return AIJobStatusRow(
                id: group[0].id,
                style: .ready,
                title: group[0].isRecipe == true ? "Recipe ready" : group[0].kind == .plate ? "Portions ready" : "\(names.count) food\(names.count == 1 ? "" : "s") ready",
                detail: group.contains { $0.errorMessage != nil }
                    ? "Couldn't update with your details"
                    : names.isEmpty ? nil : names.joined(separator: ", "),
                action: ("Review", { reviewAIJobs(group) }),
                dismiss: { discardAIJobs(group.map(\.id)) }
            )
        }
    }

    private func failedRow(_ job: AIJob) -> AIJobStatusRow {
        AIJobStatusRow(
            id: job.id,
            style: .failed,
            title: job.kind == .recipe ? "Recipe not imported" : "Analysis failed",
            detail: job.errorMessage,
            action: ("Retry", { aiJobs.retry(job.id) }),
            dismiss: { discardAIJobs([job.id]) }
        )
    }

    private var chatRows: [AIJobStatusRow] {
        // Canopy has no chat.
        if AppUI.isCanopy { return [] }
        if smartLogChatStore.isSending {
            return [AIJobStatusRow(id: "chat", style: .working, title: "Smart Log is thinking…", detail: nil, action: ("Open", openSmartLogChat))]
        }
        if smartLogChatStore.canRetry {
            return [AIJobStatusRow(id: "chat", style: .failed, title: "Smart Log couldn't reply", detail: nil, action: ("Open", openSmartLogChat))]
        }
        if smartLogChatStore.hasUnreadReply {
            return [AIJobStatusRow(id: "chat", style: .ready, title: "Smart Log replied", detail: nil, action: ("Open", openSmartLogChat))]
        }
        return []
    }
}
