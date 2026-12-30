import SwiftUI
import XCTest
@testable import Calorie_Tracker

@MainActor
final class CanopyPaletteTests: XCTestCase {
    /// The launch screen can only use a color from the asset catalog, so it has its own copy of the header's.
    func testLaunchScreenMatchesTheHeader() throws {
        let launch = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "UILaunchScreen") as? [String: Any])
        let color = try XCTUnwrap(UIColor(named: XCTUnwrap(launch["UIColorName"] as? String)))
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            XCTAssertEqual(luminance(Color(uiColor: color), traits), luminance(CanopyPalette(.blue).head, traits), accuracy: 0.002)
        }
    }

    func testContrastInBothAppearances() {
        for theme in CanopyTheme.allCases {
            let colors = CanopyPalette(theme)
            for style in [UIUserInterfaceStyle.light, .dark] {
                let traits = UITraitCollection(userInterfaceStyle: style)
                func check(_ foreground: Color, on background: Color, over page: Color = .white, minimum: Double = 4.5,
                           line: UInt = #line) {
                    let a = luminance(foreground, traits)
                    let b = luminance(background, traits, over: page)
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
                for tint in tints(colors) { check(tint.text, on: tint.bar, over: colors.mealCard) }
                check(colors.alpine.action, on: .white)
                check(colors.timerSecondary, on: colors.timerBackground)
            }
        }
    }

    /// The headings of meals, and of search results, sit under each other.
    func testHeadingsAreToldApart() {
        for theme in CanopyTheme.allCases {
            let colors = CanopyPalette(theme)
            for style in [UIUserInterfaceStyle.light, .dark] {
                let traits = UITraitCollection(userInterfaceStyle: style)
                for group in [
                    [colors.breakfast, colors.lunch, colors.dinner, colors.snack],
                    [colors.bestMatch, colors.yourFoods, colors.restaurants, colors.commonFoods, colors.fromAI],
                ] {
                    for (index, tint) in group.enumerated() {
                        for (other, next) in group.enumerated().dropFirst(index + 1) {
                            let a = parts(tint.bar, traits, over: colors.mealCard), b = parts(next.bar, traits, over: colors.mealCard)
                            let distance = zip(a, b).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
                            XCTAssertGreaterThan(distance, 0.03, "\(theme.title), \(style == .dark ? "dark" : "light"), \(index) and \(other)")
                        }
                    }
                }
            }
        }
    }

    func testLatestPickWinsOnEveryDevice() throws {
        let phone = CanopyLook(theme: .init(name: "pink", at: 20), appearance: .init(name: "dark", at: 5))
        let pad = CanopyLook(theme: .init(name: "cocoa", at: 10), appearance: .init(name: "light", at: 30))
        let both = CanopyLook(theme: .init(name: "pink", at: 20), appearance: .init(name: "light", at: 30))
        XCTAssertEqual(CanopyLook.latest(phone, pad), both)
        XCTAssertEqual(CanopyLook.latest(pad, phone), both)
        // A device where nothing was picked, or on an older version, changes nothing.
        XCTAssertEqual(CanopyLook.latest(CanopyLook(), phone), phone)
        XCTAssertEqual(CanopyLook.latest(phone, nil), phone)
        // Picks from before the time was saved.
        let old = CanopyLook(theme: .init(name: "pink", at: 0)), other = CanopyLook(theme: .init(name: "cocoa", at: 0))
        XCTAssertEqual(CanopyLook.latest(old, other), CanopyLook.latest(other, old))
        XCTAssertEqual(try JSONDecoder().decode(CanopyLook.self, from: JSONEncoder().encode(both)), both)
    }

    private func tints(_ colors: CanopyPalette) -> [CanopyPalette.Tint] {
        [colors.breakfast, colors.lunch, colors.dinner, colors.snack,
         colors.bestMatch, colors.yourFoods, colors.restaurants, colors.commonFoods, colors.fromAI]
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

    /// Some colors are see-through, so what shows depends on the page under them.
    private func parts(_ color: Color, _ traits: UITraitCollection, over page: Color = .white) -> [CGFloat] {
        func channels(_ color: Color) -> (parts: [CGFloat], alpha: CGFloat) {
            var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            XCTAssertTrue(UIColor(color).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a))
            return ([r, g, b], a)
        }
        let top = channels(color)
        return zip(top.parts, channels(page).parts).map { $0 * top.alpha + $1 * (1 - top.alpha) }
    }

    private func luminance(_ color: Color, _ traits: UITraitCollection, over page: Color = .white) -> Double {
        let linear = parts(color, traits, over: page).map { channel in
            let c = Double(channel)
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }
}
