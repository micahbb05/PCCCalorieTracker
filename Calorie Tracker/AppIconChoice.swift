import SwiftUI
import UIKit

enum AppIconChoice: String, CaseIterable, Identifiable {
    case standard  // follows active theme: Ember → mocha, Slate → blue
    case pink      // always pink, persists through theme changes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "Standard"
        case .pink:     return "Pink"
        }
    }

    /// The alternate icon name to request from UIApplication for the given theme.
    func alternateIconName(for themeRaw: String) -> String? {
        switch self {
        case .standard:
            return themeRaw == AppThemeStyle.blueprint.rawValue ? "AppIconSlate" : nil
        case .pink:
            return "AppIconPink"
        }
    }
}

enum AppIconManager {
    static func apply(_ choice: AppIconChoice, themeRaw: String) {
        guard UIApplication.shared.supportsAlternateIcons else { return }
        let desired = choice.alternateIconName(for: themeRaw)
        guard UIApplication.shared.alternateIconName != desired else { return }
        UIApplication.shared.setAlternateIconName(desired)
    }
}
