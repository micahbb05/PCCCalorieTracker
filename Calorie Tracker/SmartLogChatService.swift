import Foundation
import UIKit
import UniformTypeIdentifiers
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

struct SmartLogChatMessage: Identifiable, Codable, Equatable {
    enum Role: String, Codable {
        case user
        case assistant
    }

    let id: UUID
    let role: Role
    let text: String
    let imageCount: Int
    let createdAt: Date

    init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        imageCount: Int = 0,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.imageCount = imageCount
        self.createdAt = createdAt
    }
}

struct SmartLogChatDraftItem: Codable, Equatable, Identifiable {
    enum SourceType: String, Codable {
        case real
        case web
        case usda
        case quickAdd = "quick_add"
        case recentLog = "recent_log"
        case nutritionLabel = "nutrition_label"
        case visibleMacros = "visible_macros"
        case photoEstimate = "photo_estimate"
        case textEstimate = "text_estimate"
        case aiEstimate = "ai_estimate"
        case estimated

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let rawValue = try container.decode(String.self).lowercased()
            self = SourceType(rawValue: rawValue) ?? (rawValue == "real" ? .real : .estimated)
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }

        var menuCalorieSource: MenuItem.CalorieSource {
            switch self {
            case .real, .web:
                return .web
            case .usda:
                return .usda
            case .quickAdd:
                return .quickAdd
            case .recentLog:
                return .recentLog
            case .nutritionLabel:
                return .nutritionLabel
            case .visibleMacros:
                return .visibleMacros
            case .photoEstimate:
                return .photoEstimate
            case .textEstimate:
                return .textEstimate
            case .aiEstimate, .estimated:
                return .aiEstimate
            }
        }
    }

    let id = UUID()
    let name: String
    let brand: String?
    let servingAmount: Double
    let servingUnit: String
    let servingItemsCount: Double?
    let estimatedServings: Double
    let estimatedItemCount: Double?
    let calories: Int
    let protein: Int
    let sourceType: SourceType
    let nutrients: [String: Int]

    enum CodingKeys: String, CodingKey {
        case name
        case brand
        case servingAmount
        case servingUnit
        case servingItemsCount
        case estimatedServings
        case estimatedItemCount
        case calories
        case protein
        case sourceType
        case nutrients
    }
}

struct SmartLogChatAnalysisResult: Codable, Equatable {
    let responseText: String
    let items: [SmartLogChatDraftItem]
    let rawJson: String?
}

private enum SmartLogInputRoute: String {
    case visibleMacros = "visible_macros"
    case nutritionLabel = "nutrition_label"
    case brandItem = "brand_item"
    case restaurantMenuItem = "restaurant_menu_item"
    case servedMeal = "served_meal"
    case textMeal = "text_meal"
    case mixed = "mixed"
    case unknown = "unknown"

    var userFacingName: String {
        switch self {
        case .visibleMacros: return "visible macros"
        case .nutritionLabel: return "nutrition label"
        case .brandItem: return "branded item"
        case .restaurantMenuItem: return "menu item"
        case .servedMeal: return "served meal"
        case .textMeal: return "meal text"
        case .mixed: return "mixed input"
        case .unknown: return "food input"
        }
    }
}

private struct SmartLogImageObservation {
    let index: Int
    let labels: [String]
    let recognizedText: String
    let barcodes: [String]

    var promptLine: String {
        var parts: [String] = []
        if !barcodes.isEmpty {
            parts.append("barcodes: \(barcodes.joined(separator: ", "))")
        }
        if !labels.isEmpty {
            parts.append("labels: \(labels.joined(separator: ", "))")
        }
        if !recognizedText.isEmpty {
            parts.append("visible text: \(recognizedText)")
        }
        if parts.isEmpty {
            parts.append("no reliable local labels, barcode, or text")
        }
        return "Image \(index + 1): \(parts.joined(separator: "; "))"
    }
}

private struct SmartLogEvidence {
    let route: SmartLogInputRoute
    let transcriptText: String
    let imageObservations: [SmartLogImageObservation]

    var recognizedText: String {
        imageObservations.map(\.recognizedText).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    var allText: String {
        [transcriptText, recognizedText]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    var promptSummary: String {
        let imageText = imageObservations.isEmpty
            ? "No images attached."
            : imageObservations.map(\.promptLine).joined(separator: "\n")
        return """
        Detected route: \(route.rawValue)
        Route meaning: \(route.userFacingName)

        Local image observations:
        \(imageText)
        """
    }
}

protocol SmartLogChatServicing {
    func send(
        transcript: [SmartLogChatMessage],
        attachments: [SmartLogChatUploadAttachment],
        portionMeasurementPreference: AIPortionMeasurementPreference
    ) async throws -> SmartLogChatAnalysisResult
}

struct SmartLogChatUploadAttachment: Equatable {
    let data: Data
    let mimeType: String

    init(data: Data, mimeType: String) {
        self.data = data
        self.mimeType = mimeType
    }
}

struct PreparedSmartLogAttachment: Sendable {
    let data: Data
    let mimeType: String
    let previewData: Data?
}

enum SmartLogAttachmentLoader {
    nonisolated static func preparedImageAttachment(from data: Data) async -> PreparedSmartLogAttachment? {
        await Task.detached(priority: .userInitiated) {
            preparedImageAttachmentSync(from: data)
        }.value
    }

    nonisolated static func preparedFileAttachment(from url: URL) async throws -> PreparedSmartLogAttachment? {
        try await Task.detached(priority: .userInitiated) {
            let canAccess = url.startAccessingSecurityScopedResource()
            defer {
                if canAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            let data = try Data(contentsOf: url)
            if isPDFFile(url) || GeminiSmartLogChatService.mimeType(for: data) == "application/pdf" {
                return PreparedSmartLogAttachment(data: data, mimeType: "application/pdf", previewData: nil)
            }
            return preparedImageAttachmentSync(from: data)
        }.value
    }

    nonisolated private static func preparedImageAttachmentSync(from data: Data) -> PreparedSmartLogAttachment? {
        guard let image = UIImage(data: data) else { return nil }
        let uploadImage = resizedImage(image, maxDimension: 1600)
        let uploadData = compressedJPEGData(from: uploadImage) ?? data
        let previewImage = resizedImage(image, maxDimension: 160)
        return PreparedSmartLogAttachment(
            data: uploadData,
            mimeType: GeminiSmartLogChatService.mimeType(for: uploadData),
            previewData: previewImage.jpegData(compressionQuality: 0.72)
        )
    }

    nonisolated private static func isPDFFile(_ url: URL) -> Bool {
        if let resourceValues = try? url.resourceValues(forKeys: [.contentTypeKey]),
           resourceValues.contentType?.conforms(to: .pdf) == true {
            return true
        }
        return url.pathExtension.localizedCaseInsensitiveCompare("pdf") == .orderedSame
    }

    nonisolated private static func resizedImage(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longestSide = max(size.width, size.height)
        guard longestSide > maxDimension else { return image }

        let scale = maxDimension / longestSide
        let targetSize = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    nonisolated private static func compressedJPEGData(from image: UIImage) -> Data? {
        for quality in [0.82, 0.72, 0.62, 0.52] {
            if let data = image.jpegData(compressionQuality: quality), data.count <= 1_200_000 {
                return data
            }
        }
        return image.jpegData(compressionQuality: 0.48)
    }
}

extension SmartLogChatServicing {
    func send(
        transcript: [SmartLogChatMessage],
        imageData: [Data]
    ) async throws -> SmartLogChatAnalysisResult {
        try await send(
            transcript: transcript,
            attachments: imageData.map { SmartLogChatUploadAttachment(data: $0, mimeType: GeminiSmartLogChatService.mimeType(for: $0)) },
            portionMeasurementPreference: .preferWeight
        )
    }
}

final class GeminiSmartLogChatService: SmartLogChatServicing {
    private let backendBaseURL: URL
    private let session: URLSession

    init(backendBaseURL: URL? = nil, session: URLSession = .shared) {
        self.backendBaseURL = backendBaseURL ?? URL(string: "https://us-central1-calorie-tracker-364e3.cloudfunctions.net")!
        self.session = session
    }

    func send(
        transcript: [SmartLogChatMessage],
        attachments: [SmartLogChatUploadAttachment],
        portionMeasurementPreference: AIPortionMeasurementPreference = .preferWeight
    ) async throws -> SmartLogChatAnalysisResult {
        let messages = transcript.map { message -> [String: Any] in
            [
                "role": message.role.rawValue,
                "text": message.text,
                "imageCount": message.imageCount
            ]
        }
        let uploadAttachments = attachments.map(Self.preparedUploadAttachment)
        let images = uploadAttachments.map { attachment -> [String: Any] in
            [
                "imageBase64": attachment.data.base64EncodedString(),
                "mimeType": attachment.mimeType
            ]
        }

        let url = backendBaseURL.appendingPathComponent("analyzeFoodChat")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        try await BackendRequestAuth.applyHeaders(to: &request)
        let payload: [String: Any] = [
            "messages": messages,
            "images": images,
            "portionMeasurementPreference": portionMeasurementPreference.rawValue
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let backgroundTaskID = await MainActor.run {
            UIApplication.shared.beginBackgroundTask(withName: "SmartLogChatAnalysis")
        }
        defer {
            if backgroundTaskID != .invalid {
                Task { @MainActor in
                    UIApplication.shared.endBackgroundTask(backgroundTaskID)
                }
            }
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AITextMealError.apiError("Invalid response")
        }

        if (200...299).contains(http.statusCode) {
            return try JSONDecoder().decode(SmartLogChatAnalysisResult.self, from: data)
        }

        if http.statusCode == 404 {
            return try await fallbackAnalyzeCurrentTurn(
                transcript: transcript,
                attachments: attachments,
                portionMeasurementPreference: portionMeasurementPreference
            )
        }

        if let errJson = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let message = errJson["error"] as? String,
           !message.isEmpty {
            throw AITextMealError.apiError(message)
        }

        throw AITextMealError.httpError(http.statusCode)
    }

    private func fallbackAnalyzeCurrentTurn(
        transcript: [SmartLogChatMessage],
        attachments: [SmartLogChatUploadAttachment],
        portionMeasurementPreference: AIPortionMeasurementPreference
    ) async throws -> SmartLogChatAnalysisResult {
        if let firstImage = attachments.first(where: { $0.mimeType.hasPrefix("image/") })?.data {
            let result = try await AIFoodPhotoService(backendBaseURL: backendBaseURL, session: session).analyze(
                imageData: firstImage,
                portionMeasurementPreference: portionMeasurementPreference
            )
            return SmartLogChatAnalysisResult(
                responseText: "I drafted foods from the photo. Follow-up refinements need the chat backend deployment.",
                items: result.items.map {
                    SmartLogChatDraftItem(
                        name: $0.name,
                        brand: nil,
                        servingAmount: $0.servingAmount,
                        servingUnit: $0.servingUnit,
                        servingItemsCount: $0.servingItemsCount,
                        estimatedServings: $0.estimatedServings,
                        estimatedItemCount: $0.estimatedItemCount,
                        calories: $0.calories,
                        protein: $0.protein,
                    sourceType: $0.sourceType == .real ? .web : .photoEstimate,
                        nutrients: $0.nutrients
                    )
                },
                rawJson: result.rawJson
            )
        }

        guard let latestUserText = transcript.last(where: { $0.role == .user })?.text,
              !latestUserText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AITextMealError.apiError("Enter a message or attach a photo.")
        }

        let result = try await AITextMealService(backendBaseURL: backendBaseURL, session: session).analyze(
            mealText: latestUserText,
            portionMeasurementPreference: portionMeasurementPreference
        )
        return SmartLogChatAnalysisResult(
            responseText: "I drafted foods from your message. Follow-up refinements need the chat backend deployment.",
            items: result.items.map {
                SmartLogChatDraftItem(
                    name: $0.name,
                    brand: $0.brand,
                    servingAmount: $0.servingAmount,
                    servingUnit: $0.servingUnit,
                    servingItemsCount: $0.servingItemsCount,
                    estimatedServings: $0.estimatedServings,
                    estimatedItemCount: $0.estimatedItemCount,
                    calories: $0.calories,
                    protein: $0.protein,
                    sourceType: SmartLogChatDraftItem.SourceType(rawValue: $0.sourceType.lowercased())
                        ?? ($0.sourceType.lowercased() == "real" ? .web : .textEstimate),
                    nutrients: $0.nutrients
                )
            },
            rawJson: result.rawJson
        )
    }

    nonisolated static func mimeType(for data: Data) -> String {
        if data.count >= 4,
           data[0] == 0x25,
           data[1] == 0x50,
           data[2] == 0x44,
           data[3] == 0x46 {
            return "application/pdf"
        }
        if data.count >= 8,
           data[0] == 0x89,
           data[1] == 0x50,
           data[2] == 0x4E,
           data[3] == 0x47 {
            return "image/png"
        }
        return "image/jpeg"
    }

    private static func preparedUploadAttachment(_ attachment: SmartLogChatUploadAttachment) -> SmartLogChatUploadAttachment {
        guard attachment.mimeType.hasPrefix("image/") else {
            return attachment
        }
        return SmartLogChatUploadAttachment(
            data: preparedUploadImageData(attachment.data),
            mimeType: attachment.mimeType
        )
    }

    private static func preparedUploadImageData(_ data: Data) -> Data {
        let targetMaxBytes = 900_000
        let maxDimension: CGFloat = 1600
        guard data.count > targetMaxBytes,
              let image = UIImage(data: data)
        else {
            return data
        }

        let size = image.size
        let longestSide = max(size.width, size.height)
        let scale = longestSide > maxDimension ? maxDimension / longestSide : 1
        let targetSize = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))

        let resized: UIImage
        if scale < 1 {
            let renderer = UIGraphicsImageRenderer(size: targetSize)
            resized = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: targetSize))
            }
        } else {
            resized = image
        }

        for quality in [0.78, 0.68, 0.58, 0.48] {
            if let compressed = resized.jpegData(compressionQuality: quality),
               compressed.count < data.count {
                if compressed.count <= targetMaxBytes || quality == 0.48 {
                    return compressed
                }
            }
        }

        return resized.jpegData(compressionQuality: 0.62) ?? data
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
private struct SmartLogQuickAddSearchTool: Tool {
    let name = "searchSavedFoods"
    let description = "Searches the user's saved Quick Add foods. Use this before estimating nutrition for foods the user may commonly log."
    let context: CalorieChatContext?

    @Generable
    struct Arguments {
        @Guide(description: "Food search text, such as greek yogurt, chicken sandwich, or protein bar.")
        var query: String

        @Guide(description: "Maximum number of saved foods to return.")
        var limit: Int
    }

    func call(arguments: Arguments) async throws -> String {
        guard let context else {
            return "No saved Quick Add context is available."
        }

        let normalizedQuery = FoodResolutionService.normalized(arguments.query)
        let queryTokens = Set(normalizedQuery.split(separator: " ").map(String.init))
        let limit = max(1, min(arguments.limit, 12))
        let matches = context.quickAddFoods
            .map { food -> (food: CalorieChatContext.QuickAddSnapshot, score: Int) in
                let normalizedName = FoodResolutionService.normalized(food.name)
                let nameTokens = Set(normalizedName.split(separator: " ").map(String.init))
                let overlap = queryTokens.intersection(nameTokens).count
                let containment = normalizedName.contains(normalizedQuery) ? 4 : 0
                return (food, overlap + containment)
            }
            .filter { $0.score > 0 || normalizedQuery.isEmpty }
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return $0.food.lastUsedAt > $1.food.lastUsedAt
            }
            .prefix(limit)

        guard !matches.isEmpty else {
            return "No saved Quick Add foods matched \(arguments.query)."
        }

        return matches.map { match in
            let food = match.food
            return SmartLogNutritionFormatter.line(
                name: food.name,
                brand: nil,
                calories: food.calories,
                nutrientValues: food.nutrientValues,
                servingAmount: food.servingAmount,
                servingUnit: food.servingUnit,
                source: "quick_add"
            )
        }.joined(separator: "\n")
    }
}

@available(iOS 26.0, *)
private struct SmartLogRecentFoodSearchTool: Tool {
    let name = "searchRecentLoggedFoods"
    let description = "Searches recently logged foods by name. Use this when the user refers to something they logged before or asks for a repeat."
    let context: CalorieChatContext?

    @Generable
    struct Arguments {
        @Guide(description: "Food search text.")
        var query: String

        @Guide(description: "Recent day count to search, such as 14, 30, or 90.")
        var recentDays: Int

        @Guide(description: "Maximum number of logged foods to return.")
        var limit: Int
    }

    func call(arguments: Arguments) async throws -> String {
        guard let context else {
            return "No recent food log context is available."
        }

        let engine = CalorieLogQueryEngine(context: context)
        return engine.searchFoods(
            query: arguments.query,
            startDay: nil,
            endDay: nil,
            recentDays: max(1, min(arguments.recentDays, 180)),
            limit: max(1, min(arguments.limit, 20))
        )
    }
}

@available(iOS 26.0, *)
private struct SmartLogUSDANutritionSearchTool: Tool {
    let name = "searchUSDANutrition"
    let description = "Searches USDA FoodData Central through the app backend for web-sourced nutrition facts. Use this before inventing nutrition for generic foods."
    let service = USDAFoodService()

    @Generable
    struct Arguments {
        @Guide(description: "Food search text, such as banana, grilled chicken breast, or cooked white rice.")
        var query: String

        @Guide(description: "Maximum number of nutrition results to return.")
        var limit: Int
    }

    func call(arguments: Arguments) async throws -> String {
        do {
            let results = try await service.searchFoods(query: arguments.query)
            return results
                .prefix(max(1, min(arguments.limit, 8)))
                .map {
                    SmartLogNutritionFormatter.line(
                        name: $0.name,
                        brand: $0.brand,
                        calories: $0.calories,
                        nutrientValues: $0.nutrientValues,
                        servingAmount: $0.servingAmount,
                        servingUnit: $0.servingUnit,
                        source: "usda"
                    )
                }
                .joined(separator: "\n")
        } catch {
            return "USDA nutrition search failed for \(arguments.query): \(error.localizedDescription)"
        }
    }
}

private enum SmartLogNutritionFormatter {
    static func line(
        name: String,
        brand: String?,
        calories: Int,
        nutrientValues: [String: Int],
        servingAmount: Double,
        servingUnit: String,
        source: String
    ) -> String {
        let nutrients = nutrientValues
            .sorted { $0.key < $1.key }
            .prefix(10)
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ", ")
        let brandText = brand.map { " brand=\($0)" } ?? ""
        return "- source=\(source)\(brandText) name=\(name) serving=\(format(servingAmount)) \(servingUnit) calories=\(calories)\(nutrients.isEmpty ? "" : " nutrients={\(nutrients)}")"
    }

    private static func format(_ value: Double) -> String {
        if abs(value.rounded() - value) < 0.01 {
            return "\(Int(value.rounded()))"
        }
        return String(format: "%.1f", value)
    }
}

@available(iOS 26.0, *)
@Generable(description: "A food draft created from a chat message and optional local image observations.")
private struct FoundationSmartLogChatDraftGeneration {
    @Generable(description: "A food item to review before logging.")
    struct Item {
        @Guide(description: "Food name.")
        var name: String

        @Guide(description: "Brand name if known, otherwise empty.")
        var brand: String

        @Guide(description: "Numeric serving amount for the nutrition basis.")
        var servingAmount: Double

        @Guide(description: "Short serving unit, such as g, oz, cup, slice, sandwich, taco, nuggets.")
        var servingUnit: String

        @Guide(description: "Edible units in one nutrition serving for count-based foods. Use nil otherwise.")
        var servingItemsCount: Double?

        @Guide(description: "Estimated consumed servings relative to the nutrition basis.")
        var estimatedServings: Double

        @Guide(description: "Estimated edible units consumed for count-based foods. Use nil otherwise.")
        var estimatedItemCount: Double?

        @Guide(description: "Calories for one nutrition serving.")
        var calories: Int

        @Guide(description: "Protein grams for one nutrition serving.")
        var protein: Int

        @Guide(description: "Use one of: quick_add, recent_log, usda, web, nutrition_label, visible_macros, photo_estimate, text_estimate, ai_estimate, estimated. Use exact source labels when a tool or visible label supplied nutrition; use estimate labels when nutrition or portion was inferred.")
        var sourceType: String

        @Guide(description: "Carbohydrate grams for one nutrition serving, or nil when unknown.")
        var carbs: Int?

        @Guide(description: "Fat grams for one nutrition serving, or nil when unknown.")
        var fat: Int?

        @Guide(description: "Sodium milligrams for one nutrition serving, or nil when unknown.")
        var sodium: Int?

        @Guide(description: "Fiber grams for one nutrition serving, or nil when unknown.")
        var fiber: Int?

        @Guide(description: "Sugar grams for one nutrition serving, or nil when unknown.")
        var sugar: Int?
    }

    @Guide(description: "Concise assistant response shown to the user.")
    var responseText: String

    @Guide(description: "Foods the user can review and log.")
    var items: [Item]
}
#endif

final class FoundationSmartLogChatService: SmartLogChatServicing {
    private let context: CalorieChatContext?

    init(context: CalorieChatContext? = nil) {
        self.context = context?.promptReadyCopy()
    }

    func send(
        transcript: [SmartLogChatMessage],
        attachments: [SmartLogChatUploadAttachment],
        portionMeasurementPreference: AIPortionMeasurementPreference = .preferWeight
    ) async throws -> SmartLogChatAnalysisResult {
        guard FoundationModelAvailability.current(for: .chat).isAvailable else {
            throw AITextMealError.apiError(FoundationModelAvailability.current(for: .chat).reason)
        }

        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else {
            throw AITextMealError.apiError("Local Smart Log Chat requires iOS 26 or later.")
        }

        let transcriptText = transcript.map { message in
            "\(message.role.rawValue): \(message.text)"
        }.joined(separator: "\n")
        let imageData = attachments
            .filter { $0.mimeType.hasPrefix("image/") }
            .map(\.data)
        let observations = await Self.observeImagesLocally(imageData)
        let route = await Self.classifyRoute(transcriptText: transcriptText, observations: observations)
        let evidence = SmartLogEvidence(route: route, transcriptText: transcriptText, imageObservations: observations)

        if route == .nutritionLabel || route == .visibleMacros,
           let labelResult = Self.parseVisibleMacroDraft(
            from: evidence.allText,
            route: route,
            portionMeasurementPreference: portionMeasurementPreference
           ) {
            return labelResult
        }

        let overview = context.map { CalorieLogQueryEngine(context: $0).overview() } ?? "No saved calorie log context is available."
        let session = LanguageModelSession(
            tools: [
                SmartLogQuickAddSearchTool(context: context),
                SmartLogRecentFoodSearchTool(context: context),
                SmartLogUSDANutritionSearchTool()
            ],
            instructions: """
        You create calorie tracker draft entries from chat context and local image observations.
        Work in phases: respect the detected route, use tools appropriate to that route, then return one reviewable draft.
        Route meanings:
        - visible_macros or nutrition_label: translate readable calories/macros/nutrients only. Do not infer hidden values.
        - brand_item: prioritize exact barcode/saved/recent/USDA/web-backed nutrition. Estimate only if exact truth is unavailable.
        - restaurant_menu_item: prioritize exact restaurant/menu nutrition. Estimate from components only if exact truth is unavailable.
        - served_meal: identify distinct foods, estimate portions first, then ground each portion in real nutrition knowledge or USDA tools.
        - text_meal: parse the text, use saved/recent foods first, then USDA, then estimate.
        Maintain the current draft across turns. Treat follow-up messages as corrections to the draft unless the user clearly adds a new meal.
        Use explicit user text and visible macro/OCR text over image guesses. If food imagery and readable macros conflict, prefer the readable macros.
        Return only foods the user appears to be trying to log. Ask for missing context in responseText when no food can be drafted.
        Before estimating nutrition, use searchSavedFoods and searchRecentLoggedFoods for likely repeat foods. Use searchUSDANutrition for generic foods when an internet connection is available.
        Prefer exact saved/recent/USDA nutrition over model estimates. Use sourceType quick_add for searchSavedFoods results, recent_log for searchRecentLoggedFoods results, usda for searchUSDANutrition results, nutrition_label or visible_macros for readable label/macro text, and ai_estimate/photo_estimate/text_estimate when nutrition or portion is inferred.
        Use practical serving units and realistic nutrition estimates when exact values are not available after tool lookup.
        For count foods, use edible count units and include estimated item count.
        Include as many known nutrients as the selected tool result provides. Do not invent precision for unknown nutrients.
        Keep the assistant response brief and mention uncertainty when the draft depends on image labels, visual portion estimates, or generic nutrition.
        Portion unit preference: \(portionMeasurementPreference.promptInstruction)
        This is a draft for user confirmation, not medical advice.
        """
        )

        let response = try await session.respond(to: """
        Conversation:
        \(transcriptText)

        Routed evidence:
        \(evidence.promptSummary)

        Local data overview:
        \(overview)
        """, generating: FoundationSmartLogChatDraftGeneration.self)

        let content = response.content
        return SmartLogChatAnalysisResult(
            responseText: content.responseText,
            items: content.items.map {
                var nutrients: [String: Int] = [:]
                if $0.calories > 0 { nutrients["calories"] = $0.calories }
                if $0.protein > 0 { nutrients["g_protein"] = $0.protein }
                if let carbs = $0.carbs, carbs > 0 { nutrients["g_carbs"] = carbs }
                if let fat = $0.fat, fat > 0 { nutrients["g_fat"] = fat }
                if let sodium = $0.sodium, sodium > 0 { nutrients["mg_sodium"] = sodium }
                if let fiber = $0.fiber, fiber > 0 { nutrients["g_fiber"] = fiber }
                if let sugar = $0.sugar, sugar > 0 { nutrients["g_sugar"] = sugar }
                return SmartLogChatDraftItem(
                    name: $0.name,
                    brand: $0.brand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0.brand,
                    servingAmount: max($0.servingAmount, 0.01),
                    servingUnit: $0.servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "serving" : $0.servingUnit,
                    servingItemsCount: $0.servingItemsCount,
                    estimatedServings: max($0.estimatedServings, 0.01),
                    estimatedItemCount: $0.estimatedItemCount,
                    calories: max($0.calories, 0),
                    protein: max($0.protein, 0),
                    sourceType: SmartLogChatDraftItem.SourceType(rawValue: $0.sourceType.lowercased()) ?? .estimated,
                    nutrients: nutrients
                )
            },
            rawJson: nil
        )
        #else
        throw AITextMealError.apiError("Local Smart Log Chat is not enabled in this build.")
        #endif
    }

    private static func classifyRoute(
        transcriptText: String,
        observations: [SmartLogImageObservation]
    ) async -> SmartLogInputRoute {
        let evidenceText = ([transcriptText] + observations.map(\.recognizedText))
            .joined(separator: "\n")
            .lowercased()
        let labelHints = observations.flatMap(\.labels).joined(separator: " ").lowercased()
        let hasImage = !observations.isEmpty
        let hasBarcode = observations.contains { !$0.barcodes.isEmpty }
        let hasMacroText = containsMacroText(evidenceText)
        let hasNutritionLabelText = evidenceText.contains("nutrition facts")
            || evidenceText.contains("supplement facts")
            || evidenceText.contains("serving size")
            || evidenceText.contains("amount per serving")

        if hasNutritionLabelText && hasMacroText { return .nutritionLabel }
        if hasMacroText { return .visibleMacros }
        if hasBarcode { return .brandItem }
        if looksLikeRestaurantOrMenu(evidenceText) { return .restaurantMenuItem }
        if hasImage && looksLikePackaging(evidenceText) { return .brandItem }
        if hasImage && (labelHints.contains("food") || labelHints.contains("dish") || labelHints.contains("meal") || labelHints.contains("plate")) {
            return .servedMeal
        }
        if hasImage { return .servedMeal }
        if !transcriptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .textMeal }
        return .unknown
    }

    private static func parseVisibleMacroDraft(
        from text: String,
        route: SmartLogInputRoute,
        portionMeasurementPreference: AIPortionMeasurementPreference
    ) -> SmartLogChatAnalysisResult? {
        let normalized = text.replacingOccurrences(of: "\n", with: " ")
        let calories = firstInt(in: normalized, patterns: [
            #"(?i)\bcalories\s*(?:from\s+fat\s*)?[:\-]?\s*(\d{1,4})\b"#,
            #"(?i)\b(\d{1,4})\s*(?:cal|cals|calories|kcal)\b"#
        ])
        let protein = firstInt(in: normalized, patterns: [#"(?i)\bprotein\s*[:\-]?\s*(\d{1,3})\s*g\b"#])
        let carbs = firstInt(in: normalized, patterns: [
            #"(?i)\btotal\s+carbohydrate\s*[:\-]?\s*(\d{1,3})\s*g\b"#,
            #"(?i)\bcarbs?\s*[:\-]?\s*(\d{1,3})\s*g\b"#
        ])
        let fat = firstInt(in: normalized, patterns: [
            #"(?i)\btotal\s+fat\s*[:\-]?\s*(\d{1,3})\s*g\b"#,
            #"(?i)\bfat\s*[:\-]?\s*(\d{1,3})\s*g\b"#
        ])

        guard calories != nil || protein != nil || carbs != nil || fat != nil else {
            return nil
        }

        let serving = parsedServing(from: normalized, portionMeasurementPreference: portionMeasurementPreference)
        let consumedServings = parsedConsumedServings(from: normalized) ?? 1
        var nutrients: [String: Int] = [:]
        if let calories { nutrients["calories"] = calories }
        if let protein { nutrients["g_protein"] = protein }
        if let carbs { nutrients["g_carbs"] = carbs }
        if let fat { nutrients["g_fat"] = fat }
        if let sodium = firstInt(in: normalized, patterns: [#"(?i)\bsodium\s*[:\-]?\s*(\d{1,5})\s*mg\b"#]) {
            nutrients["mg_sodium"] = sodium
        }
        if let fiber = firstInt(in: normalized, patterns: [#"(?i)\b(?:dietary\s+)?fiber\s*[:\-]?\s*(\d{1,3})\s*g\b"#]) {
            nutrients["g_fiber"] = fiber
        }
        if let sugar = firstInt(in: normalized, patterns: [#"(?i)\b(?:total\s+)?sugars?\s*[:\-]?\s*(\d{1,3})\s*g\b"#]) {
            nutrients["g_sugar"] = sugar
        }

        let item = SmartLogChatDraftItem(
            name: inferredVisibleMacroName(from: normalized) ?? (route == .nutritionLabel ? "Nutrition Facts Scan" : "Listed Macros"),
            brand: nil,
            servingAmount: serving.amount,
            servingUnit: serving.unit,
            servingItemsCount: nil,
            estimatedServings: consumedServings,
            estimatedItemCount: nil,
            calories: calories ?? 0,
            protein: protein ?? 0,
            sourceType: route == .nutritionLabel ? .nutritionLabel : .visibleMacros,
            nutrients: nutrients
        )
        return SmartLogChatAnalysisResult(
            responseText: route == .nutritionLabel
                ? "I read the visible nutrition label and drafted only the values I could identify."
                : "I used the listed macros as the source of truth and did not estimate missing values.",
            items: [item],
            rawJson: nil
        )
    }

    private static func containsMacroText(_ text: String) -> Bool {
        text.range(of: #"(?i)\b(calories|kcal|protein|carbs?|carbohydrate|total fat|macros?)\b"#, options: .regularExpression) != nil
    }

    private static func inferredVisibleMacroName(from text: String) -> String? {
        let patterns = [
            #"(?i)\b(?:for|ate|had|log|logging)\s+([A-Za-z][A-Za-z0-9 '&\-]{2,48}?)(?:\s+(?:with|at|is|has|calories|protein|carbs|fat)|[.,;:]|$)"#,
            #"(?i)\b(?:item|food|product|meal)\s*[:\-]\s*([A-Za-z][A-Za-z0-9 '&\-]{2,48})(?:[.,;:]|$)"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  match.numberOfRanges >= 2,
                  let range = Range(match.range(at: 1), in: text)
            else { continue }
            let name = String(text[range])
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: #"(?i)\s+(?:calories|protein|carbs|fat).*$"#, with: "", options: .regularExpression)
            if name.count >= 3 {
                return name.capitalized
            }
        }
        return nil
    }

    private static func looksLikeRestaurantOrMenu(_ text: String) -> Bool {
        text.range(of: #"(?i)\b(menu|restaurant|combo|entree|side|sandwich|bowl|burger|fries|chick-fil-a|mcdonald|taco bell|chipotle|wendy|starbucks|subway)\b"#, options: .regularExpression) != nil
            && (text.contains("$") || text.contains("menu") || text.contains("restaurant"))
    }

    private static func looksLikePackaging(_ text: String) -> Bool {
        text.range(of: #"(?i)\b(net wt|barcode|ingredients|distributed by|manufactured by|protein bar|fl oz|oz\.)\b"#, options: .regularExpression) != nil
    }

    private static func parsedServing(
        from text: String,
        portionMeasurementPreference: AIPortionMeasurementPreference
    ) -> (amount: Double, unit: String) {
        if portionMeasurementPreference == .preferWeight,
           let weight = firstServingMatch(
            in: text,
            units: "g|gram|grams|oz|ounce|ounces"
           ) {
            return weight
        }

        let patterns = [
            #"(?i)\bserving size\s*(?:about\s*)?(\d+(?:\.\d+)?|\d+/\d+)\s*(g|gram|grams|oz|ounce|ounces|cup|cups|tbsp|tablespoon|tablespoons|tsp|teaspoon|teaspoons|piece|pieces|bar|container|packet|scoop|slice|slices)\b"#,
            #"(?i)\bper\s+(\d+(?:\.\d+)?|\d+/\d+)\s*(g|gram|grams|oz|ounce|ounces|cup|cups|tbsp|tablespoon|tablespoons|tsp|teaspoon|teaspoons|piece|pieces|bar|container|packet|scoop|slice|slices)\b"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  match.numberOfRanges >= 3,
                  let amountRange = Range(match.range(at: 1), in: text),
                  let unitRange = Range(match.range(at: 2), in: text),
                  let amount = numberLike(String(text[amountRange]))
            else { continue }
            return (max(amount, 0.01), normalizedUnit(String(text[unitRange])))
        }
        return (1, "serving")
    }

    private static func firstServingMatch(
        in text: String,
        units: String
    ) -> (amount: Double, unit: String)? {
        let patterns = [
            "(?i)\\bserving size\\b[^\\n.;:]*?(\\d+(?:\\.\\d+)?|\\d+/\\d+)\\s*(\(units))\\b",
            "(?i)\\bper\\b[^\\n.;:]*?(\\d+(?:\\.\\d+)?|\\d+/\\d+)\\s*(\(units))\\b",
            "(?i)\\((\\d+(?:\\.\\d+)?|\\d+/\\d+)\\s*(\(units))\\)"
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  match.numberOfRanges >= 3,
                  let amountRange = Range(match.range(at: 1), in: text),
                  let unitRange = Range(match.range(at: 2), in: text),
                  let amount = numberLike(String(text[amountRange]))
            else { continue }
            return (max(amount, 0.01), normalizedUnit(String(text[unitRange])))
        }
        return nil
    }

    private static func parsedConsumedServings(from text: String) -> Double? {
        let patterns = [
            #"(?i)\b(?:ate|had|consumed|logged?)\s*(\d+(?:\.\d+)?|\d+/\d+)\s*servings?\b"#,
            #"(?i)\b(\d+(?:\.\d+)?|\d+/\d+)\s*servings?\s*(?:eaten|consumed)?\b"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  match.numberOfRanges >= 2,
                  let range = Range(match.range(at: 1), in: text),
                  let value = numberLike(String(text[range]))
            else { continue }
            return max(value, 0.01)
        }
        return nil
    }

    private static func firstInt(in text: String, patterns: [String]) -> Int? {
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  match.numberOfRanges >= 2,
                  let range = Range(match.range(at: 1), in: text),
                  let value = Double(String(text[range]))
            else { continue }
            return max(Int(value.rounded()), 0)
        }
        return nil
    }

    private static func numberLike(_ value: String) -> Double? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("/") {
            let parts = trimmed.split(separator: "/")
            guard parts.count == 2,
                  let numerator = Double(parts[0]),
                  let denominator = Double(parts[1]),
                  denominator != 0
            else { return nil }
            return numerator / denominator
        }
        return Double(trimmed)
    }

    private static func normalizedUnit(_ unit: String) -> String {
        let normalized = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "gram", "grams": return "g"
        case "ounce", "ounces": return "oz"
        case "cups": return "cup"
        case "tablespoon", "tablespoons": return "tbsp"
        case "teaspoon", "teaspoons": return "tsp"
        case "pieces": return "piece"
        case "slices": return "slice"
        default: return normalized.isEmpty ? "serving" : normalized
        }
    }

    private static func describeImagesLocally(_ imageData: [Data]) async -> String {
        guard !imageData.isEmpty else { return "" }

        var descriptions: [String] = []
        for (index, data) in imageData.prefix(4).enumerated() {
            guard let image = UIImage(data: data), let cgImage = image.cgImage else {
                continue
            }

            var parts: [String] = []
            if let labels = classifyImage(cgImage), !labels.isEmpty {
                parts.append("labels: \(labels.joined(separator: ", "))")
            }
            if let text = recognizeText(cgImage), !text.isEmpty {
                parts.append("visible text: \(text)")
            }
            if parts.isEmpty {
                parts.append("no reliable local labels or text")
            }
            descriptions.append("Image \(index + 1): \(parts.joined(separator: "; "))")
        }
        return descriptions.joined(separator: "\n")
    }

    private static func observeImagesLocally(_ imageData: [Data]) async -> [SmartLogImageObservation] {
        imageData.prefix(4).enumerated().compactMap { index, data in
            guard let image = UIImage(data: data), let cgImage = image.cgImage else {
                return nil
            }
            return SmartLogImageObservation(
                index: index,
                labels: classifyImage(cgImage) ?? [],
                recognizedText: recognizeText(cgImage) ?? "",
                barcodes: detectBarcodes(cgImage)
            )
        }
    }

    private static func classifyImage(_ cgImage: CGImage) -> [String]? {
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage)
        do {
            try handler.perform([request])
            return request.results?
                .filter { $0.confidence >= 0.12 }
                .prefix(8)
                .map { "\($0.identifier) (\(Int($0.confidence * 100))%)" }
        } catch {
            return nil
        }
    }

    private static func recognizeText(_ cgImage: CGImage) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let handler = VNImageRequestHandler(cgImage: cgImage)
        do {
            try handler.perform([request])
            return request.results?
                .compactMap { $0.topCandidates(1).first?.string }
                .prefix(12)
                .joined(separator: " ")
        } catch {
            return nil
        }
    }

    private static func detectBarcodes(_ cgImage: CGImage) -> [String] {
        let request = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage)
        do {
            try handler.perform([request])
            return request.results?
                .compactMap(\.payloadStringValue)
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? []
        } catch {
            return []
        }
    }
}
