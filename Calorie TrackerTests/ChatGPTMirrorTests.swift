import XCTest
@testable import Calorie_Tracker

final class ChatGPTMirrorTests: XCTestCase {
    func testMirrorIdentityPersistsGeneratedValues() {
        let suiteName = "ChatGPTMirrorTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let first = ChatGPTMirrorIdentity.loadOrCreate(userId: "", secret: "", defaults: defaults)
        let second = ChatGPTMirrorIdentity.loadOrCreate(userId: "", secret: "", defaults: defaults)

        XCTAssertEqual(first, second)
        XCTAssertFalse(first.mirrorUserId.isEmpty)
        XCTAssertGreaterThanOrEqual(first.mirrorDeviceSecret.count, 64)
    }

    func testPendingMealImportAcceptsGeneratedServerId() throws {
        let json = """
        {
          "id": "pending-import-1",
          "type": "mealEntry",
          "payload": {
            "id": "server-generated-id",
            "name": "Chicken Bowl",
            "calories": 620,
            "protein": 42,
            "nutrientValues": { "g_carbs": 55 },
            "servingAmount": 1,
            "servingUnit": "bowl",
            "mealGroup": "lunch"
          }
        }
        """

        let pending = try JSONDecoder().decode(ChatGPTPendingImport.self, from: Data(json.utf8))
        let entry = try XCTUnwrap(pending.mealEntry)

        XCTAssertEqual(entry.name, "Chicken Bowl")
        XCTAssertEqual(entry.calories, 620)
        XCTAssertEqual(entry.protein, 42)
        XCTAssertEqual(entry.mealGroup, .lunch)
        XCTAssertEqual(entry.servingUnit, "bowl")
    }
}
