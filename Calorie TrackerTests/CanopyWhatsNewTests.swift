import XCTest
@testable import Calorie_Tracker

@MainActor
final class CanopyWhatsNewTests: XCTestCase {
    func testShowsOnceAndOnlyAfterSetup() throws {
        try XCTSkipUnless(AppUI.isCanopy)
        let name = "CanopyWhatsNewTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertFalse(CanopyWhatsNew.isDue(defaults), "New to the app")
        defaults.set(true, forKey: "hasCompletedOnboarding")
        XCTAssertTrue(CanopyWhatsNew.isDue(defaults), "Set up in an older version")
        CanopyWhatsNew.markSeen(defaults)
        XCTAssertFalse(CanopyWhatsNew.isDue(defaults), "Already seen")
    }

    func testSharingIsNotAskedAgain() {
        XCTAssertEqual(CanopyWhatsNew.pages(hasAnsweredSharing: false).last, .sharing)
        XCTAssertFalse(CanopyWhatsNew.pages(hasAnsweredSharing: true).contains(.sharing))
    }
}
