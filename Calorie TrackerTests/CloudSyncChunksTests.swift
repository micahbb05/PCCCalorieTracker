import Foundation
import XCTest
@testable import Calorie_Tracker

final class CloudSyncChunksTests: XCTestCase {
    private struct Envelope: Codable, Equatable {
        var updatedAt: Double = 123.456
        var payload: Payload
    }

    private struct Payload: Codable, Equatable {
        var dailyEntryArchiveData: String
        var mealEntriesData: String
        var recipesData: String?
        var goal: Int = 2000
    }

    private func makeEnvelope() throws -> Envelope {
        let days = Dictionary(uniqueKeysWithValues: (1...28).map { day in
            (String(format: "2026-12-%02d", day), ["Food \(day)", "quote \" and slash /"])
        })
        return Envelope(payload: Payload(
            dailyEntryArchiveData: try XCTUnwrap(StableJSON.string(days)),
            mealEntriesData: "[]", recipesData: "[1]"
        ))
    }

    func testRoundTripPreservesExactPayload() throws {
        let original = try makeEnvelope()
        let chunks = try CloudSyncChunks.split(original)
        XCTAssertEqual(try CloudSyncChunks.assemble(Envelope.self, chunks: chunks), original)
        XCTAssertTrue(CloudSyncChunkManifest(chunks: chunks).validates(chunks))
    }

    func testUnchangedSnapshotTransfersNoSections() throws {
        let envelope = try makeEnvelope()
        let first = CloudSyncChunkManifest(chunks: try CloudSyncChunks.split(envelope))
        let next = CloudSyncChunkManifest(chunks: try CloudSyncChunks.split(envelope))
        XCTAssertTrue(next.changedKeys(comparedTo: first).isEmpty)
        XCTAssertTrue(next.removedKeys(comparedTo: first).isEmpty)
    }

    func testSingleHistoryDayEditChangesOnlyOneBucketAndHeadMetadata() throws {
        var envelope = try makeEnvelope()
        let first = CloudSyncChunkManifest(chunks: try CloudSyncChunks.split(envelope))
        var days = try JSONDecoder().decode([String: [String]].self, from: Data(envelope.payload.dailyEntryArchiveData.utf8))
        days["2026-12-14"] = ["Edited"]
        envelope.payload.dailyEntryArchiveData = try XCTUnwrap(StableJSON.string(days))
        envelope.updatedAt += 1
        let chunks = try CloudSyncChunks.split(envelope)
        let next = CloudSyncChunkManifest(chunks: chunks)
        let changed = next.changedKeys(comparedTo: first)
        XCTAssertEqual(changed.count, 2)
        XCTAssertTrue(changed.contains("meta"))
        XCTAssertTrue(changed.contains { $0.hasPrefix("bucket-dailyEntryArchiveData-") })
        XCTAssertEqual(try CloudSyncChunks.assemble(Envelope.self, chunks: chunks), envelope)
    }

    func testOptionalRemovalAndArchiveDeletion() throws {
        var envelope = try makeEnvelope()
        let first = CloudSyncChunkManifest(chunks: try CloudSyncChunks.split(envelope))
        envelope.payload.dailyEntryArchiveData = "{}"
        envelope.payload.recipesData = nil
        let chunks = try CloudSyncChunks.split(envelope)
        let next = CloudSyncChunkManifest(chunks: chunks)
        XCTAssertTrue(next.removedKeys(comparedTo: first).contains("field-recipesData"))
        XCTAssertTrue(next.removedKeys(comparedTo: first).contains { $0.hasPrefix("bucket-") })
        XCTAssertEqual(try CloudSyncChunks.assemble(Envelope.self, chunks: chunks), envelope)
    }

    func testNoncanonicalLegacyArchiveIsPreserved() throws {
        var envelope = try makeEnvelope()
        envelope.payload.dailyEntryArchiveData = "{ \"2026-12-14\" : [] }"
        let chunks = try CloudSyncChunks.split(envelope)
        XCTAssertNotNil(chunks["field-dailyEntryArchiveData"])
        XCTAssertEqual(try CloudSyncChunks.assemble(Envelope.self, chunks: chunks), envelope)
    }

    func testFractionalDatesAndNestedJSONStayIncremental() throws {
        var envelope = try makeEnvelope()
        envelope.payload.dailyEntryArchiveData = #"{"2026-12-27":[{"createdAt":819324.23467123,"name":"[food, \"quoted\"]","nutrientValues":{"calories":1.23e-09,"protein":2.3}}]}"#
        let chunks = try CloudSyncChunks.split(envelope)
        XCTAssertTrue(chunks.keys.contains { $0.hasPrefix("bucket-dailyEntryArchiveData-") })
        XCTAssertEqual(try CloudSyncChunks.assemble(Envelope.self, chunks: chunks), envelope)
    }

    func testCorruptOrMissingChunkRejected() throws {
        var chunks = try CloudSyncChunks.split(makeEnvelope())
        let manifest = CloudSyncChunkManifest(chunks: chunks)
        chunks["field-goal"] = Data("1".utf8)
        XCTAssertFalse(manifest.validates(chunks))
        let bucket = try XCTUnwrap(chunks.keys.first { $0.hasPrefix("bucket-") })
        chunks.removeValue(forKey: bucket)
        XCTAssertFalse(manifest.validates(chunks))
        XCTAssertThrowsError(try CloudSyncChunks.assemble(Envelope.self, chunks: chunks))
    }
}
