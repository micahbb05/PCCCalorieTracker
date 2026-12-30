import Foundation
import StoreKit

/// Apple verification is used for purchases; the backend decides cloud access and the free-use balance.
@MainActor
enum CanopyStoreKit {
    static func productID(_ plan: CanopyAIPlan) -> String {
        plan == .monthly ? "Micah.CalorieTracker.pro.monthly" : "Micah.CalorieTracker.pro.yearly"
    }

    static var isPreview: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["AI_PLAN"] != nil
        #else
        false
        #endif
    }

    static func products() async throws -> [Product] {
        try await Product.products(for: CanopyAIPlan.allCases.map(productID))
    }

    /// The purchase just made, which may not be among the current entitlements yet.
    static var latestPurchase: String?

    /// Some devices, App Review's among them, can't get the app's own receipt. A signed purchase names the same
    /// customer, so it is sent instead when there is one.
    static func applyProof(to request: inout URLRequest) async throws {
        guard !isPreview else { return }
        do {
            let proof = try await AppTransaction.shared
            _ = try proof.payloadValue
            request.setValue(proof.jwsRepresentation, forHTTPHeaderField: "X-Apple-App-Transaction")
        } catch {
            var purchase = latestPurchase
            if purchase == nil { purchase = await entitlement() }
            guard let purchase else { throw error }
            request.setValue(purchase, forHTTPHeaderField: "X-Apple-Transaction")
        }
    }

    static func hasEntitlement() async -> Bool { await entitlement() != nil }

    /// The active subscription, as signed by Apple.
    private static func entitlement() async -> String? {
        for await result in StoreKit.Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               CanopyAIPlan.allCases.contains(where: { productID($0) == transaction.productID }),
               transaction.revocationDate == nil, !transaction.isUpgraded { return result.jwsRepresentation }
        }
        return nil
    }

    struct Status: Decodable {
        let plan: String
        let left: Int?
        let ended: Bool?
        let period: String?
        let renews: Bool?
        let trial: Bool?
        let expiresAt: Double?
        let account: String?
    }

    static func status(refresh: Bool = false) async throws -> Status {
        var request = URLRequest(url: AIJobAPI.baseURL.appendingPathComponent("aiAccessStatus"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        try await BackendRequestAuth.applyHeaders(to: &request)
        // Open rollout does not need the Apple proof; an enforcing server rejects a missing proof.
        try? await applyProof(to: &request)
        request.httpBody = try JSONEncoder().encode(["refresh": refresh])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Status.self, from: data)
    }
}
