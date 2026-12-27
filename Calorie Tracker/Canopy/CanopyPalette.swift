import Observation
import SwiftUI

/// The colors picked in Settings, under Appearance.
enum CanopyTheme: String, CaseIterable, Identifiable {
    case blue, lagoon, cocoa, pink, evergreen

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

/// Holds the picked theme. Any view that uses a `Canopy` color follows it, without being told.
@Observable
final class CanopyThemeStore {
    static let shared = CanopyThemeStore()
    static let key = "canopyTheme"
    /// Shared with the widgets. The Watch keeps its own copy, sent from the iPhone.
    static let defaults = UserDefaults(suiteName: "group.Micah.Calorie-Tracker") ?? .standard

    private(set) var palette: CanopyPalette
    var theme: CanopyTheme { palette.theme }

    private init() { palette = Self.saved }

    func pick(_ theme: CanopyTheme) {
        guard theme != self.theme else { return }
        Self.defaults.set(theme.rawValue, forKey: Self.key)
        palette = Self.palette(theme)
    }

    private static let palettes = Dictionary(uniqueKeysWithValues: CanopyTheme.allCases.map { ($0, CanopyPalette($0)) })
    static func palette(_ theme: CanopyTheme) -> CanopyPalette { palettes[theme]! }
    private static var saved: CanopyPalette { palette(defaults.string(forKey: key).flatMap(CanopyTheme.init) ?? .blue) }

    private static let isExtension = Bundle.main.bundleURL.pathExtension == "appex"
    /// Widgets stay running after the app changes the theme, so they read it again each time.
    static var current: CanopyPalette { isExtension ? saved : shared.palette }
}

/// The picked theme's colors. Shared by the app, widgets and Watch.
@dynamicMemberLookup
enum Canopy {
    static subscript<Value>(dynamicMember color: KeyPath<CanopyPalette, Value>) -> Value {
        CanopyThemeStore.current[keyPath: color]
    }

    static func nutrient(_ key: String) -> Color { CanopyThemeStore.current.nutrient(key) }

    static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        #if os(watchOS)
        // Watch uses the same fixed header as the light iPhone appearance.
        Color(rgb: light)
        #else
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light) })
        #endif
    }
}

/// One theme's colors. A class so that reading one color doesn't copy the rest.
final class CanopyPalette {
    /// What sets a theme apart. The grays, cards and lines are mixed from these.
    private struct Seed {
        let head: UInt32, headDark: UInt32, headSecondary: UInt32, arc: UInt32
        let accent: UInt32, accentDark: UInt32, buttonDark: UInt32
        // Changed only where the theme's own color would be mistaken for one of these.
        var overGoal: UInt32 = 0xFFB454, wellOver: UInt32 = 0xFF8A70
        var carbs: UInt32 = 0xF6CB80, netCarbs: UInt32 = 0xE4E08A, fat: UInt32 = 0xF3A6B4, other: UInt32 = 0xA8DCC4

        init(_ theme: CanopyTheme) {
            switch theme {
            case .blue:
                (head, headDark, headSecondary, arc) = (0x1A2B58, 0x1B2747, 0xB9C6E6, 0x9CC0FF)
                (accent, accentDark, buttonDark) = (0x2A5BD0, 0x6190FA, 0x3B66D6)
            case .lagoon:
                (head, headDark, headSecondary, arc) = (0x0B4A57, 0x0F3841, 0xB3D9DD, 0x7FE3E6)
                (accent, accentDark, buttonDark) = (0x00707E, 0x45C3CE, 0x0B7E8C)
            case .cocoa:
                (head, headDark, headSecondary, arc) = (0x412E26, 0x342822, 0xDCCABF, 0xF2CFB2)
                (accent, accentDark, buttonDark) = (0x8A5030, 0xDFA27C, 0x8F5535)
                (carbs, netCarbs) = (0xC3DE98, 0x9CC873)
            case .pink:
                (head, headDark, headSecondary, arc) = (0x7D1746, 0x571836, 0xF2C0D6, 0xFFB0D3)
                (accent, accentDark, buttonDark) = (0xC2246C, 0xF779B1, 0xC2246C)
                (overGoal, wellOver, fat) = (0xFFC457, 0xFF7D4A, 0xC9B8FF)
            case .evergreen:
                (head, headDark, headSecondary, arc) = (0x12452F, 0x13352A, 0xB5D8C5, 0x8CE3B4)
                (accent, accentDark, buttonDark) = (0x1A774C, 0x4FC68D, 0x1F7D51)
                other = 0xA9CBF5
            }
        }
    }

    let theme: CanopyTheme

    let head, headSecondary, arc: Color
    let headTrack = Color.white.opacity(0.16)
    /// Calories burned at rest, beside walking in the arc color and exercise in white.
    let burnRest: Color
    /// Calories slightly past the goal, and well past it. Stronger than carbs and fat, which sit below the arc.
    let arcOverGoal, arcWellOver: Color
    /// A number past its limit, dark enough to read on the page.
    let overText = Canopy.color(0xB45309, 0xFFB454)

    let background, card, fill: Color
    /// Behind each meal on a day's page.
    let mealCard: Color
    let ink, darkInk, servingText, secondary, line: Color
    /// The same line for sheets that turn to glass when half open: see-through, so it blends with what is behind.
    let glassLine: Color
    /// Behind a food picked to log.
    let picked: Color
    /// The same on a card, where it needs to stand out more.
    let pickedOnCard: Color
    let pickedText, accent: Color
    /// Filled buttons with white labels; dark enough for them in both appearances.
    let button: Color
    /// A card's heading that isn't a meal's.
    let plainBar, plainHeading: Color

    // The Live Activity has a fixed background.
    let timerBackground, timerHighlight, timerSecondary: Color

    let protein, carbs, netCarbs, fat, other: Color

    let alpine: Landscape

    /// The mountains in setup.
    struct Landscape {
        let sky, farRidge, nearRidge, farForest, nearForest, action: Color
        let horizon = Color(red: 1, green: 0.8, blue: 0.64)
        let sun = Color(red: 1, green: 0.94, blue: 0.77)
        let sunlitRidge = Color(red: 1, green: 0.84, blue: 0.74)
        let healthSymbol = Color(red: 0.93, green: 0.10, blue: 0.30)
    }

    init(_ theme: CanopyTheme) {
        self.theme = theme
        let seed = Seed(theme), isBlue = theme == .blue
        /// `part` of one color over another.
        func mix(_ color: UInt32, _ part: Double, _ base: UInt32) -> UInt32 {
            [16, 8, 0].reduce(0) { mixed, shift in
                let a = Double((color >> UInt32(shift)) & 0xFF), b = Double((base >> UInt32(shift)) & 0xFF)
                return mixed | UInt32((a * part + b * (1 - part)).rounded()) << UInt32(shift)
            }
        }
        /// Blue was picked by hand. The others follow the same steps from their own colors.
        func pair(_ blue: (UInt32, UInt32), _ light: UInt32, _ dark: UInt32) -> Color {
            isBlue ? Canopy.color(blue.0, blue.1) : Canopy.color(light, dark)
        }
        let (head, dark, soft, arc, accent, accentDark) = (seed.head, seed.headDark, seed.headSecondary, seed.arc, seed.accent, seed.accentDark)

        self.head = Canopy.color(head, dark)
        headSecondary = pair((0xB9C6E6, 0xA9B7DA), soft, mix(soft, 0.88, dark))
        self.arc = Color(rgb: arc)
        burnRest = Color(rgb: isBlue ? 0x6288DC : mix(arc, 0.55, head))
        arcOverGoal = Color(rgb: seed.overGoal)
        arcWellOver = Color(rgb: seed.wellOver)

        background = pair((0xFFFFFF, 0x11141B), 0xFFFFFF, mix(dark, 0.17, 0x0F0F10))
        card = pair((0xFFFFFF, 0x1A1F29), 0xFFFFFF, mix(dark, 0.24, 0x1B1C1E))
        fill = pair((0xF1F4F9, 0x222835), mix(accent, 0.06, 0xFAFAFA), mix(dark, 0.32, 0x25262A))
        mealCard = pair((0xF3F6FB, 0x1A1F29), mix(accent, 0.05, 0xFFFFFF), mix(dark, 0.24, 0x1B1C1E))
        let ink = pair((0x131A2B, 0xF1F4FA), mix(head, 0.18, 0x121316), 0xF3F4F7)
        self.ink = ink
        darkInk = Color(rgb: isBlue ? 0xF1F4FA : 0xF3F4F7)
        servingText = pair((0x103A80, arc), mix(accent, 0.5, head), arc)
        secondary = pair((0x5C6578, 0xA0A9BB), mix(head, 0.2, 0x666970), mix(soft, 0.25, 0xA2A4A9))
        line = pair((0xE6E9F0, 0x272D39), mix(accent, 0.05, 0xEAEAEC), mix(dark, 0.3, 0x2C2D31))
        glassLine = ink.opacity(0.1)
        picked = pair((0xEAF1FE, 0x1B2740), mix(accent, 0.1, 0xFFFFFF), mix(accentDark, 0.2, 0x1A1B1D))
        pickedOnCard = pair((0xDAE6FD, 0x22304F), mix(accent, 0.17, 0xFFFFFF), mix(accentDark, 0.26, 0x1A1B1D))
        pickedText = Canopy.color(accent, arc)
        self.accent = Canopy.color(accent, accentDark)
        button = Canopy.color(head, seed.buttonDark)
        plainBar = pair((0xE3E8F1, 0x272D3A), mix(accent, 0.09, 0xEBEBED), mix(dark, 0.35, 0x2A2C30))
        plainHeading = pair((0x46516A, 0xC9D2E6), mix(head, 0.35, 0x54565D), mix(soft, 0.4, 0xCDCFD4))

        timerBackground = isBlue ? Color(red: 0.10, green: 0.14, blue: 0.25) : Color(rgb: dark)
        timerHighlight = isBlue ? Color(red: 0.61, green: 0.75, blue: 1) : Color(rgb: arc)
        timerSecondary = isBlue ? Color(red: 0.73, green: 0.78, blue: 0.90) : Color(rgb: soft)

        protein = Color(rgb: arc)
        carbs = Color(rgb: seed.carbs)
        // Near carbs, but told apart when both show.
        netCarbs = Color(rgb: seed.netCarbs)
        fat = Color(rgb: seed.fat)
        other = Color(rgb: seed.other)

        /// From the header's color at 0 to the arc's at 1.
        func hill(_ part: Double) -> Color { Color(rgb: mix(arc, part, head)) }
        alpine = isBlue
            ? Landscape(
                sky: Color(red: 0.32, green: 0.47, blue: 0.70), farRidge: Color(red: 0.51, green: 0.55, blue: 0.70),
                nearRidge: Color(red: 0.32, green: 0.43, blue: 0.63), farForest: Color(red: 0.23, green: 0.34, blue: 0.52),
                nearForest: Color(red: 0.14, green: 0.24, blue: 0.42), action: Color(red: 0.10, green: 0.17, blue: 0.35)
            )
            : Landscape(
                sky: hill(0.5), farRidge: hill(0.55), nearRidge: hill(0.4), farForest: hill(0.25), nearForest: hill(0.11),
                action: Color(rgb: head)
            )
    }

    func nutrient(_ key: String) -> Color {
        switch key {
        case "g_protein": protein
        case "g_carbs": carbs
        case "g_net_carbs": netCarbs
        case "g_fat": fat
        default: other
        }
    }
}

extension Color {
    init(rgb: UInt32) {
        self.init(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}

#if !os(watchOS)
extension UIColor {
    fileprivate nonisolated convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }
}
#endif
