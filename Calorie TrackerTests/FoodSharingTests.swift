import XCTest
@testable import Calorie_Tracker

@MainActor
final class FoodSharingTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "FoodSharingTests")
        defaults.removePersistentDomain(forName: "FoodSharingTests")
    }

    private func food(_ name: String = "Peanut bar", calories: Int = 210, nutrients: [String: Int] = ["g_protein": 10, "g_carbs": 24]) -> CanopyFood {
        CanopyFood(name: name, calories: calories, nutrients: nutrients, servingAmount: 1, servingUnit: "bar", origin: .logged(nil))
    }

    private func answer(_ status: Int) -> URLResponse {
        HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: status, httpVersion: nil, headerFields: nil)!
    }

    func testOnlyFoodsWithANameAndNutrientsAreShared() {
        XCTAssertNotNil(SharedFood(food(), proof: .typed))
        XCTAssertNil(SharedFood(food("Manual Entry"), proof: .typed))
        XCTAssertNil(SharedFood(food(""), proof: .typed))
        XCTAssertNil(SharedFood(food(nutrients: [:]), proof: .typed))
        var guessed = food(nutrients: ["g_protein": 10, "mg_iron": 3])
        guessed.estimatedNutrients = ["mg_iron"]
        XCTAssertEqual(SharedFood(guessed, proof: .label)?.nutrients, ["g_protein": 10])
    }

    func testNumbersChangedByHandAreNoLongerThePackages() {
        let scanned = food()
        let renamed = SharedFood(scanned: scanned, reviewed: food("Crunch bar"), proof: .barcode, barcode: "012345678905")
        XCTAssertEqual(renamed?.name, "Crunch bar")
        XCTAssertEqual(renamed?.proof, .barcode)
        XCTAssertEqual(renamed?.barcode, "012345678905")
        let changed = SharedFood(scanned: scanned, reviewed: food(calories: 250), proof: .barcode, barcode: "012345678905")
        XCTAssertEqual(changed?.proof, .typed)
        XCTAssertNil(changed?.barcode)
        XCTAssertEqual(changed?.calories, 250)
    }

    func testAFoodWaitsUntilItIsSentAndGoesOnce() async throws {
        let shared = try XCTUnwrap(SharedFood(food(), proof: .typed))
        FoodSharing.answer(true, in: defaults)
        FoodSharing.add(shared, to: defaults)
        FoodSharing.add(shared, to: defaults)
        XCTAssertEqual(FoodSharing.waiting(defaults), [shared])

        try await FoodSharing.send(from: defaults) { _ in self.answer(500) }
        XCTAssertEqual(FoodSharing.waiting(defaults).count, 1)

        var body = ""
        try await FoodSharing.send(from: defaults) { request in
            body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            return self.answer(200)
        }
        XCTAssertTrue(body.contains("Peanut bar"))
        XCTAssertFalse(body.lowercased().contains("date"))
        XCTAssertEqual(FoodSharing.waiting(defaults), [])
        FoodSharing.add(shared, to: defaults)
        XCTAssertEqual(FoodSharing.waiting(defaults), [])
    }

    func testNothingIsSharedUntilSomeoneChoosesTo() async throws {
        XCTAssertFalse(FoodSharing.hasAnswered(defaults))
        FoodSharing.add(SharedFood(food(), proof: .typed), to: defaults)
        XCTAssertEqual(FoodSharing.waiting(defaults), [])

        FoodSharing.answer(true, in: defaults)
        FoodSharing.add(SharedFood(food(), proof: .typed), to: defaults)
        XCTAssertEqual(FoodSharing.waiting(defaults).count, 1)

        // Turned off, what was waiting isn't sent either.
        FoodSharing.answer(false, in: defaults)
        XCTAssertTrue(FoodSharing.hasAnswered(defaults))
        XCTAssertEqual(FoodSharing.waiting(defaults), [])
        try await FoodSharing.send(from: defaults) { _ in
            XCTFail("Sent a food")
            return self.answer(200)
        }
    }
}
