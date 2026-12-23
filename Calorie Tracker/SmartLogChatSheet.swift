import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct SmartLogChatSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var requestStore: SmartLogChatRequestStore

    @Binding var reviewItems: [MenuItem]?
    @Binding var reviewOzByItemId: [String: Double]
    @Binding var reviewBaseOzByItemId: [String: Double]
    let trackedNutrientKeys: [String]
    let mealGroup: MealGroup
    let quickAddFoodNames: Set<String>
    let portionMeasurementPreference: AIPortionMeasurementPreference
    let onReviewDraft: (SmartLogChatAnalysisResult) -> Void
    let onConfirmReview: ([(MenuItem, oz: Double, baseOz: Double)]) -> Void
    let onDismissReview: () -> Void
    let onAddToQuickAdd: (QuickAddFood) -> Void

    @State private var inputText = ""
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var attachedImages: [SmartLogChatAttachment] = []
    @State private var cameraSource: PlateImagePickerView.Source?
    @State private var isFileImporterPresented = false
    @State private var isPreparingAttachments = false

    private let maxImageCount = 12

    private var accent: Color { AppTheme.accent }
    private var background: Color {
        if AppUI.isCanopy { return Canopy.background }
        return colorScheme == .dark ? AppTheme.surfaceBase(for: AppThemeStyle.active) : Color(.systemGroupedBackground)
    }
    private var surface: Color {
        if AppUI.isCanopy { return Canopy.fill }
        return colorScheme == .dark ? AppTheme.surfaceElevated(for: AppThemeStyle.active) : Color(.secondarySystemGroupedBackground)
    }
    private var inputSurface: Color {
        if AppUI.isCanopy { return Canopy.fill }
        return colorScheme == .dark ? AppTheme.inputSurface(for: AppThemeStyle.active) : Color(.tertiarySystemGroupedBackground)
    }
    private var primaryText: Color {
        if AppUI.isCanopy { return Canopy.ink }
        return colorScheme == .dark ? .white.opacity(0.94) : .primary
    }
    private var secondaryText: Color {
        if AppUI.isCanopy { return Canopy.secondary }
        return colorScheme == .dark ? AppTheme.secondaryText : .secondary
    }
    private var trimmedInput: String {
        inputText.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var canSend: Bool {
        !requestStore.isSending && !isPreparingAttachments && (!trimmedInput.isEmpty || !attachedImages.isEmpty)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(requestStore.messages) { message in
                                messageBubble(message)
                                    .id(message.id)
                            }

                            if requestStore.isSending {
                                progressBubble
                                    .id("smart-log-chat-loading")
                            }

                            if let currentDraft = requestStore.currentDraft {
                                draftCard(currentDraft)
                                    .id("draft-card")
                            }
                        }
                        .padding(16)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: requestStore.messages.count) { _, _ in
                        scrollToBottom(proxy)
                    }
                    .onChange(of: requestStore.currentDraft?.responseText) { _, _ in
                        scrollToBottom(proxy)
                    }
                    .onChange(of: requestStore.isSending) { _, _ in
                        scrollToBottom(proxy)
                    }
                }

                composer
            }
            .background(background.ignoresSafeArea())
            .navigationTitle("Smart Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("New Chat") {
                        requestStore.startOver()
                    }
                    .disabled(requestStore.messages.count < 2)
                }
            }
            .alert("Smart Log failed", isPresented: Binding(
                get: { requestStore.errorMessage != nil },
                set: { if !$0 { requestStore.errorMessage = nil } }
            )) {
                if requestStore.canRetry {
                    Button("Retry") {
                        requestStore.retry()
                    }
                }
                Button("OK", role: .cancel) {
                    requestStore.errorMessage = nil
                }
            } message: {
                Text(requestStore.errorMessage ?? "Unknown error")
            }
            .fullScreenCover(item: $cameraSource) { source in
                PlateImagePickerView(source: source, onPicked: { data in
                    cameraSource = nil
                    addAttachment(data)
                }, onCancel: {
                    cameraSource = nil
                })
            }
            .onChange(of: selectedPhotoItems) { _, items in
                loadPhotoItems(items)
            }
            .fileImporter(
                isPresented: $isFileImporterPresented,
                allowedContentTypes: [.image, .pdf],
                allowsMultipleSelection: true
            ) { result in
                loadFileImportResult(result)
            }
            .onAppear {
                requestStore.markOpened()
            }
            .onDisappear {
                requestStore.markClosed()
            }
            .fullScreenCover(isPresented: Binding(
                get: { reviewItems != nil },
                set: { if !$0 { onDismissReview() } }
            )) {
                if let items = reviewItems {
                    PlateEstimateResultView(
                        items: items,
                        ozByItemId: $reviewOzByItemId,
                        baseOzByItemId: reviewBaseOzByItemId,
                        trackedNutrientKeys: trackedNutrientKeys,
                        mealGroup: mealGroup,
                        onConfirm: { pairs in
                            onConfirmReview(pairs)
                        },
                        onDismiss: {
                            onDismissReview()
                        },
                        onAddToQuickAdd: onAddToQuickAdd,
                        quickAddFoodNames: quickAddFoodNames
                    )
                }
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !attachedImages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(attachedImages) { attachment in
                            ZStack(alignment: .topTrailing) {
                                attachmentPreview(attachment)

                                Button {
                                    attachedImages.removeAll { $0.id == attachment.id }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(.white, Color.black.opacity(0.55))
                                }
                                .buttonStyle(.plain)
                                .padding(4)
                            }
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }

            HStack(alignment: .bottom, spacing: 10) {
                Button {
                    cameraSource = .camera
                } label: {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(inputSurface))
                }
                .buttonStyle(.plain)
                .disabled(requestStore.isSending || isPreparingAttachments || attachedImages.count >= maxImageCount)

                PhotosPicker(
                    selection: $selectedPhotoItems,
                    maxSelectionCount: max(1, maxImageCount - attachedImages.count),
                    matching: .images
                ) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(inputSurface))
                }
                .buttonStyle(.plain)
                .disabled(requestStore.isSending || isPreparingAttachments || attachedImages.count >= maxImageCount)

                Button {
                    isFileImporterPresented = true
                } label: {
                    Image(systemName: "paperclip")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(inputSurface))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Attach file")
                .disabled(requestStore.isSending || isPreparingAttachments || attachedImages.count >= maxImageCount)

                TextField("Describe food or add context", text: $inputText, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(inputSurface)
                    )

                Button {
                    send()
                } label: {
                    if requestStore.isSending {
                        ProgressView()
                            .frame(width: 38, height: 38)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(Circle().fill(canSend ? accent : secondaryText.opacity(0.45)))
                    }
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
            }

            if attachedImages.count >= maxImageCount {
                Text("Maximum of \(maxImageCount) images or PDFs attached.")
                    .font(.caption2)
                    .foregroundStyle(secondaryText)
            } else if isPreparingAttachments {
                Label("Preparing attachments", systemImage: "paperclip")
                    .font(.caption2)
                    .foregroundStyle(secondaryText)
            }
        }
        .padding(14)
        .background(.bar)
    }

    private func messageBubble(_ message: SmartLogChatMessage) -> some View {
        HStack {
            if message.role == .user {
                Spacer(minLength: 36)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(message.text)
                    .font(.body)
                    .foregroundStyle(message.role == .user ? .white : primaryText)

                if message.imageCount > 0 {
                    Label("\(message.imageCount) photo\(message.imageCount == 1 ? "" : "s")", systemImage: "photo")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(message.role == .user ? .white.opacity(0.8) : secondaryText)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(message.role == .user ? accent : surface)
            )

            if message.role == .assistant {
                Spacer(minLength: 36)
            }
        }
    }

    private var progressBubble: some View {
        HStack {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                    .tint(accent)

                Text("Smart Log is thinking")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(primaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(surface)
            )

            Spacer(minLength: 36)
        }
    }

    private func draftCard(_ draft: SmartLogChatAnalysisResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Draft foods", systemImage: "sparkles")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(primaryText)
                Spacer()
                Text("\(draft.items.count)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(accent))
            }

            ForEach(draft.items.prefix(4)) { item in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(primaryText)
                            .lineLimit(1)
                        Text("\(item.calories) cal · \(item.protein)g protein")
                            .font(.caption)
                            .foregroundStyle(secondaryText)
                    }
                    Spacer()
                }
            }

            if draft.items.count > 4 {
                Text("+ \(draft.items.count - 4) more")
                    .font(.caption)
                    .foregroundStyle(secondaryText)
            }

            Button {
                onReviewDraft(draft)
            } label: {
                Text("Review foods")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .disabled(draft.items.isEmpty)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(surface)
        )
    }

    private func send() {
        let text = trimmedInput
        let attachments = attachedImages.map(\.uploadAttachment)
        guard !text.isEmpty || !attachments.isEmpty else { return }

        let userMessage = SmartLogChatMessage(
            role: .user,
            text: text.isEmpty ? "Please draft foods from these files." : text,
            imageCount: attachments.count
        )
        inputText = ""
        attachedImages = []
        selectedPhotoItems = []
        requestStore.beginRequest(
            text: userMessage.text,
            attachments: attachments,
            portionMeasurementPreference: portionMeasurementPreference
        )
    }

    private func addAttachment(_ data: Data) {
        guard attachedImages.count < maxImageCount else { return }
        isPreparingAttachments = true
        Task {
            let prepared = await SmartLogAttachmentLoader.preparedImageAttachment(from: data)
            await MainActor.run {
                if let prepared, attachedImages.count < maxImageCount {
                    attachedImages.append(SmartLogChatAttachment(prepared))
                }
                isPreparingAttachments = false
            }
        }
    }

    private func loadPhotoItems(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        isPreparingAttachments = true
        Task {
            defer {
                Task { @MainActor in
                    isPreparingAttachments = false
                    selectedPhotoItems = []
                }
            }
            for item in items {
                if Task.isCancelled { return }
                let hasCapacity = await MainActor.run {
                    attachedImages.count < maxImageCount
                }
                if !hasCapacity { break }
                if let data = try? await item.loadTransferable(type: Data.self) {
                    let prepared = await SmartLogAttachmentLoader.preparedImageAttachment(from: data)
                    await MainActor.run {
                        if let prepared, attachedImages.count < maxImageCount {
                            attachedImages.append(SmartLogChatAttachment(prepared))
                        }
                    }
                }
            }
        }
    }

    private func loadFileImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            loadFileURLs(urls)
        case .failure(let error):
            requestStore.errorMessage = error.localizedDescription
        }
    }

    private func loadFileURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        isPreparingAttachments = true
        Task {
            defer {
                Task { @MainActor in
                    isPreparingAttachments = false
                }
            }
            for url in urls {
                if Task.isCancelled { return }
                let hasCapacity = await MainActor.run {
                    attachedImages.count < maxImageCount
                }
                if !hasCapacity { break }

                do {
                    if let prepared = try await SmartLogAttachmentLoader.preparedFileAttachment(from: url) {
                        await MainActor.run {
                            if attachedImages.count < maxImageCount {
                                attachedImages.append(SmartLogChatAttachment(prepared))
                            }
                        }
                    }
                } catch {
                    await MainActor.run {
                        requestStore.errorMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func attachmentPreview(_ attachment: SmartLogChatAttachment) -> some View {
        if let image = attachment.previewImage {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 70, height: 70)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            VStack(spacing: 6) {
                Image(systemName: "doc.richtext.fill")
                    .font(.system(size: 24, weight: .semibold))
                Text("PDF")
                    .font(.caption2.weight(.bold))
            }
            .foregroundStyle(accent)
            .frame(width: 70, height: 70)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(inputSurface)
            )
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation(.easeOut(duration: 0.2)) {
                if requestStore.currentDraft != nil {
                    proxy.scrollTo("draft-card", anchor: .bottom)
                } else if requestStore.isSending {
                    proxy.scrollTo("smart-log-chat-loading", anchor: .bottom)
                } else if let last = requestStore.messages.last {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
    }
}

private struct SmartLogChatAttachment: Identifiable {
    let id = UUID()
    let data: Data
    let mimeType: String
    let previewImage: UIImage?

    init(_ prepared: PreparedSmartLogAttachment) {
        self.data = prepared.data
        self.mimeType = prepared.mimeType
        self.previewImage = prepared.previewData.flatMap(UIImage.init(data:))
    }

    init(data: Data, mimeType: String, previewImage: UIImage?) {
        self.data = data
        self.mimeType = mimeType
        self.previewImage = previewImage
    }

    var uploadAttachment: SmartLogChatUploadAttachment {
        SmartLogChatUploadAttachment(data: data, mimeType: mimeType)
    }
}
