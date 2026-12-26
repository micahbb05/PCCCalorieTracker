import Foundation
import StoreKit

struct AITextMealAnalysisResult: Decodable {
    struct Item: Decodable, Identifiable {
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
        let sourceType: String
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

    let items: [Item]
    let rawJson: String?
    var previewId: String? = nil
    /// Set on estimates made on this iPhone.
    var estimatedHere: Bool? = nil
}

extension AITextMealAnalysisResult.Item {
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

final class AITextMealService {
    private let backendBaseURL: URL
    private let session: URLSession

    init(backendBaseURL: URL? = nil, session: URLSession = .shared) {
        self.backendBaseURL = backendBaseURL ?? URL(string: "https://us-central1-calorie-tracker-364e3.cloudfunctions.net")!
        self.session = session
    }

    private func addAppleProof(to request: inout URLRequest) async throws {
        #if DEBUG
        if ProcessInfo.processInfo.environment["AI_PLAN"] != nil { return }
        #endif
        let transaction = try await AppTransaction.shared
        _ = try transaction.payloadValue
        request.setValue(transaction.jwsRepresentation, forHTTPHeaderField: "X-Apple-App-Transaction")
    }

    func confirmDescription(_ id: String) async throws {
        var request = URLRequest(url: backendBaseURL.appendingPathComponent("aiDescribeLogged"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        try await BackendRequestAuth.applyHeaders(to: &request)
        try await addAppleProof(to: &request)
        request.httpBody = try JSONSerialization.data(withJSONObject: ["previewId": id])
        let (_, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw AITextMealError.apiError("Could not update remaining AI tries.")
        }
    }

    func analyze(
        mealText: String,
        portionMeasurementPreference: AIPortionMeasurementPreference = .preferWeight,
        describePreview: Bool = false
    ) async throws -> AITextMealAnalysisResult {
        let trimmedText = mealText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            throw AITextMealError.apiError("Enter what you ate.")
        }

        let url = backendBaseURL.appendingPathComponent("analyzeFoodText")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        try await BackendRequestAuth.applyHeaders(to: &request)
        if describePreview { try await addAppleProof(to: &request) }
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "describePreview": describePreview,
            "mealText": trimmedText,
            "portionMeasurementPreference": portionMeasurementPreference.rawValue
        ])

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AITextMealError.apiError("Invalid response")
        }

        if (200...299).contains(http.statusCode) {
            let decoded = try JSONDecoder().decode(AITextMealAnalysisResult.self, from: data)
            return decoded
        }

        if let errJson = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let message = errJson["error"] as? String,
           !message.isEmpty {
            throw AITextMealError.apiError(message)
        }

        throw AITextMealError.httpError(http.statusCode)
    }
}

struct AITextMealError: LocalizedError {
    let message: String

    static func apiError(_ message: String) -> AITextMealError {
        AITextMealError(message: message)
    }

    static func httpError(_ code: Int) -> AITextMealError {
        AITextMealError(message: "HTTP \(code)")
    }

    var errorDescription: String? { message }
}
