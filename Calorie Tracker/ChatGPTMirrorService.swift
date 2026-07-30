// Calorie Tracker 2026

import CryptoKit
import Foundation

struct ChatGPTMirrorIdentity: Codable, Equatable {
    let mirrorUserId: String
    let mirrorDeviceSecret: String

    static func loadOrCreate(
        userId: String,
        secret: String,
        defaults: UserDefaults = .standard
    ) -> ChatGPTMirrorIdentity {
        let resolvedUserId: String
        if !userId.isEmpty {
            resolvedUserId = userId
        } else if let stored = defaults.string(forKey: "chatGPTMirrorUserId"), !stored.isEmpty {
            resolvedUserId = stored
        } else {
            resolvedUserId = UUID().uuidString.replacingOccurrences(of: "-", with: "")
            defaults.set(resolvedUserId, forKey: "chatGPTMirrorUserId")
        }

        let resolvedSecret: String
        if !secret.isEmpty {
            resolvedSecret = secret
        } else if let stored = defaults.string(forKey: "chatGPTMirrorDeviceSecret"), !stored.isEmpty {
            resolvedSecret = stored
        } else {
            resolvedSecret = UUID().uuidString.replacingOccurrences(of: "-", with: "")
                + UUID().uuidString.replacingOccurrences(of: "-", with: "")
            defaults.set(resolvedSecret, forKey: "chatGPTMirrorDeviceSecret")
        }

        return ChatGPTMirrorIdentity(mirrorUserId: resolvedUserId, mirrorDeviceSecret: resolvedSecret)
    }
}

struct ChatGPTMirrorSyncSnapshot: Encodable {
    let generatedAt: Date
    let goals: CalorieChatContext.GoalSnapshot?
    let mealEntries: [MealEntry]
    let quickAddFoods: [QuickAddFood]
    let recipes: [Recipe]
    let weightLogs: [CalorieChatContext.WeightLog]
}

struct ChatGPTPairingCodeResponse: Decodable {
    let code: String
    let expiresAt: Date
}

struct ChatGPTPendingImportResponse: Decodable {
    let imports: [ChatGPTPendingImport]
}

struct ChatGPTPendingImport: Decodable, Identifiable {
    enum ImportType: String, Decodable {
        case mealEntry
        case quickAddFood
        case recipe
    }

    let id: String
    let type: ImportType
    let payload: Payload

    struct Payload: Decodable {
        let id: String
        let name: String?
        let calories: Int?
        let protein: Int?
        let nutrientValues: [String: Int]?
        let loggedCount: Int?
        let servingAmount: Double?
        let servingUnit: String?
        let mealGroup: MealGroup?
        let createdAt: Date?
        let lastUsedAt: Date?
        let ingredients: [RecipeIngredient]?
    }

    var mealEntry: MealEntry? {
        guard type == .mealEntry, let name = payload.name else { return nil }
        var nutrients = payload.nutrientValues ?? [:]
        if let protein = payload.protein, nutrients["g_protein"] == nil {
            nutrients["g_protein"] = protein
        }
        return MealEntry(
            id: payload.localUUID,
            name: name,
            calories: payload.calories ?? 0,
            nutrientValues: nutrients,
            loggedCount: payload.loggedCount,
            servingAmount: payload.servingAmount,
            servingUnit: payload.servingUnit,
            createdAt: payload.createdAt ?? Date(),
            mealGroup: payload.mealGroup ?? .snack
        )
    }

    var quickAddFood: QuickAddFood? {
        guard type == .quickAddFood, let name = payload.name else { return nil }
        return QuickAddFood(
            id: payload.localUUID,
            name: name,
            calories: payload.calories ?? 0,
            nutrientValues: payload.nutrientValues ?? [:],
            servingAmount: payload.servingAmount ?? 1,
            servingUnit: payload.servingUnit ?? "serving",
            createdAt: payload.createdAt ?? Date(),
            lastUsedAt: payload.lastUsedAt
        )
    }

    var recipe: Recipe? {
        guard type == .recipe, let name = payload.name else { return nil }
        return Recipe(
            id: payload.localUUID,
            name: name,
            ingredients: payload.ingredients ?? [],
            servingAmount: payload.servingAmount ?? 1,
            servingUnit: payload.servingUnit ?? "serving",
            createdAt: payload.createdAt ?? Date(),
            lastUsedAt: payload.lastUsedAt
        )
    }
}

private extension ChatGPTPendingImport.Payload {
    var localUUID: UUID {
        if let uuid = UUID(uuidString: id) {
            return uuid
        }
        let digest = SHA256.hash(data: Data(id.utf8))
        let bytes = Array(digest.prefix(16))
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}

enum ChatGPTMirrorServiceError: LocalizedError {
    case api(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .api(let message): return message
        case .invalidResponse: return "The ChatGPT mirror server returned an invalid response."
        }
    }
}

final class ChatGPTMirrorService {
    private let backendBaseURL: URL
    private let session: URLSession
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(backendBaseURL: URL? = nil, session: URLSession = .shared) {
        self.backendBaseURL = backendBaseURL ?? URL(string: "https://us-central1-calorie-tracker-364e3.cloudfunctions.net")!
        self.session = session
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = Self.fractionalISO8601.date(from: text) ?? Self.plainISO8601.date(from: text) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 date: \(text)")
        }
    }

    func register(identity: ChatGPTMirrorIdentity) async throws {
        let body = try encoder.encode([
            "mirrorUserId": identity.mirrorUserId,
            "mirrorDeviceSecret": identity.mirrorDeviceSecret
        ])
        var request = URLRequest(url: backendBaseURL.appendingPathComponent("mirrorRegister"))
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        try await BackendRequestAuth.applyHeaders(to: &request)
        try await sendExpectingOK(request)
    }

    func syncSnapshot(_ snapshot: ChatGPTMirrorSyncSnapshot, identity: ChatGPTMirrorIdentity) async throws {
        try await register(identity: identity)
        let body = try encoder.encode(snapshot)
        var request = signedRequest(path: "mirrorSyncSnapshot", method: "POST", body: body, identity: identity)
        try await BackendRequestAuth.applyHeaders(to: &request)
        try await sendExpectingOK(request)
    }

    func createPairingCode(identity: ChatGPTMirrorIdentity) async throws -> ChatGPTPairingCodeResponse {
        try await register(identity: identity)
        let body = Data("{}".utf8)
        var request = signedRequest(path: "mirrorCreatePairingCode", method: "POST", body: body, identity: identity)
        try await BackendRequestAuth.applyHeaders(to: &request)
        let data = try await send(request)
        return try decoder.decode(ChatGPTPairingCodeResponse.self, from: data)
    }

    func pendingImports(identity: ChatGPTMirrorIdentity) async throws -> [ChatGPTPendingImport] {
        let body = Data("{}".utf8)
        var request = signedRequest(path: "mirrorPendingImports", method: "POST", body: body, identity: identity)
        try await BackendRequestAuth.applyHeaders(to: &request)
        let data = try await send(request)
        return try decoder.decode(ChatGPTPendingImportResponse.self, from: data).imports
    }

    func ackImports(ids: [String], identity: ChatGPTMirrorIdentity) async throws {
        guard !ids.isEmpty else { return }
        let body = try encoder.encode(["ids": ids])
        var request = signedRequest(path: "mirrorAckImports", method: "POST", body: body, identity: identity)
        try await BackendRequestAuth.applyHeaders(to: &request)
        try await sendExpectingOK(request)
    }

    func revokeChatGPT(identity: ChatGPTMirrorIdentity) async throws {
        let body = Data("{}".utf8)
        var request = signedRequest(path: "mirrorRevokeChatGPT", method: "POST", body: body, identity: identity)
        try await BackendRequestAuth.applyHeaders(to: &request)
        try await sendExpectingOK(request)
    }

    private func signedRequest(path: String, method: String, body: Data, identity: ChatGPTMirrorIdentity) -> URLRequest {
        let url = backendBaseURL.appendingPathComponent(path)
        let timestamp = String(Int(Date().timeIntervalSince1970 * 1000))
        let bodyString = String(data: body, encoding: .utf8) ?? ""
        let message = "\(method)\n/\(path)\n\(timestamp)\n\(bodyString)"
        let secretDigest = SHA256.hash(data: Data(identity.mirrorDeviceSecret.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        let key = SymmetricKey(data: Data(secretDigest.utf8))
        let signature = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: key)
            .map { String(format: "%02x", $0) }
            .joined()

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body.isEmpty ? nil : body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(identity.mirrorUserId, forHTTPHeaderField: "X-Mirror-User-Id")
        request.setValue(timestamp, forHTTPHeaderField: "X-Mirror-Timestamp")
        request.setValue(signature, forHTTPHeaderField: "X-Mirror-Signature")
        return request
    }

    private func sendExpectingOK(_ request: URLRequest) async throws {
        _ = try await send(request)
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ChatGPTMirrorServiceError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            if
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let message = object["error"] as? String
            {
                throw ChatGPTMirrorServiceError.api(message)
            }
            throw ChatGPTMirrorServiceError.api("ChatGPT mirror request failed with HTTP \(http.statusCode).")
        }
        return data
    }

    private static let fractionalISO8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plainISO8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}
