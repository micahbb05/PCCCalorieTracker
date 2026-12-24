import XCTest
@testable import Calorie_Tracker

@MainActor
final class CanopyLookupAndWorkoutTests: XCTestCase {
    private let profile = BMRProfile(age: 30, sex: .male, heightFeet: 5, heightInches: 10, weightPounds: 170)

    private func workout(_ type: ExerciseType = .weightLifting, minutes: Int = 192, miles: Double? = nil, calories: Int = 1140, walking: Int = 0) -> ExerciseEntry {
        ExerciseEntry(
            id: UUID(), exerciseType: type, customName: "Hiking", symbolName: "figure.hiking", durationMinutes: minutes,
            distanceMiles: miles, calories: calories, reclassifiedWalkingCalories: walking, createdAt: Date(timeIntervalSince1970: 1_790_000_000)
        )
    }

    // MARK: - Fix a Health workout

    func testCorrectionsChangeOnlyTheWorkoutTheyAreFor() {
        let hike = workout(), swim = workout(calories: 300), lift = workout(calories: 116)
        var changes = HealthWorkoutChanges()
        XCTAssertEqual(changes.applied(to: [hike, swim, lift]), [hike, swim, lift])
        changes.set(700, for: hike.id)
        changes.set(0, for: swim.id)
        let counted = changes.applied(to: [hike, swim, lift])
        XCTAssertEqual(counted.map(\.calories), [700, 116])
        XCTAssertEqual(counted.first, hike.burning(700))
        XCTAssertFalse(changes.isCounted(swim.id))
        changes.set(nil, for: hike.id)
        changes.set(nil, for: swim.id)
        XCTAssertEqual(changes.applied(to: [hike, swim, lift]), [hike, swim, lift])
    }

    /// A run replaces the walking its steps would count for, so leaving it out has to give that back.
    func testLeavingOutARunCountsItsStepsAsWalking() {
        let run = workout(.running, minutes: 30, miles: 3, calories: 400, walking: 200)
        func burned(_ exercises: [ExerciseEntry]) -> Int {
            CalorieModelEngine.burned(bmr: 1800, stepCalories: 350, exercises: exercises, profile: profile, adjustment: .none)
        }
        var changes = HealthWorkoutChanges()
        changes.set(0, for: run.id)
        XCTAssertEqual(burned(changes.applied(to: [run])), 1800 + 350)
        changes.set(300, for: run.id)
        XCTAssertEqual(burned(changes.applied(to: [run])), burned([run]) - 100)
    }

    /// A finished day's burn only goes up when it is read again, so the reading must already be corrected.
    func testFinishedDayKeepsALoweredWorkout() {
        let hike = workout()
        var changes = HealthWorkoutChanges()
        changes.set(700, for: hike.id)
        let saved = 1800 + 700
        let reread = CalorieModelEngine.burned(bmr: 1800, stepCalories: 0, exercises: changes.applied(to: [hike]), profile: profile, adjustment: .none)
        XCTAssertEqual(CompletedDayCorrection.totals(savedGoal: 2000, savedBurned: saved, fullDayBurned: reread, goalType: .deficit).burned, saved)
    }

    func testLatestChangeWinsBetweenDevices() throws {
        let id = UUID(), other = UUID()
        var phone = HealthWorkoutChanges(), pad = HealthWorkoutChanges()
        phone.set(700, for: id, at: Date(timeIntervalSince1970: 10))
        pad.set(nil, for: id, at: Date(timeIntervalSince1970: 20))
        pad.set(0, for: other, at: Date(timeIntervalSince1970: 5))
        let a = StableJSON.string(phone), b = StableJSON.string(pad)
        for combined in [HealthWorkoutChanges.combinedData(a, b), HealthWorkoutChanges.combinedData(b, a)] {
            let merged = try XCTUnwrap(HealthWorkoutChanges(data: combined))
            XCTAssertNil(merged.calories(for: id))
            XCTAssertEqual(merged.calories(for: other), 0)
        }
        XCTAssertEqual(HealthWorkoutChanges.combinedData(nil, a), a)
        XCTAssertEqual(HealthWorkoutChanges.combinedData(a, ""), a)
        XCTAssertEqual(HealthWorkoutChanges.combinedData("not json", a), a)
    }

    func testBackupBringsCorrectionsBack() throws {
        let id = UUID()
        var changes = HealthWorkoutChanges()
        changes.set(0, for: id)
        var backup = LogBackup()
        backup.texts[HealthWorkoutChanges.key] = StableJSON.string(changes)
        var current = LogBackup()
        current.texts[DayArchive.exerciseKey] = StableJSON.string(["2026-12-24": [workout()]])
        let restored = backup.restored(onto: current).result.texts[HealthWorkoutChanges.key]
        XCTAssertEqual(HealthWorkoutChanges(data: restored)?.calories(for: id), 0)
    }

    func testOnlyARealChangeIsKept() {
        XCTAssertNil(CanopyHealthWorkoutView.correction(calories: 1140, isCounted: true, original: 1140))
        XCTAssertEqual(CanopyHealthWorkoutView.correction(calories: 699.6, isCounted: true, original: 1140), 700)
        XCTAssertEqual(CanopyHealthWorkoutView.correction(calories: 1140, isCounted: false, original: 1140), 0)
        // A workout Health has no calories for isn't left out just by closing the page.
        XCTAssertNil(CanopyHealthWorkoutView.correction(calories: 0, isCounted: true, original: 0))
    }

    func testRowSaysWhatWasChanged() {
        XCTAssertEqual(workout().canopyHealthDetail(corrected: nil), "3 hr 12 min")
        XCTAssertEqual(workout(minutes: 45).canopyHealthDetail(corrected: 500), "45 min, changed by you")
        XCTAssertEqual(workout(minutes: 120).canopyLength, "2 hr")
        XCTAssertEqual(workout(miles: 3).canopyHealthDetail(corrected: nil), "3.0 mi")
        XCTAssertEqual(workout().canopyHealthDetail(corrected: 0), "Not counted")
    }

    // MARK: - Look it up later

    func testAnOldQuestionIsReviewedInsteadOfShownOnThePage() {
        let now = Date()
        XCTAssertTrue(CanopyLookup.isFresh(AIJob(kind: .text, origin: .app, imageCount: 0, createdAt: now.addingTimeInterval(-60)), now: now))
        XCTAssertFalse(CanopyLookup.isFresh(AIJob(kind: .text, origin: .app, imageCount: 0, createdAt: now.addingTimeInterval(-3600)), now: now))
    }

    func testAnswerThatMovedAwayLeavesThePageReadyToAskAgain() async throws {
        let search = CanopyAISearch()
        search.ask("soup") { _ in throw CanopyLookupMoved() }
        XCTAssertEqual(search.state, .loading)
        for _ in 0..<40 where search.state == .loading { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(search.state, .idle)
        search.ask("soup") { _ in throw AIJobError(message: "Too many requests.") }
        for _ in 0..<40 where search.state == .loading { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(search.state, .failed("Too many requests."))
    }
}
