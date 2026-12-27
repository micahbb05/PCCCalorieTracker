import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Calorie_Tracker

/// The rules around the on-device model. Its own reading is measured separately, on pictures.
final class OnDeviceNutritionReaderTests: XCTestCase {
    private let label = RecognizedNutritionText(rows: [
        "Honey Oat Granola", "Nutrition Facts", "8 servings per container", "Serving size 2/3 cup (55g)", "Amount per serving",
        "Calories 230", "% Daily Value*", "Total Fat 8g 10%", "Saturated Fat 1g 5%", "Trans Fat Og", "Sodium 160mg 7%",
        "Total Carbohydrate 37g 13%", "Dietary Fiber 4g 14%", "Total Sugars 12g", "Includes 10g Added Sugars 20%", "Protein 3g",
        "Vitamin D 2mcg 10% Calcium 260mg 20%", "2,000 calories a day is used for general nutrition advice.",
    ])
    private let chat = RecognizedNutritionText(rows: [
        "Here is an estimate:", "Calories: ~1,020 kcal", "Protein: ~48 g", "Carbs: ~100 g", "Fat: ~47 g",
    ])

    private func answer(_ calories: Double, _ protein: Double, _ carbs: Double, _ fat: Double) -> NutritionReading.Answer {
        .init(name: "Honey Oat Granola", servingAmount: 0.67, servingUnit: "cup", servingWeight: 55,
              calories: calories, protein: protein, carbs: carbs, fat: fat)
    }

    func testLabelKeepsEveryPrintedNutrientAndMatchesTheServersShape() throws {
        XCTAssertEqual(NutritionImageSorter.sort(label, isScreenshot: false), .label)
        let reading = try NutritionReading(label: answer(230, 3, 37, 8), text: label, prefersWeight: true)
        let result = try JSONDecoder().decode(AIFoodPhotoAnalysisResult.self, from: reading.json())
        XCTAssertEqual(result.mode, .nutritionLabel)
        let item = try XCTUnwrap(result.items.first)
        XCTAssertEqual(item.name, "Honey Oat Granola")
        XCTAssertEqual(item.servingAmount, 55)
        XCTAssertEqual(item.servingUnit, "g")
        XCTAssertEqual(item.nutrients, [
            "calories": 230, "g_protein": 3, "g_carbs": 37, "g_fat": 8, "g_saturated_fat": 1, "g_trans_fat": 0, "mg_sodium": 160,
            "g_fiber": 4, "g_sugar": 12, "g_added_sugar": 10, "mcg_vitamin_d": 2, "mg_calcium": 260,
        ])
        let household = try NutritionReading(label: answer(230, 3, 37, 8), text: label, prefersWeight: false)
        XCTAssertEqual(household.unit, "cup")
    }

    func testSmallLabelIsMarkedForTheMealCheck() {
        // The same label, in a picture much bigger than it.
        let small = RecognizedNutritionText(pieces: label.pieceRows.flatMap { $0 }, size: CGSize(width: 2400, height: 3200))
        XCTAssertEqual(NutritionImageSorter.sort(small, isScreenshot: false), NutritionImageSorter.smallLabel)
        XCTAssertEqual(NutritionImageSorter.sort(small, isScreenshot: true), .label)
    }

    func testMealsAreNoticedByTheirFoodOrTheirDishes() {
        XCTAssertFalse(MealCheck.showsMeal(["carton": 0.34, "food": 0.002, "tableware": 0.023, "drink": 0.002]))
        XCTAssertTrue(MealCheck.showsMeal(["food": 0.8]))
        XCTAssertTrue(MealCheck.showsMeal(["food": 0.01, "tableware": 0.9]))
        XCTAssertTrue(MealCheck.showsMeal(["drink": 0.7]))
    }

    func testAnyDisagreementGoesToTheServer() {
        for wrong in [answer(280, 3, 37, 8), answer(230, 5, 37, 8), answer(230, 3, 12, 8), answer(230, 3, 37, 1)] {
            XCTAssertThrowsError(try NutritionReading(label: wrong, text: label, prefersWeight: true))
        }
    }

    func testParagraphLabelReadsAcrossRows() throws {
        let text = RecognizedNutritionText(rows: [
            "Nutrition Facts Servings: 4, Serv. size: 3 slices (98g), Amount", "per serving: Calories 330, Total Fat 10g (10% DV), Sat. Fat 1g",
            "(5% DV), Trans Fat 0g, Cholest. 25mg (1% DV), Sodium", "70mg (9% DV), Total Carb. 57g (12% DV), Fiber 11g (4%",
            "DV), Total Sugars 9g (Incl. 2g Added Sugars, 7% DV), Protein", "4g, Vit. D (0% DV), Calcium (2% DV)",
        ])
        let reading = try NutritionReading(label: answer(330, 4, 57, 10), text: text, prefersWeight: true)
        XCTAssertEqual(reading.amount, 98)
        XCTAssertEqual(reading.nutrients["mg_sodium"], 70)
    }

    func testLabelWithAHiddenLineGoesToTheServer() {
        let rows = label.names.filter { !$0.hasPrefix("Saturated") }
        XCTAssertThrowsError(try NutritionReading(label: answer(230, 3, 37, 8), text: .init(rows: rows), prefersWeight: true))
        let short = rows + ["Not a significant source of saturated fat"]
        XCTAssertNoThrow(try NutritionReading(label: answer(230, 3, 37, 8), text: .init(rows: short), prefersWeight: true))
    }

    func testPackageColumnIsNeverTakenForOneServing() throws {
        func text(fiber: [String]) -> RecognizedNutritionText {
            .init(rows: ["Nutrition Facts", "Serving size 1 bar (86g)", "Per serving Per container", "Calories 230 460", "Total Fat 1g 2g",
                         "Saturated Fat 0g 0g", "Sodium 780mg 1560mg", "Total Carb. 41g 82g"] + fiber + ["Total Sugars 12g 24g", "Protein 13g 26g"])
        }
        let reading = try NutritionReading(label: answer(230, 13, 41, 1), text: text(fiber: ["Dietary Fiber 4g 8g"]), prefersWeight: true)
        XCTAssertEqual(reading.nutrients["g_fiber"], 4)
        XCTAssertThrowsError(try NutritionReading(label: answer(230, 13, 41, 1), text: text(fiber: ["Dietary Fiber", "8g"]), prefersWeight: true))
        XCTAssertThrowsError(try NutritionReading(label: answer(460, 26, 82, 2), text: text(fiber: ["Dietary Fiber 4g 8g"]), prefersWeight: true))
    }

    func testTotalWinsOverTheFoodsInIt() throws {
        let text = RecognizedNutritionText(rows: [
            "Eggs - 140 cal, 12g protein, 1g carbs, 10g fat", "Toast - 190 cal, 4g protein, 22g carbs, 9g fat",
            "Total: 330 cal | 16g protein | 23g carbs | 19g fat",
        ])
        XCTAssertNoThrow(try NutritionReading(stated: answer(330, 16, 23, 19), text: text, prefersWeight: true))
        XCTAssertThrowsError(try NutritionReading(stated: answer(140, 12, 1, 10), text: text, prefersWeight: true))
    }

    func testStatedNumbers() throws {
        XCTAssertEqual(NutritionImageSorter.sort(chat, isScreenshot: true), .statedNumbers)
        let reading = try NutritionReading(stated: answer(1020, 48, 100, 47), text: chat, prefersWeight: true)
        let result = try JSONDecoder().decode(AIFoodPhotoAnalysisResult.self, from: reading.json())
        XCTAssertTrue(result.hasStatedMacros)
        XCTAssertEqual(result.items.first?.calories, 1020)
    }

    func testPhotosOfTextRecipesAndMealsGoToTheServer() {
        func isServer(_ kind: NutritionImageSorter.Kind) -> Bool { if case .server = kind { true } else { false } }
        XCTAssertTrue(isServer(NutritionImageSorter.sort(chat, isScreenshot: false)))
        XCTAssertTrue(isServer(NutritionImageSorter.sort(.init(rows: ["COCA COLA"]), isScreenshot: false)))
        XCTAssertTrue(isServer(NutritionImageSorter.sort(.init(rows: [
            "Chili", "500 calories 30g protein 40g carbs 24g fat", "Ingredients", "2 cups beans", "1 lb beef", "1 tbsp oil",
        ]), isScreenshot: true)))
    }

    func testCaloriesBesideTheirRangeAreRead() throws {
        let text = RecognizedNutritionText(rows: [
            "What are the macros of this 232 g of prime rib", "680 calories", "Protein: 57 g", "Fat: 50 g", "Carbs: 0 g",
            "Realistic calorie range: 600-750 calories.", "The 232 g excludes any bone.",
        ])
        let reading = try NutritionReading(stated: answer(680, 57, 0, 50), text: text, prefersWeight: true)
        XCTAssertEqual(reading.amount, 232)
        XCTAssertEqual(reading.unit, "g")
    }

    func testTotalHeadingThatWrapsIsRead() throws {
        let text = RecognizedNutritionText(rows: [
            "Updated total - meatloaf, chicken and", "dumplings, and hashbrown casserole only:",
            "Calories: ~1,000", "Protein: 66 g", "Carbs: 74 g", "Fat: 49 g", "Actual portions may vary.",
        ])
        XCTAssertNoThrow(try NutritionReading(stated: answer(1000, 66, 74, 49), text: text, prefersWeight: true))
    }

    func testOneServingOfARecipeIsReadOnlyFromItsOwnNumbers() throws {
        let page = RecognizedNutritionText(rows: [
            "HIGH PROTEIN ELOTE DIP", "INGREDIENTS (5 servings)", "50g fat-free feta", "¼ cup cilantro", "MACROS PER SERVING",
            "(185g dip + 45g Protein Doritos)", "397 calories", "30g protein", "31g carbs", "17g fat",
        ])
        XCTAssertEqual(NutritionImageSorter.sort(page, isScreenshot: true), .server("recipe"))
        let serving = try XCTUnwrap(StatedText.servingPart(of: page))
        let reading = try NutritionReading(stated: answer(397, 30, 31, 17), text: serving, prefersWeight: true)
        XCTAssertEqual(reading.unit, "serving")
    }

    func testUnclearScreenshotsGoToTheServer() {
        let food = "is 600 calories, 30g protein, 60g carbs, 27g fat"
        for rows in [
            ["Burger " + food, "I only ate half of it"],
            ["Each slice " + food],
            ["Burger: 600-750 calories", "Protein 30g, carbs 60g, fat 27g"],
            ["Burger 600 calories", "Fries 400 calories", "30g protein, 60g carbs, 27g fat"],
            ["600 calories", "900 remaining", "30g protein, 60g carbs, 27g fat"],
        ] {
            XCTAssertThrowsError(try NutritionReading(stated: answer(600, 30, 60, 27), text: .init(rows: rows), prefersWeight: true), rows[0])
        }
    }

    func testShrinkingAScreenshotKeepsTheNoteThatItIsOne() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        func jpeg(_ properties: [CFString: Any]) throws -> Data {
            let data = NSMutableData()
            let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            return data as Data
        }
        for (properties, expected) in [(ScreenshotMark.properties, true), ([:], false)] {
            let prepared = try XCTUnwrap(AIJobImagePreparer.prepared(jpeg(properties))?.data)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(prepared as CFData, nil))
            XCTAssertEqual(ScreenshotMark.isScreenshot(source), expected)
        }
    }
}
