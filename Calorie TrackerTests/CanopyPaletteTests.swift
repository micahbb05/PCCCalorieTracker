import SwiftUI
import XCTest
@testable import Calorie_Tracker

@MainActor
final class CanopyPaletteTests: XCTestCase {
    func testContrastInBothAppearances() {
        for theme in CanopyTheme.allCases {
            let colors = CanopyPalette(theme)
            for style in [UIUserInterfaceStyle.light, .dark] {
                let traits = UITraitCollection(userInterfaceStyle: style)
                func check(_ foreground: Color, on background: Color, minimum: Double = 4.5,
                           line: UInt = #line) {
                    let a = luminance(foreground, traits)
                    let b = luminance(background, traits)
                    let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
                    XCTAssertGreaterThanOrEqual(ratio, minimum, "\(theme.title), \(style == .dark ? "dark" : "light")", line: line)
                }

                check(.white, on: colors.head)
                check(colors.headSecondary, on: colors.head)
                for bar in [colors.arc, colors.arcOverGoal, colors.arcWellOver, colors.carbs, colors.netCarbs, colors.fat, colors.other] {
                    check(bar, on: colors.head, minimum: 3)
                }
                check(.white, on: colors.button)
                for page in [colors.background, colors.mealCard, colors.fill] {
                    check(colors.ink, on: page, minimum: 7)
                    check(colors.secondary, on: page)
                    check(colors.accent, on: page)
                }
                check(colors.pickedText, on: colors.picked)
                check(colors.ink, on: colors.pickedOnCard)
                check(colors.servingText, on: colors.mealCard)
                check(colors.plainHeading, on: colors.plainBar)
                check(colors.alpine.action, on: .white)
                check(colors.timerSecondary, on: colors.timerBackground)
            }
        }
    }

    /// Protein, carbs and fat sit side by side, and a day past its goal sits beside the ones in it.
    func testColorsShownTogetherAreToldApart() {
        let traits = UITraitCollection(userInterfaceStyle: .light)
        for theme in CanopyTheme.allCases {
            let colors = CanopyPalette(theme)
            for group in [[colors.arc, colors.carbs, colors.fat], [colors.arc, colors.arcOverGoal, colors.arcWellOver]] {
                for (index, color) in group.enumerated() {
                    for next in group[(index + 1)...] {
                        let a = parts(color, traits), b = parts(next, traits)
                        let distance = zip(a, b).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
                        XCTAssertGreaterThan(distance, 0.16, theme.title)
                    }
                }
            }
        }
    }

    private func parts(_ color: Color, _ traits: UITraitCollection) -> [CGFloat] {
        var (r, g, b): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        UIColor(color).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: nil)
        return [r, g, b]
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
