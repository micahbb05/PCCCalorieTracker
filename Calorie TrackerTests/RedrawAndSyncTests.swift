import SwiftUI
import XCTest
@testable import Calorie_Tracker

/// Guards against work that repeats although nothing changed, which made scrolling stutter.
@MainActor
final class RedrawAndSyncTests: XCTestCase {
    private var archive: [String: [MealEntry]] {
        let nutrients = ["g_protein": 30, "g_carbs": 40, "g_fat": 12, "mg_sodium": 500, "g_fiber": 4]
        return Dictionary(uniqueKeysWithValues: (0..<60).map { day in
            ("2026-\(day)", [MealEntry(
                id: UUID(), name: "Food \(day)", calories: 400, nutrientValues: nutrients,
                createdAt: Date(timeIntervalSince1970: Double(day) * 86_400.123), mealGroup: .lunch
            )])
        })
    }

    func testEqualDataAlwaysGivesEqualText() throws {
        let archive = archive
        let text = try XCTUnwrap(StableJSON.string(archive))
        for _ in 0..<10 { XCTAssertEqual(StableJSON.string(archive), text) }
    }

    func testMergingACopyFromICloudChangesNothing() throws {
        let view = ContentView()
        let text = try XCTUnwrap(StableJSON.string(archive))
        let merged = view.mergedMealEntryArchiveData(primaryData: text, secondaryData: text, preferSecondaryDayIdentifiers: [])
        XCTAssertEqual(merged, text)
        let again = view.mergedMealEntryArchiveData(primaryData: merged, secondaryData: text, preferSecondaryDayIdentifiers: ["2026-1"])
        XCTAssertEqual(again, text)
    }

    func testMergingWorkoutsWithTheSameTimeKeepsOneOrder() throws {
        let view = ContentView()
        let date = Date(timeIntervalSince1970: 1_000)
        let workouts = (1...8).map {
            ExerciseEntry(id: UUID(), exerciseType: .running, customName: "Run \($0)", durationMinutes: $0, calories: $0 * 10, createdAt: date)
        }
        let first = view.mergedExerciseEntriesForCloud(primary: workouts, secondary: [])
        for _ in 0..<10 {
            XCTAssertEqual(view.mergedExerciseEntriesForCloud(primary: first, secondary: workouts), first)
        }
    }

    func testOnlyHiddenTabsSkipUpdates() {
        func tab(_ isShown: Bool) -> PausedWhenHidden<EmptyView> { PausedWhenHidden(isShown: isShown) { EmptyView() } }
        XCTAssertTrue(tab(false) == tab(false))
        XCTAssertFalse(tab(true) == tab(true))
        XCTAssertFalse(tab(false) == tab(true))
        XCTAssertFalse(tab(true) == tab(false))
    }
}
