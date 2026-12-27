import Combine
import Photos
import UIKit
import Vision

/// Watches for recent screenshots of nutrition info (labels, calorie / macro lists, ChatGPT estimates)
/// and pre-runs them through the Smart Log photo analysis so they can be logged in one tap.
@MainActor
final class NutritionScreenshotDetector: ObservableObject {
    static let enabledDefaultsKey = "smartLogScreenshotDetectionEnabled"

    enum State {
        case idle
        case analyzing(thumbnail: UIImage?, imageCount: Int)
        case ready(result: AIFoodPhotoAnalysisResult, thumbnail: UIImage?, imageCount: Int)
        case failed(message: String, thumbnail: UIImage?, images: [Data])
    }

    @Published private(set) var state: State = .idle

    /// Only screenshots taken this recently are considered.
    private let recencyWindow: TimeInterval = 20 * 60
    /// Screenshots taken within this gap of each other are treated as one batch.
    private let batchGap: TimeInterval = 2 * 60

    private let handledIdentifiersKey = "smartLogScreenshotHandledAssetIDs"
    private let maxRememberedIdentifiers = 300
    private var scanTask: Task<Void, Never>?
    private var pendingAssetIdentifiers: [String] = []
    private var pendingFingerprints: [SharedImageFingerprint] = []

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: enabledDefaultsKey)
    }

    static var hasFullPhotoAccess: Bool {
        PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized
    }

    var isActive: Bool {
        if case .idle = state { return false }
        return true
    }

    // MARK: - Scanning

    func scanIfNeeded(portionMeasurementPreference: AIPortionMeasurementPreference) {
        guard Self.isEnabled, Self.hasFullPhotoAccess, CanopyAIAccess.shared.runsByItself else { return }
        guard scanTask == nil, !isActive else { return }
        // Said no before, so it isn't asked again just for opening the app.
        guard !AIConsent.food.isDeclined else { return }

        scanTask = Task { [weak self] in
            await self?.scan(portionMeasurementPreference: portionMeasurementPreference)
            self?.scanTask = nil
        }
    }

    private func scan(portionMeasurementPreference: AIPortionMeasurementPreference) async {
        let handled = handledIdentifiers
        let assets = recentScreenshotBatch(excluding: handled)
        guard !assets.isEmpty else { return }

        var matches: [(id: String, data: Data, fingerprint: SharedImageFingerprint?)] = []
        var checkedIDs: [String] = []
        for asset in assets {
            guard let data = await Self.imageData(for: asset) else { continue }
            checkedIDs.append(asset.localIdentifier)
            let text = await Self.recognizedText(in: data)
            if NutritionTextScorer.looksLikeNutritionInfo(text) || NutritionTextScorer.looksLikeRecipe(text) {
                matches.append((asset.localIdentifier, data, SharedImageFingerprint(imageData: data)))
            }
        }

        // Checked after the loop so a share that arrived during text recognition counts too.
        matches.removeAll { match in
            match.fingerprint.map(RecentlySharedImages.contains) ?? false
        }
        let matchedIDs = matches.map(\.id)
        let matchedImages = matches.map(\.data)

        guard !matchedImages.isEmpty else {
            // Nothing nutrition-related, or already shared to Smart Log: remember them so they are not re-checked on every open.
            markHandled(checkedIDs)
            return
        }

        guard await AIConsentQuestion.allows(.food) else { return }
        pendingAssetIdentifiers = matchedIDs
        pendingFingerprints = matches.compactMap(\.fingerprint)
        let thumbnail = Self.thumbnail(from: matchedImages[0])
        state = .analyzing(thumbnail: thumbnail, imageCount: matchedImages.count)
        // Non-matching screenshots in the batch are done; matches are marked when the card is acted on.
        markHandled(checkedIDs.filter { !matchedIDs.contains($0) })

        await analyze(images: matchedImages, thumbnail: thumbnail, portionMeasurementPreference: portionMeasurementPreference)
    }

    private func analyze(images: [Data], thumbnail: UIImage?, portionMeasurementPreference: AIPortionMeasurementPreference) async {
        do {
            let result = try await AIFoodPhotoService().analyze(
                imagesData: images,
                portionMeasurementPreference: portionMeasurementPreference,
                acceptsRecipes: true
            )
            guard isActive else { return }
            state = .ready(result: result, thumbnail: thumbnail, imageCount: images.count)
            Haptics.selection()
        } catch {
            guard isActive else { return }
            state = .failed(message: error.localizedDescription, thumbnail: thumbnail, images: images)
        }
    }

    func retry(portionMeasurementPreference: AIPortionMeasurementPreference) {
        guard case let .failed(_, thumbnail, images) = state else { return }
        state = .analyzing(thumbnail: thumbnail, imageCount: images.count)
        Task { [weak self] in
            await self?.analyze(images: images, thumbnail: thumbnail, portionMeasurementPreference: portionMeasurementPreference)
        }
    }

    /// Clears the card and makes sure these screenshots never prompt again.
    func dismiss() {
        markHandled(pendingAssetIdentifiers)
        pendingAssetIdentifiers = []
        pendingFingerprints = []
        state = .idle
    }

    /// Call when images arrive through the share sheet, so their photo library copies are not offered again.
    func noteSharedFingerprints(_ fingerprints: [SharedImageFingerprint]) {
        RecentlySharedImages.record(fingerprints)
        // The screenshot may already be on the card from an earlier open.
        if isActive,
           !pendingFingerprints.isEmpty,
           pendingFingerprints.count == pendingAssetIdentifiers.count,
           pendingFingerprints.allSatisfy(RecentlySharedImages.contains) {
            dismiss()
        }
    }

    // MARK: - Photo library

    /// The newest unhandled screenshots, grouped so a multi-screenshot capture comes through together.
    private func recentScreenshotBatch(excluding handled: Set<String>) -> [PHAsset] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "mediaType == %d AND (mediaSubtypes & %d) != 0 AND creationDate > %@",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaSubtype.photoScreenshot.rawValue,
            Date().addingTimeInterval(-recencyWindow) as NSDate
        )
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 12

        let fetched = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []
        fetched.enumerateObjects { asset, _, _ in assets.append(asset) }
        assets = assets.filter { !handled.contains($0.localIdentifier) }
        guard let newest = assets.first else { return [] }

        // Walk back from the newest while screenshots stay within `batchGap` of each other.
        var batch = [newest]
        var previousDate = newest.creationDate ?? Date()
        for asset in assets.dropFirst() {
            guard batch.count < AIFoodPhotoService.maxImagesPerRequest,
                  let date = asset.creationDate,
                  previousDate.timeIntervalSince(date) <= batchGap else { break }
            batch.append(asset)
            previousDate = date
        }
        // Oldest first, so a long label split across screenshots reads top to bottom.
        return batch.reversed()
    }

    private static func imageData(for asset: PHAsset) async -> Data? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            options.version = .current
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                continuation.resume(returning: data)
            }
        }
    }

    // MARK: - On-device text recognition

    private static func recognizedText(in data: Data) async -> String {
        await Task.detached(priority: .userInitiated) {
            guard let cgImage = UIImage(data: data)?.cgImage else { return "" }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                return ""
            }
            return (request.results ?? [])
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: "\n")
        }.value
    }

    private static func thumbnail(from data: Data) -> UIImage? {
        guard let image = UIImage(data: data) else { return nil }
        let target: CGFloat = 160
        let scale = target / max(image.size.width, image.size.height, 1)
        guard scale < 1 else { return image }
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: size).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    // MARK: - Handled bookkeeping

    private var handledIdentifiers: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: handledIdentifiersKey) ?? [])
    }

    private func markHandled(_ identifiers: [String]) {
        guard !identifiers.isEmpty else { return }
        var list = UserDefaults.standard.stringArray(forKey: handledIdentifiersKey) ?? []
        for id in identifiers where !list.contains(id) {
            list.append(id)
        }
        if list.count > maxRememberedIdentifiers {
            list.removeFirst(list.count - maxRememberedIdentifiers)
        }
        UserDefaults.standard.set(list, forKey: handledIdentifiersKey)
    }
}

/// Cheap on-device check so unrelated screenshots are never uploaded.
enum NutritionTextScorer {
    private static let energyTerms = ["calorie", "kcal", "cals", "energy"]
    private static let macroTerms = ["protein", "carb", "fat", "fiber", "fibre", "sugar", "sodium"]
    private static let labelTerms = ["nutrition facts", "serving size", "servings per", "daily value", "macros", "per serving", "total fat"]

    nonisolated static func looksLikeNutritionInfo(_ rawText: String) -> Bool {
        let text = rawText.lowercased()
        guard text.count >= 12 else { return false }

        let hasEnergy = energyTerms.contains { text.contains($0) }
        let macroHits = macroTerms.filter { text.contains($0) }.count
        let labelHits = labelTerms.filter { text.contains($0) }.count
        let quantityHits = quantityMatchCount(in: text)

        if labelHits >= 1 && (hasEnergy || macroHits >= 2) && quantityHits >= 2 { return true }
        if hasEnergy && macroHits >= 1 && quantityHits >= 2 { return true }
        if macroHits >= 3 && quantityHits >= 3 { return true }
        return false
    }

    /// Amounts to cook with, under a heading. The ingredients on a package have no amounts.
    nonisolated static func looksLikeRecipe(_ rawText: String) -> Bool {
        let text = rawText.lowercased()
        return text.contains("ingredients") && matchCount(
            of: #"[\d½¼¾⅓⅔⅛]\s?(?:cups?|tbsps?|tablespoons?|tsps?|teaspoons?|oz|ounces?|lbs?|pounds?|grams?|g|kg|ml|cloves?|cans?)\b"#, in: text
        ) >= 3
    }

    private nonisolated static func quantityMatchCount(in text: String) -> Int {
        matchCount(of: #"\d+(?:\.\d+)?\s?(?:g|mg|kcal|cal|calories)\b"#, in: text)
    }

    private nonisolated static func matchCount(of pattern: String, in text: String) -> Int {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return 0 }
        return regex.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }
}
