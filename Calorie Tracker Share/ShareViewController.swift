import UIKit
import UniformTypeIdentifiers

/// Sends shared images / text off for AI analysis without leaving the current app. The result is waiting
/// the next time Calorie Tracker opens.
final class ShareViewController: UIViewController {
    /// Matches `NSExtensionActivationSupportsImageWithMaxCount` in the Info.plist.
    private let maxImages = 20
    private let statusLabel = UILabel()
    private var uploadSession: URLSession?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        statusLabel.text = "Sending to Smart Log…"
        statusLabel.font = .preferredFont(forTextStyle: .headline)
        statusLabel.textColor = .label
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        let card = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
        card.layer.cornerRadius = 18
        card.clipsToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        card.contentView.addSubview(statusLabel)
        view.addSubview(card)

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 300),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            statusLabel.topAnchor.constraint(equalTo: card.contentView.topAnchor, constant: 20),
            statusLabel.bottomAnchor.constraint(equalTo: card.contentView.bottomAnchor, constant: -20),
            statusLabel.leadingAnchor.constraint(equalTo: card.contentView.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(equalTo: card.contentView.trailingAnchor, constant: -24),
        ])

        // Start now rather than in viewDidAppear, so the work overlaps the share sheet's animation.
        Task { await handleSharedItems() }
    }

    // MARK: - Flow

    private func handleSharedItems() async {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }

        var images: [SharedImage] = []
        var texts: [String] = []
        var page: SharedPage?
        var link: URL?
        // Two at a time: quicker than one by one, while staying inside the extension's memory limit.
        for start in stride(from: 0, to: providers.count, by: 2) {
            let canLoadImages = images.count < maxImages
            async let first = loadItem(from: providers[start], allowImage: canLoadImages)
            async let second = start + 1 < providers.count
                ? loadItem(from: providers[start + 1], allowImage: canLoadImages)
                : nil
            for item in await [first, second] {
                switch item {
                case .image(let image): if images.count < maxImages { images.append(image) }
                case .text(let text): texts.append(text)
                case .page(let shared): page = shared
                case .link(let url): link = url
                case nil: break
                }
            }
        }

        var text = texts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        var recipe: RecipePage?
        if images.isEmpty {
            if let selection = page?.selection {
                // Words picked out on a page are what was eaten, not the page's recipe.
                text = selection
            } else if let link = link ?? RecipePage.link(in: text), page?.recipe == nil {
                statusLabel.text = "Reading the page…"
                recipe = await RecipePage.load(link)
            } else {
                recipe = page?.recipe
            }
            if recipe == nil, page?.selection == nil, page != nil || link != nil || RecipePage.link(in: text) != nil {
                finish(message: "Couldn't read that page.\nShare a screenshot of the recipe instead.", after: .seconds(2.5))
                return
            }
        }
        guard !images.isEmpty || !text.isEmpty || recipe != nil else {
            finish(message: "Nothing to log in that share.")
            return
        }

        guard let store = AIJobStore.shared, let job = try? queue(images: images, text: text, recipe: recipe, in: store) else {
            finish(message: "Couldn't save this for Calorie Tracker.")
            return
        }

        // Photos upload right away. A screenshot is worth a few seconds here, and if iOS stops the extension
        // meanwhile, the job is already saved and the app sends it.
        if let screenshot = images.first, images.count == 1, screenshot.isScreenshot,
           OnDeviceNutritionReader.isEnabled, OnDeviceNutritionReader.unavailableReason == nil {
            statusLabel.text = "Reading your screenshot…"
            if await readOnDevice(screenshot, for: job, in: store) {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                finish(message: "Ready in Calorie Tracker", after: .seconds(0.8))
                return
            }
        }

        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let subject = recipe != nil ? "Recipe sent" : images.isEmpty ? "Sent" : images.count > 1 ? "\(images.count) photos sent" : "Photo sent"
        if let pass = AIJobPass.load(), pass.isValid {
            // iOS carries the upload from here, so the extension can close right away.
            let session = URLSession(configuration: AIJobAPI.backgroundConfiguration(
                identifier: AIJobAPI.shareSessionPrefix + job.id
            ))
            uploadSession = session
            AIJobAPI.startUpload(of: job, from: store, pass: pass, in: session)
            finish(message: "\(subject) to Smart Log", after: .seconds(0.5))
        } else {
            finish(message: "Saved for Smart Log.\nOpen Calorie Tracker to analyze it.")
        }
    }

    private func queue(images: [SharedImage], text: String, recipe: RecipePage?, in store: AIJobStore) throws -> AIJob {
        var fields: [String: Any] = [
            "portionMeasurementPreference":
                AIJobAPI.sharedDefaults?.string(forKey: AIJobAPI.portionPreferenceKey) ?? "preferWeight",
        ]
        var job = AIJob(kind: !images.isEmpty ? .photo : recipe != nil ? .recipe : .text, origin: .share, imageCount: images.count)
        if let recipe {
            fields["recipeText"] = recipe.text
            job.recipeSteps = recipe.steps.isEmpty ? nil : recipe.steps
            job.recipeLink = recipe.link
        } else if images.isEmpty {
            fields["mealText"] = text
        } else {
            fields["acceptsRecipes"] = true
            job.sharedFingerprints = images.compactMap(\.fingerprint)
        }
        try store.create(job, fields: fields, images: images.map(\.upload))
        return job
    }

    private func readOnDevice(_ screenshot: SharedImage, for job: AIJob, in store: AIJobStore) async -> Bool {
        let prefersWeight = AIJobAPI.sharedDefaults?.string(forKey: AIJobAPI.portionPreferenceKey) ?? "preferWeight" == "preferWeight"
        // Shorter than the app waits before sending a share itself.
        guard let result = await OnDeviceNutritionReader.read(screenshot.upload.data, prefersWeight: prefersWeight, timeout: .seconds(12)),
              let name = OnDeviceNutritionReader.foodName(in: result) else { return false }
        var ready = job
        ready.state = .ready
        ready.foodNames = [name]
        do {
            try store.saveResult(result, for: job.id)
            try store.save(ready)
            return true
        } catch {
            return false
        }
    }

    /// Messages that need reading stay up for the default delay; a plain confirmation can pass quicker.
    private func finish(message: String, after delay: Duration = .seconds(1.4)) {
        statusLabel.text = message
        Task {
            try? await Task.sleep(for: delay)
            extensionContext?.completeRequest(returningItems: nil)
        }
    }

    // MARK: - Loading

    private nonisolated struct SharedImage: Sendable {
        let upload: AIJobImage
        let fingerprint: SharedImageFingerprint?
        let isScreenshot: Bool
    }

    private nonisolated enum SharedItem: Sendable {
        case image(SharedImage)
        case text(String)
        case page(SharedPage)
        case link(URL)
    }

    /// What `RecipePage.js` found in Safari.
    private nonisolated struct SharedPage: Sendable {
        let recipe: RecipePage?
        let selection: String?
    }

    private func loadItem(from provider: NSItemProvider, allowImage: Bool) async -> SharedItem? {
        if allowImage,
           provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
           let image = await loadImage(from: provider) {
            return .image(image)
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier),
           let page = await loadPage(from: provider) {
            return .page(page)
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
           let url = await loadLink(from: provider) {
            return .link(url)
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
           let text = await loadText(from: provider) {
            return .text(text)
        }
        return nil
    }

    private func loadImage(from provider: NSItemProvider) async -> SharedImage? {
        await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                // Off the main thread here, so the fingerprint is made alongside the resize.
                let upload = data.flatMap(AIJobImagePreparer.prepared)
                continuation.resume(returning: upload.map { upload in
                    SharedImage(
                        upload: upload,
                        fingerprint: autoreleasepool { SharedImageFingerprint(imageData: upload.data) },
                        isScreenshot: CGImageSourceCreateWithData(upload.data as CFData, nil).map(ScreenshotMark.isScreenshot) ?? false
                    )
                })
            }
        }
    }

    private func loadPage(from provider: NSItemProvider) async -> SharedPage? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.propertyList.identifier, options: nil) { item, _ in
                let found = (item as? [String: Any])?[NSExtensionJavaScriptPreprocessingResultsKey] as? [String: Any]
                continuation.resume(returning: found.map { found in
                    let selection = (found["selection"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    var recipe = RecipePage(
                        title: found["title"] as? String ?? "",
                        structured: found["structured"] as? [String] ?? [],
                        pageText: found["text"] as? String ?? ""
                    )
                    recipe?.link = (found["url"] as? String).flatMap(URL.init(string:))
                        .flatMap { RecipePage.isWebLink($0) ? $0.absoluteString : nil }
                    return SharedPage(
                        recipe: recipe,
                        selection: selection.isEmpty ? nil : selection
                    )
                })
            }
        }
    }

    private func loadLink(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                let url = item as? URL ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                continuation.resume(returning: url.flatMap { RecipePage.isWebLink($0) ? $0 : nil })
            }
        }
    }

    private func loadText(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                if let string = item as? String {
                    continuation.resume(returning: string)
                } else if let data = item as? Data {
                    continuation.resume(returning: String(data: data, encoding: .utf8))
                } else if let url = item as? URL, url.isFileURL {
                    continuation.resume(returning: try? String(contentsOf: url, encoding: .utf8))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
