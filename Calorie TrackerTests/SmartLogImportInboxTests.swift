import XCTest
@testable import Calorie_Tracker

final class SmartLogImportInboxTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testReturnsEveryQueuedShareOldestFirstWithoutConsumingThem() throws {
        try queue(id: "newer", age: 60, imageCount: 2)
        try queue(id: "older", age: 3 * 24 * 60 * 60, imageCount: 7)

        let items = SmartLogImportInbox.pendingItems(in: directory)

        XCTAssertEqual(items.map(\.id), ["older", "newer"])
        XCTAssertEqual(items.map(\.images.count), [7, 2])
        XCTAssertEqual(SmartLogImportInbox.pendingItems(in: directory).count, 2)
    }

    func testRemoveOnlyDequeuesTheGivenShares() throws {
        try queue(id: "done", age: 60, imageCount: 1)
        try queue(id: "added-during-scan", age: 0, imageCount: 1)

        SmartLogImportInbox.remove(ids: ["done"], in: directory)

        XCTAssertEqual(SmartLogImportInbox.pendingItems(in: directory).map(\.id), ["added-during-scan"])
    }

    private func queue(id: String, age: TimeInterval, imageCount: Int) throws {
        let itemURL = directory.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: itemURL, withIntermediateDirectories: true)
        let names = (0..<imageCount).map { "image-\($0).jpg" }
        for name in names {
            try Data([1]).write(to: itemURL.appendingPathComponent(name))
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(SmartLogImportManifest(
            version: 1, id: id, createdAt: Date().addingTimeInterval(-age), text: nil, imageFileNames: names
        )).write(to: itemURL.appendingPathComponent("manifest.json"))
    }
}
