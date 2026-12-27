import Foundation
import UIKit

struct AIFoodPhotoAnalysisResult: Decodable {
    enum SourceType: String, Decodable {
        case real
        case estimated
    }

    enum Mode: String, Decodable {
        case foodPhoto = "food_photo"
        case nutritionLabel = "nutrition_label"
        /// Only sent to requests that accept recipes.
        case recipe
    }

    struct Item: Decodable, Identifiable {
        let id = UUID()
        let name: String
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

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decode(String.self, forKey: .name)
            servingAmount = try container.decode(Double.self, forKey: .servingAmount)
            servingUnit = try container.decode(String.self, forKey: .servingUnit)
            servingItemsCount = try container.decodeIfPresent(Double.self, forKey: .servingItemsCount)
            estimatedServings = try container.decode(Double.self, forKey: .estimatedServings)
            estimatedItemCount = try container.decodeIfPresent(Double.self, forKey: .estimatedItemCount)
            calories = try container.decode(Int.self, forKey: .calories)
            protein = try container.decode(Int.self, forKey: .protein)
            sourceType = try container.decodeIfPresent(SourceType.self, forKey: .sourceType) ?? .estimated
            nutrients = try container.decode([String: Int].self, forKey: .nutrients)
        }
    }

    let mode: Mode
    let items: [Item]
    let rawJson: String?
    /// The numbers were written in the image (e.g. an AI chat screenshot) rather than estimated from the food.
    /// Missing from older backend deployments.
    let macrosStated: Bool?
    /// The picture was of a recipe, so there are no foods to log.
    var recipe: ImportedRecipe?
    /// This iPhone copied the numbers from a label or a screenshot.
    var readHere: Bool?
    /// This iPhone estimated the food.
    var estimatedHere: Bool?

    var hasStatedMacros: Bool { macrosStated == true }
}

extension AIFoodPhotoAnalysisResult.Item {
    /// Totals for everything eaten; the item's own numbers are for one serving.
    var draftItem: AIJobDraft.Item {
        AIJobDraft.Item(
            name: name,
            amount: estimatedItemCount ?? servingAmount * estimatedServings,
            unit: servingUnit,
            calories: Int((Double(calories) * estimatedServings).rounded()),
            nutrients: nutrients.mapValues { Int((Double($0) * estimatedServings).rounded()) }
        )
    }
}

final class AIFoodPhotoService {
    private let backendBaseURL: URL
    private let session: URLSession

    init(backendBaseURL: URL? = nil, session: URLSession = .shared) {
        self.backendBaseURL = backendBaseURL ?? URL(string: "https://us-central1-calorie-tracker-364e3.cloudfunctions.net")!
        self.session = session
    }

    static let maxImagesPerRequest = 5

    func analyze(
        imageData: Data,
        portionMeasurementPreference: AIPortionMeasurementPreference = .preferWeight
    ) async throws -> AIFoodPhotoAnalysisResult {
        try await analyze(imagesData: [imageData], portionMeasurementPreference: portionMeasurementPreference)
    }

    /// Analyzes 1–5 images as a single meal / nutrition source.
    /// - Parameter acceptsRecipes: Whether the result can be a recipe instead of foods.
    func analyze(
        imagesData: [Data],
        portionMeasurementPreference: AIPortionMeasurementPreference = .preferWeight,
        acceptsRecipes: Bool = false
    ) async throws -> AIFoodPhotoAnalysisResult {
        let limited = Array(imagesData.prefix(Self.maxImagesPerRequest))
        guard !limited.isEmpty else {
            throw AIFoodPhotoError.apiError("No photos to analyze.")
        }
        if limited.count == 1, OnDeviceNutritionReader.isEnabled,
           let read = await OnDeviceNutritionReader.read(limited[0], prefersWeight: portionMeasurementPreference == .preferWeight),
           let result = try? JSONDecoder().decode(AIFoodPhotoAnalysisResult.self, from: read) {
            return result
        }

        guard await AIConsentQuestion.allows(.food) else {
            throw AIFoodPhotoError.apiError("This needs Google's AI, which isn't allowed yet.")
        }

        // Multiple images share one request body, so shrink each one to stay well under the upload limit.
        let prepared: [Data]
        if limited.count > 1 {
            prepared = await Task.detached(priority: .userInitiated) {
                limited.map { AIFoodPhotoUploadPreparer.preparedImageData($0) }
            }.value
        } else {
            prepared = limited
        }

        let url = backendBaseURL.appendingPathComponent("analyzeFoodPhoto")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        try await BackendRequestAuth.applyHeaders(to: &request, includeAppleProof: true)

        var body: [String: Any] = [
            "portionMeasurementPreference": portionMeasurementPreference.rawValue
        ]
        if acceptsRecipes { body["acceptsRecipes"] = true }
        if prepared.count == 1 {
            // Single-image shape stays compatible with older backend deployments.
            body["imageBase64"] = prepared[0].base64EncodedString()
            body["mimeType"] = AIFoodPhotoUploadPreparer.mimeType(for: prepared[0])
        } else {
            body["images"] = prepared.map {
                ["imageBase64": $0.base64EncodedString(), "mimeType": AIFoodPhotoUploadPreparer.mimeType(for: $0)]
            }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIFoodPhotoError.apiError("Invalid response")
        }

        if (200...299).contains(http.statusCode) {
            let decoded = try JSONDecoder().decode(AIFoodPhotoAnalysisResult.self, from: data)
            guard !decoded.items.isEmpty || decoded.recipe != nil else {
                throw AIFoodPhotoError.apiError("AI did not return any foods.")
            }
            return decoded
        }

        if let errJson = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let message = errJson["error"] as? String,
           !message.isEmpty {
            throw AIFoodPhotoError.apiError(message)
        }

        throw AIFoodPhotoError.httpError(http.statusCode)
    }
}

struct AIFoodPhotoError: LocalizedError {
    let message: String

    static func apiError(_ message: String) -> AIFoodPhotoError {
        AIFoodPhotoError(message: message)
    }

    static func httpError(_ code: Int) -> AIFoodPhotoError {
        AIFoodPhotoError(message: "HTTP \(code)")
    }

    var errorDescription: String? { message }
}

enum AIFoodPhotoUploadPreparer {
    nonisolated static func mimeType(for data: Data) -> String {
        data.count >= 8 && data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4E ? "image/png" : "image/jpeg"
    }

    /// Downscales to at most 1800px on the long edge and compresses under ~900 KB.
    nonisolated static func preparedImageData(_ data: Data) -> Data {
        guard let image = UIImage(data: data) else { return data }
        let maxDimension: CGFloat = 1800
        let longest = max(image.size.width, image.size.height)
        let resized: UIImage
        if longest > maxDimension {
            let scale = maxDimension / longest
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        } else {
            resized = image
        }
        for quality in [0.8, 0.7, 0.6, 0.5] as [CGFloat] {
            if let jpeg = resized.jpegData(compressionQuality: quality), jpeg.count <= 900_000 {
                return jpeg
            }
        }
        return resized.jpegData(compressionQuality: 0.4) ?? data
    }
}
