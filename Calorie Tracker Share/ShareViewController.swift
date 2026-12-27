import UIKit
import UniformTypeIdentifiers
import UserNotifications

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

        if AIJobAPI.sharedDefaults?.bool(forKey: AIJobAPI.isLockedKey) == true {
            showLocked(in: card)
            return
        }

        // Start now rather than in viewDidAppear, so the work overlaps the share sheet's animation.
        Task { await handleSharedItems() }
    }

    // MARK: - Subscription

    /// Nothing is read or sent. It stays up until closed, unlike the other messages, as there is more to read.
    private func showLocked(in card: UIVisualEffectView) {
        statusLabel.removeFromSuperview()
        let lock = UIImageView(image: UIImage(systemName: "lock.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold)))
        lock.tintColor = .secondaryLabel
        lock.contentMode = .center
        let title = UILabel()
        title.text = "AI needs a subscription"
        title.font = .preferredFont(forTextStyle: .headline)
        let detail = UILabel()
        detail.text = "Open Calorie Tracker to see plans. Nothing was sent."
        detail.font = .preferredFont(forTextStyle: .subheadline)
        detail.textColor = .secondaryLabel
        for label in [title, detail] {
            label.adjustsFontForContentSizeCategory = true
            label.textAlignment = .center
            label.numberOfLines = 0
        }
        var style = UIButton.Configuration.borderedProminent()
        style.title = "OK"
        style.cornerStyle = .capsule
        style.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20)
        style.baseBackgroundColor = UIColor(red: 0x3B / 255, green: 0x66 / 255, blue: 0xD6 / 255, alpha: 1)
        let done = UIButton(configuration: style, primaryAction: UIAction { [weak self] _ in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        let stack = UIStackView(arrangedSubviews: [lock, title, detail, done])
        stack.axis = .vertical
        stack.spacing = 6
        stack.setCustomSpacing(12, after: lock)
        stack.setCustomSpacing(18, after: detail)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.layer.cornerRadius = 28
        card.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            card.widthAnchor.constraint(equalToConstant: 300).withPriority(.defaultHigh),
            stack.topAnchor.constraint(equalTo: card.contentView.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: card.contentView.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: card.contentView.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: card.contentView.trailingAnchor, constant: -22),
        ])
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

        if let screenshot = images.first, images.count == 1, screenshot.isScreenshot,
           OnDeviceNutritionReader.isEnabled, OnDeviceNutritionReader.unavailableReason == nil {
            // Carries on after the extension closes, and uploads the screenshot if it can't be read here.
            ScreenshotReading(image: screenshot.upload.data, job: job, store: store).start()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            finish(message: "Screenshot sent to Smart Log", after: .seconds(0.5))
            return
        }

        if job.isFood, await isLeftForThisIPhone() {
            // The app has the memory for it, and starts as soon as it opens.
            var job = job
            job.state = .onDevice
            try? store.save(job)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            finish(message: "Saved for Smart Log.\nOpen Calorie Tracker to estimate it.")
            return
        }

        guard AIConsent.food.isAllowed else {
            // The app asks before sending it to Google's AI.
            finish(message: "Saved for Smart Log.\nOpen Calorie Tracker to finish.")
            return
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

    private func isLeftForThisIPhone() async -> Bool {
        let defaults = AIJobAPI.sharedDefaults
        if defaults?.bool(forKey: AIJobAPI.usesPhoneKey) == true { return true }
        guard defaults?.bool(forKey: AIJobAPI.offlineKey) == true, OnDeviceNutritionReader.unavailableReason == nil else { return false }
        return await AIJobAPI.isOffline()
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

private extension NSLayoutConstraint {
    func withPriority(_ priority: UILayoutPriority) -> NSLayoutConstraint {
        self.priority = priority
        return self
    }
}

/// Reads a shared screenshot in the short time iOS allows after the share sheet closes. When that isn't
/// enough, or the screenshot isn't clear, it is uploaded like any other share.
private nonisolated final class ScreenshotReading: @unchecked Sendable {
    private let image: Data
    private let job: AIJob
    private let store: AIJobStore
    private let lock = NSLock()
    private var isSettled = false
    private let done = DispatchSemaphore(value: 0)

    init(image: Data, job: AIJob, store: AIJobStore) {
        self.image = image
        self.job = job
        self.store = store
    }

    func start() {
        // iOS calls this again, with `isExpiring`, when time is up. It may also refuse the time at once.
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Reading a screenshot") { [self] isExpiring in
            if isExpiring {
                upload()
                done.signal()
                return
            }
            Task.detached(priority: .userInitiated) { [self] in
                await read()
                done.signal()
            }
            done.wait()
        }
    }

    /// The reading and the time limit can end together; only the first decides what happens.
    private func settle() -> Bool {
        lock.withLock {
            defer { isSettled = true }
            return !isSettled
        }
    }

    private func upload() {
        // Estimated by the app instead when no Pro estimates are left.
        if AIJobAPI.sharedDefaults?.bool(forKey: AIJobAPI.usesPhoneKey) == true {
            guard settle(), var job = store.load().first(where: { $0.id == job.id }), job.state == .uploading, job.attempt == 0 else { return }
            job.state = .onDevice
            try? store.save(job)
            return
        }
        // Without a valid pass, or a yes to Google's AI, the app sends it the next time it opens.
        guard settle(), AIConsent.food.isAllowed, store.hasRequest(job.id), let pass = AIJobPass.load(), pass.isValid else { return }
        let session = URLSession(configuration: AIJobAPI.backgroundConfiguration(identifier: AIJobAPI.shareSessionPrefix + job.id))
        AIJobAPI.startUpload(of: job, from: store, pass: pass, in: session)
        session.finishTasksAndInvalidate()
    }

    private func read() async {
        let prefersWeight = AIJobAPI.sharedDefaults?.string(forKey: AIJobAPI.portionPreferenceKey) ?? "preferWeight" == "preferWeight"
        // Shorter than the app waits before sending a share itself.
        guard let result = await OnDeviceNutritionReader.read(image, prefersWeight: prefersWeight, timeout: .seconds(12)),
              let name = OnDeviceNutritionReader.foodName(in: result),
              (try? store.saveResult(result, for: job.id)) != nil else { return upload() }
        // The user may have opened the app and discarded it, or added details, in the meantime.
        guard let current = store.load().first(where: { $0.id == job.id }), current.attempt == 0, settle() else { return }
        var ready = current
        ready.state = .ready
        ready.foodNames = [name]
        guard (try? store.save(ready)) != nil else { return }

        let content = UNMutableNotificationContent()
        content.title = "Your food is ready to review"
        content.body = "Open Calorie Tracker to see it."
        content.sound = .default
        // The app opens the food from this identifier.
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "ai-job." + job.id, content: content, trigger: nil)
        )
    }
}
