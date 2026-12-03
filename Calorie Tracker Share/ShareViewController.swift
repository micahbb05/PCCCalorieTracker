import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Receives shared images / text, drops them in the app-group inbox, and immediately
/// opens Calorie Tracker so the main app runs them through Smart Log.
final class ShareViewController: UIViewController {
    private let maxImages = 5
    private let statusLabel = UILabel()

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
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Task { await handleSharedItems() }
    }

    // MARK: - Flow

    private func handleSharedItems() async {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }

        var images: [Data] = []
        var texts: [String] = []
        for provider in providers {
            if images.count < maxImages,
               provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
               let data = await loadImageData(from: provider) {
                images.append(data)
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                      let text = await loadText(from: provider) {
                texts.append(text)
            }
        }

        let text = texts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !images.isEmpty || !text.isEmpty else {
            finish(message: "Nothing to log in that share.")
            return
        }

        guard let id = SmartLogShareInboxWriter.write(images: images, text: text.isEmpty ? nil : text) else {
            finish(message: "Couldn't hand this to Calorie Tracker.")
            return
        }

        var components = URLComponents()
        components.scheme = "calorietracker"
        components.host = "open"
        components.queryItems = [
            URLQueryItem(name: "dest", value: "import"),
            URLQueryItem(name: "id", value: id),
        ]
        if let url = components.url, openHostApp(url) {
            extensionContext?.completeRequest(returningItems: nil)
        } else {
            // The item is saved; the app picks it up the next time it opens.
            finish(message: "Saved. Open Calorie Tracker to finish logging.")
        }
    }

    private func finish(message: String) {
        statusLabel.text = message
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            extensionContext?.completeRequest(returningItems: nil)
        }
    }

    /// Share extensions have no public API to open their containing app; walk the responder
    /// chain to the hosting UIApplication instead.
    private func openHostApp(_ url: URL) -> Bool {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:], completionHandler: nil)
                return true
            }
            responder = current.next
        }
        return false
    }

    // MARK: - Loading

    private func loadImageData(from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                continuation.resume(returning: data.flatMap(Self.downscaledJPEG))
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

    /// Decodes through ImageIO thumbnails so full-size photos never blow the extension's memory limit.
    private nonisolated static func downscaledJPEG(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2000,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.82)
    }
}
