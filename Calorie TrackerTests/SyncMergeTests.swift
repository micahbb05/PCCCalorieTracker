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

    func testTheNewestSharingAnswerCoversEveryDevice() {
        let yes = SharingAnswer(isOn: true, givenAt: 10), laterNo = SharingAnswer(isOn: false, givenAt: 20)
        XCTAssertEqual(SharingAnswers.merged(["a": yes], ["a": laterNo]), ["a": laterNo])
        XCTAssertEqual(SharingAnswers.merged(["a": laterNo], ["a": yes]), ["a": laterNo])
        // A device that hasn't been asked changes nothing.
        XCTAssertEqual(SharingAnswers.merged([:], ["a": yes]), ["a": yes])
        // Neither is known to be newer, so nothing is sent without a clear yes.
        let oldYes = SharingAnswer(isOn: true, givenAt: 0), oldNo = SharingAnswer(isOn: false, givenAt: 0)
        XCTAssertEqual(SharingAnswers.merged(["a": oldYes], ["a": oldNo]), ["a": oldNo])
        XCTAssertEqual(SharingAnswers.merged(["a": oldNo], ["a": oldYes]), ["a": oldNo])
    }

    @MainActor
    func testSharingAnswersReachWhereTheAppReadsThem() throws {
        let names = (0..<4).map { _ in "answers-\(UUID().uuidString)" }
        let stores = try names.map { try XCTUnwrap(UserDefaults(suiteName: $0)) }
        defer { zip(names, stores).forEach { $1.removePersistentDomain(forName: $0) } }
        let (phone, phoneShared, pad, padShared) = (stores[0], stores[1], stores[2], stores[3])

        SharingAnswers.record(in: pad, shared: padShared)
        XCTAssertTrue(SharingAnswers.saved(pad).isEmpty)

        // Answered before their times were kept.
        phone.set(true, forKey: FoodSharing.enabledKey)
        phoneShared.set(true, forKey: AIConsent.food.rawValue)
        SharingAnswers.record(givenAt: 0, in: phone, shared: phoneShared)
        SharingAnswers.apply(SharingAnswers.saved(phone), to: pad, shared: padShared)
        XCTAssertTrue(FoodSharing.isEnabled(pad))
        XCTAssertTrue(padShared.bool(forKey: AIConsent.food.rawValue))
        XCTAssertNil(padShared.object(forKey: AIConsent.week.rawValue))

        // Turned off on the iPad, which the iPhone follows.
        padShared.set(false, forKey: AIConsent.food.rawValue)
        SharingAnswers.record(in: pad, shared: padShared)
        let merged = SharingAnswers.merged(SharingAnswers.saved(phone), SharingAnswers.saved(pad))
        SharingAnswers.apply(merged, to: phone, shared: phoneShared)
        XCTAssertEqual(phoneShared.object(forKey: AIConsent.food.rawValue) as? Bool, false)
        XCTAssertTrue(FoodSharing.isEnabled(phone))
        XCTAssertEqual(SharingAnswers.saved(phone), merged)
    }

    /// TestFlight found an iCloud copy from an older phone, and its history replaced four months of newer days.
    func testAnOldICloudCopyNeitherTakesOverNorReplacesHistory() throws {
        let view = ContentView()
        let defaults = UserDefaults.standard
        let keys = ["cloudProgressSeenAt", "cloudProgressUpdatedAt", "primaryHealthSourceDeviceID", "dailyCalorieGoalArchiveData", "cloudSyncLocalModifiedAt"]
        let before = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, before) { defaults.set(value, forKey: key) } }
        let me = AppDeviceIdentity.currentDeviceID()
        view.storedPrimaryHealthSourceDeviceID = me
        view.storedDailyCalorieGoalArchiveData = #"{"2026-08-09":2000,"2026-12-26":2177}"#
        view.cloudProgressUpdatedAt = 2_000
        view.cloudProgressSeenAt = 2_000

        func cloud(savedAt: Double?) throws -> CloudSyncEnvelope {
            var payload = view.cloudSyncPayload
            payload.primaryHealthSourceDeviceID = "older phone"
            payload.progressUpdatedAt = savedAt
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as? [String: Any])
            json["dailyCalorieGoalArchiveData"] = #"{"2026-08-08":1900,"2026-08-09":1500}"#
            payload = try JSONDecoder().decode(CloudSyncPayload.self, from: JSONSerialization.data(withJSONObject: json))
            return CloudSyncEnvelope(updatedAt: savedAt ?? 1, payload: payload, storageVersion: 3, originDeviceType: .iphone, originDeviceID: "older phone")
        }
        for savedAt in [nil, 1_000] as [Double?] {
            let result = try XCTUnwrap(view.combineWithCloud(cloud(savedAt: savedAt), isUploadingChange: false)).payload
            XCTAssertEqual(result.primaryHealthSourceDeviceID, me)
            XCTAssertEqual(
                view.decodedArchive(result.dailyCalorieGoalArchiveData, as: [String: Int].self),
                ["2026-08-08": 1900, "2026-08-09": 2000, "2026-12-26": 2177]
            )
        }
        // A copy saved since is another device that really did take over.
        XCTAssertFalse(try cloud(savedAt: 3_000).isOutdated(lastSeenProgressAt: 2_000))
        XCTAssertFalse(try cloud(savedAt: nil).isOutdated(lastSeenProgressAt: 0))
    }

    func testADeviceKeepsItsIDWhenOnlyTheVendorIDChanges() throws {
        let name = "vendor-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer {
            defaults.removePersistentDomain(forName: name)
            AppDeviceIdentity.KnownDevice.remember(AppDeviceIdentity.currentDeviceID())
        }
        let id = AppDeviceIdentity.currentDeviceID(defaults: defaults)
        try XCTSkipIf(AppDeviceIdentity.KnownDevice.saved() == .unreadable, "No keychain here")
        XCTAssertEqual(AppDeviceIdentity.KnownDevice.saved(), .id(id))
        defaults.set("the vendor ID under Xcode", forKey: AppDeviceIdentity.deviceVendorIDKey)
        XCTAssertEqual(AppDeviceIdentity.currentDeviceID(defaults: defaults), id)
        // Settings moved here from another device.
        defaults.set("another device", forKey: AppDeviceIdentity.deviceIDKey)
        defaults.set("its vendor ID", forKey: AppDeviceIdentity.deviceVendorIDKey)
        XCTAssertNotEqual(AppDeviceIdentity.currentDeviceID(defaults: defaults), "another device")
    }

    func testFirstDeviceIsPrimaryAndEveryOtherIsSecondary() {
        XCTAssertTrue(AppDeviceIdentity.isPrimary("pad", primaryID: "", legacyPrimaryID: ""))
        XCTAssertTrue(AppDeviceIdentity.isPrimary("pad", primaryID: "pad", legacyPrimaryID: "phone"))
        XCTAssertFalse(AppDeviceIdentity.isPrimary("phone", primaryID: "pad", legacyPrimaryID: "phone"))
        XCTAssertTrue(AppDeviceIdentity.isPrimary("phone", primaryID: "", legacyPrimaryID: "phone"))
        XCTAssertFalse(AppDeviceIdentity.isPrimary("pad", primaryID: "", legacyPrimaryID: "phone"))
    }

    func testSavedSettingsFollowTheSamePrimaryRule() throws {
        let name = "primary-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(AppDeviceIdentity.isPrimary(defaults: defaults))
        defaults.set("another device", forKey: "primaryHealthSourceDeviceID")
        XCTAssertFalse(AppDeviceIdentity.isPrimary(defaults: defaults))
        defaults.set(AppDeviceIdentity.currentDeviceID(defaults: defaults), forKey: "primaryHealthSourceDeviceID")
        XCTAssertTrue(AppDeviceIdentity.isPrimary(defaults: defaults))
    }

    func testCloudDataWithoutAPrimaryBelongsToTheDeviceThatSavedIt() {
        func envelope(primary: String?, savedBy origin: String?) -> CloudSyncEnvelope {
            var payload = ContentView().cloudSyncPayload
            payload.primaryHealthSourceDeviceID = primary
            payload.primaryHealthSourceDeviceTypeRaw = primary == nil ? nil : CloudSyncOriginDeviceType.iphone.rawValue
            return CloudSyncEnvelope(updatedAt: 1, payload: payload, storageVersion: 3, originDeviceType: .ipad, originDeviceID: origin)
        }
        XCTAssertEqual(envelope(primary: "phone", savedBy: "pad").primaryDevice?.id, "phone")
        XCTAssertEqual(envelope(primary: nil, savedBy: "pad").primaryDevice?.id, "pad")
        XCTAssertEqual(envelope(primary: nil, savedBy: "pad").primaryDevice?.typeRaw, CloudSyncOriginDeviceType.ipad.rawValue)
        XCTAssertNil(envelope(primary: nil, savedBy: nil).primaryDevice)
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
