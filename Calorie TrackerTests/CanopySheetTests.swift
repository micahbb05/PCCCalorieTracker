import SwiftUI
import XCTest
@testable import Calorie_Tracker

/// Opening another item while a sheet is still sliding away used to show the one opened before.
@MainActor
final class CanopySheetTests: XCTestCase {
    @Observable final class Model {
        var sheet: CanopyState.Sheet?
        var shown: [String] = []
    }

    /// Keeps the recipe it opened with, as the recipe page does.
    private struct Page: View {
        let model: Model
        @State private var recipe: Recipe

        init(_ recipe: Recipe, _ model: Model) {
            self.model = model
            _recipe = State(initialValue: recipe)
        }

        var body: some View { Text(recipe.name).onAppear { model.shown.append(recipe.name) } }
    }

    private struct Root: View {
        @Bindable var model: Model

        var body: some View {
            Color.white.canopySheet(item: $model.sheet) { AnyView(page($0)) }
        }

        private func page(_ sheet: CanopyState.Sheet) -> some View {
            CanopySheet { if case let .logRecipe(recipe) = sheet { Page(recipe, model) } }
        }
    }

    private func lastShown(closing close: (Model, UIWindow) -> Void) async throws -> String? {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let model = Model()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Root(model: model))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(0.3))
        model.sheet = .logRecipe(Recipe(name: "Oats"))
        try await Task.sleep(for: .seconds(1.2))
        XCTAssertEqual(model.shown, ["Oats"])
        close(model, window)
        try await Task.sleep(for: .seconds(0.2))
        model.sheet = .logRecipe(Recipe(name: "Soup"))
        try await Task.sleep(for: .seconds(1.5))
        return model.shown.last
    }

    func testRecipeTappedWhileAnotherCloses() async throws {
        let last = try await lastShown { model, _ in model.sheet = nil }
        XCTAssertEqual(last, "Soup")
    }

    func testRecipeTappedWhileAnotherIsSwipedAway() async throws {
        let last = try await lastShown { _, window in window.rootViewController?.presentedViewController?.dismiss(animated: true) }
        XCTAssertEqual(last, "Soup")
    }

    func testAmountsSetByCaloriesCanBeMeasured() {
        XCTAssertEqual(CanopyUnit("g").measurable(53.76), 54)
        XCTAssertEqual(CanopyUnit("g").measurable(0.2), 1)
        XCTAssertEqual(CanopyUnit("g").measurable(0), 0)
        XCTAssertEqual(CanopyUnit("oz").measurable(3.3482), 3.3)
        XCTAssertEqual(CanopyUnit("fl oz.").measurable(7.96), 8)
        XCTAssertEqual(CanopyUnit("slice").measurable(1.37), 1.37)
    }

    func testOnlyNewFoodsCanChangeUnitWhileLogging() {
        func food(_ origin: CanopyFood.Origin) -> CanopyFood {
            CanopyFood(name: "Cheese", calories: 80, nutrients: [:], servingAmount: 21, servingUnit: "g", origin: origin)
        }
        XCTAssertTrue(food(.packaged).isNew)
        XCTAssertTrue(food(.estimate).isNew)
        XCTAssertFalse(food(.saved(UUID())).isNew)
        XCTAssertFalse(food(.logged(nil)).isNew)
        XCTAssertFalse(food(.recipe(Recipe(name: "Oats"))).isNew)
    }
}
