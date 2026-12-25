import UIKit
import XCTest
@testable import Calorie_Tracker

@MainActor
final class SharedImageFingerprintTests: XCTestCase {
    func testMatchesScreenshotAfterShareExtensionReencoding() throws {
        for dark in [false, true] {
            let image = screenshot(calories: 420, dark: dark)
            let original = try fingerprint(image.pngData())
            let shared = try fingerprint(resized(image, maxSide: 2000).jpegData(compressionQuality: 0.82))
            XCTAssertTrue(original.matches(shared))
        }
    }

    func testDoesNotMatchDifferentOrScrolledScreenshots() throws {
        let original = try fingerprint(screenshot(calories: 420).pngData())
        let other = try fingerprint(screenshot(calories: 610, food: "Chicken burrito bowl").pngData())
        let otherNumbers = try fingerprint(screenshot(calories: 610).pngData())
        let scrolled = try fingerprint(screenshot(calories: 420, offset: 300).pngData())
        XCTAssertFalse(original.matches(other))
        XCTAssertFalse(original.matches(otherNumbers))
        XCTAssertFalse(original.matches(scrolled))
    }

    private func fingerprint(_ data: Data?) throws -> SharedImageFingerprint {
        try XCTUnwrap(SharedImageFingerprint(imageData: XCTUnwrap(data)))
    }

    private func screenshot(calories: Int, food: String = "Greek yogurt", offset: CGFloat = 0, dark: Bool = false) -> UIImage {
        let size = CGSize(width: 1206, height: 2622)
        return renderer(size).image { context in
            (dark ? UIColor.black : .white).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let lines = ["Nutrition estimate", food, "Calories: \(calories) kcal", "Protein: \(calories / 12) g",
                         "Carbs: \(calories / 9) g", "Fat: \(calories / 30) g", "Serving size 1 bowl"]
            for (index, line) in lines.enumerated() {
                line.draw(at: CGPoint(x: 80, y: 400 + CGFloat(index) * 170 - offset), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 64),
                    .foregroundColor: dark ? UIColor.white : UIColor.black,
                ])
            }
        }
    }

    private func resized(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let scale = maxSide / max(image.size.width, image.size.height)
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        return renderer(size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    private func renderer(_ size: CGSize) -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format)
    }
}
