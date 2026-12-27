import XCTest
@testable import Calorie_Tracker

@MainActor
final class SyncMergeTests: XCTestCase {
    private func food(_ name: String, _ calories: Int = 100, id: UUID = UUID(), used: Double = 0) -> QuickAddFood {
        QuickAddFood(
            id: id, name: name, calories: calories, nutrientValues: [:], servingAmount: 1, servingUnit: "serving",
            createdAt: Date(timeIntervalSince1970: 0), lastUsedAt: Date(timeIntervalSince1970: used)
        )
    }

    private func marks(_ old: [QuickAddFood], _ new: [QuickAddFood], at time: Double, from marks: SyncMerge.Marks = [:]) -> SyncMerge.Marks {
        SyncMerge.marks(marks, recording: old, to: new, at: time) { $0.withLastUsedAt($1.lastUsedAt) == $1 }
    }

    func testFoodsAddedOnBothDevicesAreKept() {
        let shared = food("Shared"), mine = food("Mine"), theirs = food("Theirs")
        let merged = SyncMerge.items(preferred: [mine, shared], other: [theirs, shared], preferredMarks: [:], otherMarks: [:])
        XCTAssertEqual(Set(merged.map(\.name)), ["Shared", "Mine", "Theirs"])
        XCTAssertEqual(merged.last?.name, "Shared")
    }

    func testDeletedItemStaysDeletedWhicheverCopyIsPreferred() {
        let kept = food("Kept"), gone = food("Gone")
        let deleted = marks([kept, gone], [kept], at: 10)
        XCTAssertEqual(SyncMerge.items(preferred: [kept], other: [kept, gone], preferredMarks: deleted, otherMarks: [:]), [kept])
        XCTAssertEqual(SyncMerge.items(preferred: [kept, gone], other: [kept], preferredMarks: [:], otherMarks: deleted), [kept])
    }

    func testUndoBringsAnItemBackOnTheOtherDevice() {
        let item = food("Toast")
        let deleted = marks([item], [], at: 10)
        // Even when the clock hasn't moved.
        let restored = marks([], [item], at: 10, from: deleted)
        XCTAssertEqual(SyncMerge.items(preferred: [], other: [item], preferredMarks: deleted, otherMarks: restored), [item])
    }

    func testNewestEditWinsWhicheverCopyIsPreferred() {
        let id = UUID()
        let old = food("Oats", 100, id: id), new = food("Oats", 250, id: id)
        let edited = marks([old], [new], at: 10)
        XCTAssertEqual(SyncMerge.items(preferred: [old], other: [new], preferredMarks: [:], otherMarks: edited).first?.calories, 250)
        XCTAssertEqual(SyncMerge.items(preferred: [new], other: [old], preferredMarks: edited, otherMarks: [:]).first?.calories, 250)
    }

    func testLoggingASavedFoodIsNotAnEdit() {
        let id = UUID()
        XCTAssertTrue(marks([food("Oats", id: id)], [food("Oats", id: id, used: 50)], at: 10).isEmpty)
    }

    func testItemsMovedToAFinishedDayAreNotDeleted() {
        let item = food("Dinner")
        let result = SyncMerge.marks([:], recording: [item], to: [], at: 10, isMoved: { $0 == item.id }, isSame: ==)
        XCTAssertTrue(result.isEmpty)
    }

    func testMarksCombineAndExpire() {
        let now = 1_000_000_000.0
        let first: SyncMerge.Marks = ["a": SyncMark(at: now - 5, deleted: true), "old": SyncMark(at: 1, deleted: true)]
        let second: SyncMerge.Marks = ["a": SyncMark(at: now - 1, deleted: false)]
        XCTAssertEqual(SyncMerge.merged(first, second, now: now), ["a": SyncMark(at: now - 1, deleted: false)])
        XCTAssertEqual(SyncMerge.merged(second, first, now: now), SyncMerge.merged(first, second, now: now))
    }

    func testEditToTodayBeatsThePhonesOlderCopy() throws {
        let view = ContentView()
        let id = UUID()
        func entry(_ calories: Int) -> MealEntry {
            MealEntry(id: id, name: "Soup", calories: calories, nutrientValues: [:], createdAt: Date(timeIntervalSince1970: 0), mealGroup: .lunch)
        }
        let pad = try XCTUnwrap(StableJSON.string(["2026-12-23": [entry(300)]]))
        let phone = try XCTUnwrap(StableJSON.string(["2026-12-23": [entry(200)]]))
        let merged = view.mergedMealEntryArchiveData(
            primaryData: pad, secondaryData: phone, preferSecondaryDayIdentifiers: ["2026-12-23"],
            primaryMarks: [id.uuidString: SyncMark(at: 10, deleted: false)]
        )
        XCTAssertEqual(merged, pad)
    }

    func testOlderVersionsWithoutRecipesDoNotRemoveThem() {
        let view = ContentView()
        let saved = StableJSON.string([Recipe(name: "Chili")])
        for (first, second) in [(saved, nil), (nil, saved)] as [(String?, String?)] {
            let merged = view.mergedListData(first, second, primaryMarks: [:], secondaryMarks: [:]) { (recipe: Recipe, _: Recipe) in recipe }
            XCTAssertEqual(merged, saved)
        }
    }

    func testDerivedProgressMergeKeepsPhoneTotalsAndDropsLegacyHealthFields() throws {
        let view = ContentView()
        let today = view.todayDayIdentifier
        let earlier = "2026-12-22"
        func payload(goals: [String: Int], burned: [String: Int], foods: [QuickAddFood]) throws -> CloudSyncPayload {
            let seed = view.cloudSyncPayload
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(seed)) as? [String: Any])
            json["dailyCalorieGoalArchiveData"] = try XCTUnwrap(StableJSON.string(goals))
            json["dailyBurnedCalorieArchiveData"] = try XCTUnwrap(StableJSON.string(burned))
            json["quickAddFoodsData"] = try XCTUnwrap(StableJSON.string(foods))
            json["healthWeighInsData"] = "legacy weigh-ins"
            json["syncedHealthProfileData"] = "legacy profile"
            json["syncedTodayWorkoutsData"] = "legacy workouts"
            json["dailyExerciseArchiveData"] = "legacy exercise archive"
            json["healthWorkoutChangesData"] = "legacy workout corrections"
            json["manualProfileWeightPounds"] = 180
            json["weightGoalStateData"] = "legacy weight plan"
            return try JSONDecoder().decode(CloudSyncPayload.self, from: JSONSerialization.data(withJSONObject: json))
        }

        let phone = try payload(goals: [today: 2300], burned: [today: 2600], foods: [food("Toast")])
        let ipad = try payload(goals: [today: 1800, earlier: 2100], burned: [today: 1900, earlier: 2400], foods: [food("Soup")])
        let merged = view.mergedCloudSyncPayload(primary: ipad, secondary: phone, progress: phone, previousProgress: ipad)
        XCTAssertEqual(view.decodedArchive(merged.dailyCalorieGoalArchiveData, as: [String: Int].self), [today: 2300, earlier: 2100])
        XCTAssertEqual(view.decodedArchive(merged.dailyBurnedCalorieArchiveData, as: [String: Int].self), [today: 2600, earlier: 2400])
        let foods = try XCTUnwrap(view.decodedArchive(merged.quickAddFoodsData, as: [QuickAddFood].self))
        XCTAssertEqual(Set(foods.map(\.name)), ["Toast", "Soup"])
        XCTAssertNil(merged.healthWeighInsData)
        XCTAssertNil(merged.syncedHealthProfileData)
        XCTAssertNil(merged.syncedTodayWorkoutsData)
        XCTAssertTrue(merged.dailyExerciseArchiveData.isEmpty)
        XCTAssertNil(merged.healthWorkoutChangesData)
        XCTAssertNil(merged.manualProfileWeightPounds)
        XCTAssertNil(merged.weightGoalStateData)
    }

    func testSameWorkoutUnderTwoIDsKeepsThePreferredCopy() throws {
        let view = ContentView()
        let date = Date(timeIntervalSince1970: 1_000)
        func run() -> ExerciseEntry {
            ExerciseEntry(id: UUID(), exerciseType: .running, durationMinutes: 30, calories: 300, createdAt: date)
        }
        let mine = try XCTUnwrap(StableJSON.string(["2026-12-23": [run()]]))
        let theirs = try XCTUnwrap(StableJSON.string(["2026-12-23": [run()]]))
        XCTAssertEqual(view.mergedExerciseArchiveData(primaryData: mine, secondaryData: theirs, preferSecondaryDayIdentifiers: []), mine)
        XCTAssertEqual(view.mergedExerciseArchiveData(primaryData: mine, secondaryData: theirs, preferSecondaryDayIdentifiers: ["2026-12-23"]), theirs)
    }
}
