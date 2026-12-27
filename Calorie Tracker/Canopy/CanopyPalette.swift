import SwiftUI

/// Shared by the app, widgets and Watch. Keep brand colors independent of nutrient and warning colors.
enum Canopy {
    // Change the brand here. Light and dark pairs use the light value first.
    private static let primary: UInt32 = 0x1A2B58
    private static let secondaryOnPrimary: UInt32 = 0xB9C6E6
    private static let link: UInt32 = 0x2A5BD0
    private static let highlight: UInt32 = 0x9CC0FF

    static let head = color(primary, 0x1B2747)
    static let headSecondary = color(secondaryOnPrimary, 0xA9B7DA)
    static let headTrack = Color.white.opacity(0.16)
    static let arc = Color(rgb: highlight)
    /// Calories burned at rest, beside walking in the arc color and exercise in white.
    static let burnRest = Color(rgb: 0x6288DC)
    /// Calories slightly past the goal, and well past it. Stronger than carbs and fat, which sit below the arc.
    static let arcOverGoal = Color(rgb: 0xFFB454)
    static let arcWellOver = Color(rgb: 0xFF8A70)
    /// A number past its limit, dark enough to read on the page.
    static let overText = color(0xB45309, 0xFFB454)

    static let background = color(0xFFFFFF, 0x11141B)
    static let card = color(0xFFFFFF, 0x1A1F29)
    static let fill = color(0xF1F4F9, 0x222835)
    /// Behind each meal on a day's page.
    static let mealCard = color(0xF3F6FB, 0x1A1F29)
    static let ink = color(0x131A2B, 0xF1F4FA)
    static let darkInk = Color(rgb: 0xF1F4FA)
    static let servingText = color(0x103A80, highlight)
    static let secondary = color(0x5C6578, 0xA0A9BB)
    static let line = color(0xE6E9F0, 0x272D39)
    /// The same line for sheets that turn to glass when half open: see-through, so it blends with what is behind.
    static let glassLine = ink.opacity(0.1)
    /// Behind a food picked to log.
    static let picked = color(0xEAF1FE, 0x1B2740)
    /// The same on a card, where it needs to stand out more.
    static let pickedOnCard = color(0xDAE6FD, 0x22304F)
    static let pickedText = color(link, highlight)
    static let accent = color(link, 0x6190FA)
    /// Filled buttons with white labels; dark enough for them in both appearances.
    static let button = color(primary, 0x3B66D6)

    // The cooking timer and onboarding keep their own shades of the brand. Change these with it.
    static let timerBackground = Color(red: 0.10, green: 0.14, blue: 0.25)
    static let timerHighlight = Color(red: 0.61, green: 0.75, blue: 1)
    static let timerSecondary = Color(red: 0.73, green: 0.78, blue: 0.90)

    enum Alpine {
        static let sky = Color(red: 0.32, green: 0.47, blue: 0.70)
        static let horizon = Color(red: 1, green: 0.8, blue: 0.64)
        static let sun = Color(red: 1, green: 0.94, blue: 0.77)
        static let farRidge = Color(red: 0.51, green: 0.55, blue: 0.70)
        static let sunlitRidge = Color(red: 1, green: 0.84, blue: 0.74)
        static let nearRidge = Color(red: 0.32, green: 0.43, blue: 0.63)
        static let farForest = Color(red: 0.23, green: 0.34, blue: 0.52)
        static let nearForest = Color(red: 0.14, green: 0.24, blue: 0.42)
        static let healthSymbol = Color(red: 0.93, green: 0.10, blue: 0.30)
        static let action = Color(red: 0.10, green: 0.17, blue: 0.35)
    }

    static let protein = Color(rgb: 0x9CC0FF)
    static let carbs = Color(rgb: 0xF6CB80)
    /// Near carbs, but told apart when both show.
    static let netCarbs = Color(rgb: 0xE4E08A)
    static let fat = Color(rgb: 0xF3A6B4)
    static let other = Color(rgb: 0xA8DCC4)

    static func nutrient(_ key: String) -> Color {
        switch key {
        case "g_protein": return protein
        case "g_carbs": return carbs
        case "g_net_carbs": return netCarbs
        case "g_fat": return fat
        default: return other
        }
    }

    static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        #if os(watchOS)
        // Watch uses the same fixed header as the light iPhone appearance.
        Color(rgb: light)
        #else
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light) })
        #endif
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
