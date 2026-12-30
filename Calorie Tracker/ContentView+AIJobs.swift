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

/// Foods AI found, as the review lists them, with how much of each was eaten.
struct AIReviewFoods {
    var items: [MenuItem] = []
    var oz: [String: Double] = [:]
    var baseOz: [String: Double] = [:]

    mutating func add(_ other: AIReviewFoods) {
        items += other.items
        oz.merge(other.oz) { $1 }
        baseOz.merge(other.baseOz) { $1 }
    }
}

enum AIJobReview {
    /// Finished jobs in the groups they are reviewed in. Canopy shows every photo and description on one page;
    /// the classic interface only does that for shared photos.
    static func groups(_ ready: [AIJob], isCanopy: Bool) -> [[AIJob]] {
        let together = ready.filter {
            $0.isRecipe != true && ($0.kind == .photo && (isCanopy || $0.origin == .share) || $0.kind == .text && isCanopy)
        }
        let others = ready.filter { job in !together.contains { $0.id == job.id } }
        return (together.isEmpty ? [] : [together]) + others.map { [$0] }
    }

    /// The same correction goes to every job on the page, and each only has some of the foods.
    /// The server explains that by itself when all of them are photos.
    static func details(_ text: String, index: Int) -> String {
        text + "\n(The earlier draft is only part of what I ate. Ignore anything above about foods that aren't in it"
            + (index == 0 ? ", except foods I say to add.)" : ", and don't add foods.)")
    }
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
            }
            .navigationTransition(.zoom(sourceID: CanopyCameraButton.photo, in: canopyCameraZoom)))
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
        if jobs.count > 1 { return reviewTogether(jobs) }
        if first.isRecipe == true {
            guard var recipe = aiJobs.result(ImportedRecipe.Response.self, for: first.id)?.recipe.recipe else { return }
            (recipe.steps, recipe.link) = (first.recipeSteps, first.recipeLink)
            Haptics.selection()
            openRecipeImport(RecipeImportRequest(recipe: recipe, jobID: first.id))
            return
        }
        reviewingAIJobIDs = [first.id]
        aiReviewJobByFoodID = [:]
        switch first.kind {
        case .photo:
            guard let result = aiJobs.result(AIFoodPhotoAnalysisResult.self, for: first.id) else { return }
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

    /// Lists the foods of several photos and descriptions on one page.
    private func reviewTogether(_ jobs: [AIJob]) {
        var foods = AIReviewFoods(), jobByFoodID: [String: String] = [:], shown: [String] = []
        for job in jobs {
            let found: AIReviewFoods? = switch job.kind {
            case .photo: aiJobs.result(AIFoodPhotoAnalysisResult.self, for: job.id).map { aiReviewFoods($0) }
            case .text: aiJobs.result(AITextMealAnalysisResult.self, for: job.id).map { aiReviewFoods($0.items) }
            case .chat, .plate, .recipe: nil
            }
            // One that can't be read stays on the status bar.
            guard let found else { continue }
            foods.add(found)
            shown.append(job.id)
            for item in found.items { jobByFoodID[item.id] = job.id }
        }
        guard !foods.items.isEmpty else { return }
        reviewingAIJobIDs = shown
        aiReviewJobByFoodID = jobByFoodID
        aiPhotoItems = foods.items
        aiPhotoOzByItemId = foods.oz
        aiPhotoBaseOzByItemId = foods.baseOz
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
        // Foods reviewed together come from separate jobs, so each gets back only its own.
        let listed = (aiPhotoItems ?? []).map(\.id)
        let areAllPhotos = ids.allSatisfy { aiJobs.job($0)?.kind == .photo }
        for (index, id) in ids.enumerated() {
            let items = listed.filter { aiReviewJobByFoodID[$0] == id }.compactMap { foods[$0] }
            if areAllPhotos {
                aiJobs.addDetails(text, to: id, draft: AIJobDraft(items: items, index: index, count: ids.count))
            } else {
                aiJobs.addDetails(AIJobReview.details(text, index: index), to: id, draft: AIJobDraft(items: items))
            }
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
        aiReviewJobByFoodID = [:]
    }

    /// The review was closed without logging. The results stay on the status card.
    func cancelAIJobReview() {
        reviewingAIJobIDs = []
        aiReviewJobByFoodID = [:]
    }

    func handleAIJobReviewRequest() {
        guard let id = aiJobs.requestedReviewID, scenePhase == .active else { return }
        aiJobs.requestedReviewID = nil
        guard !isShowingModal else { return }
        if aiJobs.job(id) != nil {
            let groups = AIJobReview.groups(aiJobs.jobs.filter { $0.state == .ready }, isCanopy: AppUI.isCanopy)
            if let group = groups.first(where: { $0.contains { $0.id == id } }) { reviewAIJobs(group) }
        } else if smartLogChatStore.hasUnreadReply, !AppUI.isCanopy {
            openSmartLogChat()
        }
    }

    private func openSmartLogChat() {
        isSmartLogChatPresented = true
        Haptics.selection()
    }

    // MARK: - Estimates on this iPhone

    /// Explains the change the first time, over the free estimate that is already running.
    func tellAboutPhoneEstimates(_ id: String) {
        Task {
            // The camera is still sliding away.
            try? await Task.sleep(for: .milliseconds(600))
            guard !isShowingModal, CanopyAIAccess.shared.tellsNow() else { return }
            CanopyAIAccess.shared.notice = .moved { aiJobs.redoOnline([id]) }
        }
    }

    /// Offers another way when this iPhone couldn't make out a photo. By itself only for one just sent.
    func showPhotoProblem(_ job: AIJob, asked: Bool) {
        guard let problem = job.problem, AppUI.isCanopy else { return }
        guard asked || (Date().timeIntervalSince(job.createdAt) < 60 && scenePhase == .active && !isShowingModal) else { return }
        func then(_ next: @escaping () -> Void) -> () -> Void {
            { aiJobs.discard([job.id]); next() }
        }
        let retake = then { openCanopyDestination(.aiPhoto) }
        CanopyAIAccess.shared.notice = switch problem {
        case .label: .unreadableLabel(retake: retake, type: then { openCanopyDestination(.manualEntry) })
        case .numbers: .unreadableNumbers(type: then { openCanopyDestination(.manualEntry) }, describe: then { selectedTab = .add })
        case .photo: .unclearPhoto(describe: then { selectedTab = .add }, retake: retake)
        }
    }

    /// Where the foods open for review came from, when it was this iPhone. Only labels read under a plan say so.
    var aiReviewSource: CanopyPhoneSource? {
        let sources = reviewingAIJobIDs.compactMap { id -> CanopyPhoneSource? in
            switch aiJobs.job(id)?.kind {
            case .photo:
                guard let result = aiJobs.result(AIFoodPhotoAnalysisResult.self, for: id) else { return nil }
                if result.estimatedHere == true { return .estimate }
                guard result.readHere == true, CanopyAIAccess.shared.plan != .open else { return nil }
                return result.mode == .nutritionLabel ? .label : .screenshot
            case .text:
                return aiJobs.result(AITextMealAnalysisResult.self, for: id)?.estimatedHere == true ? .estimate : nil
            default: return nil
            }
        }
        if sources.contains(.estimate) { return .estimate }
        return sources.count == reviewingAIJobIDs.count ? sources.first : nil
    }

    /// Asks for Pro estimates of the foods open for review that this iPhone estimated.
    func redoAIReviewOnline() {
        aiJobs.redoOnline(reviewingAIJobIDs.filter { id in
            aiJobs.job(id)?.kind == .text
                ? aiJobs.result(AITextMealAnalysisResult.self, for: id)?.estimatedHere == true
                : aiJobs.result(AIFoodPhotoAnalysisResult.self, for: id)?.estimatedHere == true
        })
    }

    var isShowingModal: Bool {
        !hasCompletedOnboarding
            || canopy.isShowingWhatsNew
            || canopy.isAskingForDetails
            || aiPhotoItems != nil
            || aiTextPlateItems != nil
            || aiPlateReview != nil
            || foodReviewItem != nil
            || aiFoodPhotoRequestedPickerSource != nil
            || canopy.isScanning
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
            || CanopyAIAccess.shared.notice != nil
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
                if useAIBaseServings, CanopyAIAccess.shared.runsByItself, ambiguousUnit, let base = response.baseOzByFoodName?[item.name] {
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
        let working = workingRows(foodJobs.filter(\.isInFlight))
        let ready = readyRows(foodJobs.filter { $0.state == .ready })
        // Canopy's bar only has room for the first, and finished food is the one to act on.
        return (AppUI.isCanopy ? ready + working : working + ready)
            + foodJobs.filter { $0.state == .failed }.map(failedRow)
            + chatRows
    }

    func discardAIJobs(_ ids: [String]) {
        aiJobs.discard(ids)
        Haptics.removal()
    }

    private func workingRows(_ jobs: [AIJob]) -> [AIJobStatusRow] {
        guard let first = jobs.first else { return [] }
        // Canopy lists extra rows on their own screen; the classic card would cover the page.
        if jobs.count > 1, AppUI.isCanopy || jobs.count <= 3 { return jobs.flatMap { workingRows([$0]) } }
        let detail: String
        if jobs.allSatisfy({ $0.state == .onDevice }) {
            detail = "On this iPhone"
        } else if aiJobs.isOffline {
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

    private func readyRows(_ jobs: [AIJob]) -> [AIJobStatusRow] {
        AIJobReview.groups(jobs, isCanopy: AppUI.isCanopy).map { group in
            let names = group.flatMap { $0.foodNames ?? [] }
            return AIJobStatusRow(
                id: group[0].id,
                style: .ready,
                title: group[0].isRecipe == true ? "Recipe ready" : group[0].kind == .plate ? "Portions ready" : "\(names.count) food\(names.count == 1 ? "" : "s") ready",
                detail: group.contains { $0.errorMessage != nil }
                    ? "Couldn't update with your details"
                    : names.isEmpty ? nil : names.joined(separator: ", "),
                action: ("Review", { reviewAIJobs(group) }),
                dismiss: {
                    // One tap shouldn't throw away several meals.
                    if AppUI.isCanopy, group.count > 1 {
                        canopy.discardingJobIDs = group.map(\.id)
                    } else {
                        discardAIJobs(group.map(\.id))
                    }
                }
            )
        }
    }

    private func failedRow(_ job: AIJob) -> AIJobStatusRow {
        AIJobStatusRow(
            id: job.id,
            style: .failed,
            title: job.problem != nil ? job.errorMessage ?? "Analysis failed" : job.kind == .recipe ? "Recipe not imported" : "Analysis failed",
            detail: job.problem != nil ? nil : job.errorMessage,
            action: job.problem != nil ? ("Fix", { showPhotoProblem(job, asked: true) }) : ("Retry", { aiJobs.retry(job.id) }),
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
