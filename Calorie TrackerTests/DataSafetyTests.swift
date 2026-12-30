import XCTest
@testable import Calorie_Tracker

@MainActor
final class DataSafetyTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""
    private var folder: URL!

    override func setUp() async throws {
        suite = "DataSafety-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func meal(_ name: String, id: UUID = UUID(), calories: Int = 100) -> MealEntry {
        MealEntry(
            id: id, name: name, calories: calories, nutrientValues: ["g_protein": 5],
            createdAt: Date(timeIntervalSince1970: 1_000.5), mealGroup: .lunch
        )
    }

    private func run(_ minutes: Int) -> ExerciseEntry {
        ExerciseEntry(id: UUID(), exerciseType: .running, durationMinutes: minutes, calories: 300, createdAt: Date(timeIntervalSince1970: 0))
    }

    private func json<T: Encodable>(_ value: T) throws -> String { try XCTUnwrap(StableJSON.string(value)) }

    /// The archive with an entry nothing can read added to `day`.
    private func damaged(_ days: [String: [MealEntry]], on day: String) throws -> String {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json(days).utf8)) as? [String: [Any]])
        object[day, default: []].append(["name": 5])
        return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    // MARK: - Launch

    func testCompleteLaunchReadsCurrentValuesWithoutFetchingFallback() throws {
        let day = "2026-06-01"
        let foods = [day: [meal("Oats")]]
        let workouts = [day: [run(20)]]
        defaults.set(try json(foods), forKey: DayArchive.foodKey)
        defaults.set(try json(workouts), forKey: DayArchive.exerciseKey)
        defaults.set(try json([day: 2100]), forKey: "dailyCalorieGoalArchiveData")
        defaults.set(try json([day: 300]), forKey: "dailyBurnedCalorieArchiveData")
        defaults.set(try json([day: "fixed"]), forKey: "dailyGoalTypeArchiveData")
        defaults.set(try json(CalibrationState.default), forKey: "calibrationStateData")
        defaults.set(try json(CalorieBalanceState.default), forKey: "calorieBalanceStateData")
        func unexpectedFallback() -> PersistentAppStateSnapshot? {
            XCTFail("Complete defaults should not open the fallback store")
            return nil
        }
        let state = ContentView.loadLaunchCacheState(defaults: defaults, snapshot: unexpectedFallback())
        XCTAssertEqual(state.dailyEntryArchive, foods)
        XCTAssertEqual(state.dailyExerciseArchive, workouts)
        XCTAssertEqual(state.dailyCalorieGoalArchive[day], 2100)
        XCTAssertEqual(state.dailyBurnedCalorieArchive[day], 300)
        XCTAssertEqual(state.dailyGoalTypeArchive[day], "fixed")
    }

    func testMissingLaunchValuesShareOneFallbackEvenWhenNil() {
        var reads = 0
        func fallback() -> PersistentAppStateSnapshot? {
            reads += 1
            return nil
        }
        defaults.set("", forKey: DayArchive.foodKey)
        let state = ContentView.loadLaunchCacheState(defaults: defaults, snapshot: fallback())
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(state.dailyEntryArchive.isEmpty)
        XCTAssertTrue(state.dailyExerciseArchive.isEmpty)
    }

    func testMatchingCopiesStillProduceCanonicalJSON() throws {
        let canonical = try json(["2026-06-01": [meal("Oats")]])
        let raw = "  " + canonical
        XCTAssertEqual(DayArchive.merged(primary: raw, secondary: raw, key: "test-food", as: MealEntry.self), canonical)
    }

    // MARK: - Reading

    func testReadsAWholeHistoryUnchanged() throws {
        let days = ["2026-06-01": [meal("Oats"), meal("Eggs")], "2026-06-02": [meal("Soup")]]
        let reading = try XCTUnwrap(DayArchive.read(json(days), as: MealEntry.self))
        XCTAssertEqual(reading.days, days)
        XCTAssertFalse(reading.isDamaged)
    }

    func testOneUnreadableEntryKeepsEverythingElse() throws {
        let days = ["2026-06-01": [meal("Oats"), meal("Eggs")], "2026-06-02": [meal("Soup")]]
        let reading = try XCTUnwrap(DayArchive.read(damaged(days, on: "2026-06-01"), as: MealEntry.self))
        XCTAssertEqual(reading.days, days)
        XCTAssertEqual(reading.damagedDays, ["2026-06-01"])
    }

    func testNothingReadableIsNotAnEmptyHistory() {
        XCTAssertNil(DayArchive.read("{broken", as: MealEntry.self))
        XCTAssertNil(DayArchive.read("", as: MealEntry.self))
    }

    func testOriginalOfUnreadableDataIsKeptOnce() throws {
        UnreadableData.keep("{broken", key: "food", in: folder)
        UnreadableData.keep("{broken", key: "food", in: folder)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(try String(contentsOf: files[0], encoding: .utf8), "{broken")
    }

    func testDamagedDayIsFilledFromTheOtherCopy() throws {
        let oats = meal("Oats"), eggs = meal("Eggs")
        let merged = DayArchive.merged(
            primary: try damaged(["2026-06-01": [oats]], on: "2026-06-01"), secondary: try json(["2026-06-01": [oats, eggs]]),
            key: "test-food", as: MealEntry.self
        )
        XCTAssertEqual(DayArchive.read(merged, as: MealEntry.self)?.days, ["2026-06-01": [oats, eggs]])
    }

    // MARK: - Siri

    func testSiriExerciseIsAddedToTheHistory() throws {
        let old = run(20), new = run(30)
        let store = ExerciseIntentStore(defaults: defaults)
        try store.append(old)
        try store.append(new)
        let saved = DayArchive.read(defaults.string(forKey: DayArchive.exerciseKey) ?? "", as: ExerciseEntry.self)
        XCTAssertEqual(saved.map { Set($0.days.values.joined().map(\.id)) }, [old.id, new.id])
        XCTAssertTrue(ShortcutLogSignal.consume(defaults: defaults))
        XCTAssertFalse(ShortcutLogSignal.consume(defaults: defaults))
    }

    func testSiriNeverSavesOverAnUnreadableHistory() {
        defaults.set("{broken", forKey: DayArchive.exerciseKey)
        XCTAssertThrowsError(try ExerciseIntentStore(defaults: defaults).append(run(20)))
        XCTAssertEqual(defaults.string(forKey: DayArchive.exerciseKey), "{broken")
    }

    func testOnlyNewEntriesAreTakenFromStorage() {
        let known = meal("Oats"), added = meal("Siri's soup")
        let additions = DayArchive.additions(
            in: ["2026-06-01": [known], "2026-06-02": [added]], missingFrom: ["2026-06-02": [known]]
        )
        XCTAssertEqual(additions, ["2026-06-02": [added]])
    }

    func testFoodLeftForReviewOnlyOpensTheSameDay() {
        let now = Date()
        AddOptionsShortcutRouter.requestPendingFoodReview("soup", at: now, defaults: defaults)
        XCTAssertEqual(AddOptionsShortcutRouter.consumePendingFoodReview(at: now, defaults: defaults), "soup")
        XCTAssertNil(AddOptionsShortcutRouter.consumePendingFoodReview(at: now, defaults: defaults))
        AddOptionsShortcutRouter.requestPendingFoodReview("soup", at: now.addingTimeInterval(-90_000), defaults: defaults)
        XCTAssertNil(AddOptionsShortcutRouter.consumePendingFoodReview(at: now, defaults: defaults))
    }

    // MARK: - Backup and restore

    private func backup(_ foods: [String: [MealEntry]], texts: [String: String] = [:]) throws -> LogBackup {
        var backup = LogBackup()
        backup.texts = texts
        backup.texts[DayArchive.foodKey] = try json(foods)
        return backup
    }

    func testExportedBackupReadsBackExactly() throws {
        defaults.set(try json(["2026-06-01": [meal("Oats")]]), forKey: DayArchive.foodKey)
        defaults.set("[1]", forKey: "adjustmentLedgerData")
        defaults.set(450, forKey: "deficitCalories")
        defaults.set(true, forKey: "useWeekendDeficit")
        let backup = LogBackup(defaults: defaults)
        try backup.saveCopy(named: "copy", in: folder)
        XCTAssertEqual(try LogBackup.read(from: Data(contentsOf: folder.appendingPathComponent("copy.json"))), backup)
        XCTAssertEqual(backup.numbers["deficitCalories"], 450)
        XCTAssertEqual(backup.switches["useWeekendDeficit"], true)
        XCTAssertEqual(backup.texts["adjustmentLedgerData"], "[1]")
    }

    func testOtherFilesAreRefused() {
        XCTAssertThrowsError(try LogBackup.read(from: Data("{}".utf8)))
        XCTAssertThrowsError(try LogBackup.read(from: Data(#"{"schema":"calorie-tracker-export/v5"}"#.utf8))) {
            XCTAssertEqual($0 as? LogBackup.ReadError, .madeBeforeRestore)
        }
    }

    func testRestoringAfterReinstallBringsEverythingBack() throws {
        let foods = ["2026-06-01": [meal("Oats"), meal("Eggs")]]
        var saved = try backup(foods, texts: ["goalTypeRaw": "surplus", "lastCentralDayIdentifier": "2026-06-01"])
        saved.numbers["deficitCalories"] = 450
        var fresh = LogBackup()
        fresh.texts["lastCentralDayIdentifier"] = "2026-12-24"
        let restored = saved.restored(onto: fresh)
        XCTAssertEqual(restored.result.foods, foods)
        XCTAssertEqual(restored.foods, 2)
        XCTAssertEqual(restored.result.numbers["deficitCalories"], 450)
        XCTAssertEqual(restored.result.texts["goalTypeRaw"], "surplus")
        // An old day here would run the midnight rollover for the wrong day.
        XCTAssertEqual(restored.result.texts["lastCentralDayIdentifier"], "2026-12-24")
    }

    func testRestoringNeverRemovesOrChangesWhatIsThere() throws {
        let id = UUID()
        let mine = ["2026-06-01": [meal("Oats", id: id, calories: 300)], "2026-06-03": [meal("Soup")]]
        let old = ["2026-06-01": [meal("Oats", id: id, calories: 100), meal("Eggs")], "2026-06-02": [meal("Rice")]]
        let current = try backup(mine, texts: ["goalTypeRaw": "deficit", "dailyCalorieGoalArchiveData": #"{"2026-06-01":2000}"#])
        let saved = try backup(old, texts: [
            "goalTypeRaw": "surplus", "dailyCalorieGoalArchiveData": #"{"2026-06-01":1500,"2026-06-02":1600}"#
        ])
        let restored = saved.restored(onto: current)
        XCTAssertEqual(restored.result.foods["2026-06-01"], mine["2026-06-01"]! + [old["2026-06-01"]![1]])
        XCTAssertEqual(restored.result.foods["2026-06-02"], old["2026-06-02"])
        XCTAssertEqual(restored.result.foods["2026-06-03"], mine["2026-06-03"])
        XCTAssertEqual(restored.result.texts["goalTypeRaw"], "deficit")
        let goals = try JSONDecoder().decode([String: Int].self, from: Data(XCTUnwrap(restored.result.texts["dailyCalorieGoalArchiveData"]).utf8))
        XCTAssertEqual(goals, ["2026-06-01": 2000, "2026-06-02": 1600])
        // Restoring again adds nothing more.
        XCTAssertEqual(saved.restored(onto: restored.result).result, restored.result)
    }

    func testRestoringMissingDaysBringsTheBalanceBackAndCountsTheDaysSince() throws {
        var old = CalorieBalanceState.default, now = CalorieBalanceState.default
        old.isEnabled = true
        old.remainingBalanceCalories = 700
        old.lastObservedDayIdentifier = "2026-12-03"
        now.isEnabled = true
        now.lastObservedDayIdentifier = "2026-12-04"
        let foods = ["2026-12-03": [meal("Rice", calories: 2000)], "2026-12-04": [meal("Pizza", calories: 2500)]]
        let saved = try backup(foods, texts: [
            "goalTypeRaw": "deficit", "calorieBalanceStateData": json(old),
            "dailyCalorieGoalArchiveData": #"{"2026-12-01":2000,"2026-12-02":2100,"2026-12-03":2200,"2026-12-04":900}"#,
            "dailyBurnedCalorieArchiveData": #"{"2026-12-01":2300,"2026-12-02":2300,"2026-12-03":2300,"2026-12-04":1000}"#
        ])
        // The 1st was still going when the older copy was made.
        let current = try backup(foods, texts: [
            "goalTypeRaw": "deficit", "calorieBalanceStateData": json(now), "lastCentralDayIdentifier": "2026-12-05",
            "dailyCalorieGoalArchiveData": #"{"2026-12-01":1500,"2026-12-04":2200}"#,
            "dailyBurnedCalorieArchiveData": #"{"2026-12-01":1600,"2026-12-04":2300}"#
        ])
        let restored = saved.restored(onto: current)
        let goals = try JSONDecoder().decode([String: Int].self, from: Data(XCTUnwrap(restored.result.texts["dailyCalorieGoalArchiveData"]).utf8))
        XCTAssertEqual(goals, ["2026-12-01": 2000, "2026-12-02": 2100, "2026-12-03": 2200, "2026-12-04": 2200])
        // 700, less the 100 paid on the 4th, plus the 200 it went over.
        XCTAssertEqual(restored.balance, 800)
        // With no days missing, the balance here is right and stays.
        XCTAssertNil(saved.restored(onto: restored.result).balance)
    }

    func testRestoredFoodIsNotDeletedAgainBySync() throws {
        let gone = meal("Oats")
        var current = try backup([:])
        current.texts["syncMarksData"] = try json([gone.id.uuidString: SyncMark(at: 50, deleted: true)])
        let restored = try backup(["2026-06-01": [gone]]).restored(onto: current, now: 100)
        XCTAssertEqual(SyncMerge.marks(from: restored.result.texts["syncMarksData"])[gone.id.uuidString], SyncMark(at: 100, deleted: false))
    }

    func testAdjustmentRecordComesBackOnlyWhenItWasLost() throws {
        var full = AdjustmentLedger(), short = AdjustmentLedger()
        full.days = ["2026-12-22": .init(resting: 1700, activity: 400), "2026-12-23": .init(resting: 1700, activity: 500)]
        short.days = ["2026-12-24": .init(resting: 1700, activity: 100)]
        let fullData = try json(full), shortData = try json(short)
        XCTAssertEqual(AdjustmentLedger.combinedData(fullData, shortData), fullData)
        let combined = try XCTUnwrap(AdjustmentLedger.combinedData(shortData, fullData))
        let days = try JSONDecoder().decode(AdjustmentLedger.self, from: Data(combined.utf8)).days
        XCTAssertEqual(Set(days.keys), ["2026-12-22", "2026-12-23", "2026-12-24"])
    }

    func testFirstCopyIsMadeOnceAndNeverReplaced() throws {
        LogBackup.saveFirstCopy(defaults: defaults, in: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        let first = ["2026-06-01": [meal("Oats")]]
        defaults.set(try json(first), forKey: DayArchive.foodKey)
        LogBackup.saveFirstCopy(defaults: defaults, in: folder)
        defaults.set(try json(["2026-06-01": [meal("Changed")]]), forKey: DayArchive.foodKey)
        LogBackup.saveFirstCopy(defaults: defaults, in: folder)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(try LogBackup.read(from: Data(contentsOf: files[0])).foods, first)
    }
}
