import SwiftUI
import XCTest
@testable import Calorie_Tracker

@MainActor
final class CanopyPaletteTests: XCTestCase {
    func testContrastInBothAppearances() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            func check(_ foreground: Color, on background: Color, minimum: Double = 4.5,
                       line: UInt = #line) {
                let a = luminance(foreground, traits)
                let b = luminance(background, traits)
                let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
                XCTAssertGreaterThanOrEqual(ratio, minimum, "Appearance: \(style)", line: line)
            }

            check(.white, on: Canopy.head)
            check(Canopy.headSecondary, on: Canopy.head)
            check(Canopy.arc, on: Canopy.head, minimum: 3)
            check(.white, on: Canopy.button)
            check(Canopy.accent, on: Canopy.background)
            check(Canopy.pickedText, on: Canopy.picked)
            check(Canopy.Alpine.action, on: .white)
            check(Canopy.timerSecondary, on: Canopy.timerBackground)
        }
    }

    private func luminance(_ color: Color, _ traits: UITraitCollection) -> Double {
        let resolved = UIColor(color).resolvedColor(with: traits)
        var (r, g, b): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        XCTAssertTrue(resolved.getRed(&r, green: &g, blue: &b, alpha: nil))
        func linear(_ channel: CGFloat) -> Double {
            let c = Double(channel)
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }
}
