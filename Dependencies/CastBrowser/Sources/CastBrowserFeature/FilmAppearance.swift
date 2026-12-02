import Foundation

/// Preserve saved theme choices while following FadedAI's appearance by default.
public enum FilmAppearance: String, CaseIterable, Sendable {
    case followApp = "System", light = "Lyst", dark = "Mørk"

    public static let storageKey = "castbrowser.appearance"
    static let hostThemeKey = "appearance.theme"
    static let oledHostTheme = "OLED Sort"

    enum Palette: Equatable, Sendable {
        case cream, blue, oled
        var isDark: Bool { self != .cream }
    }

    public init(storedValue: String) {
        switch storedValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "lys", "lyst": self = .light
        case "mørk", "mørkt": self = .dark
        default: self = .followApp
        }
    }

    public var title: String {
        switch self {
        case .followApp: "Følg appen"
        case .light: "Lyst"
        case .dark: "Mørkt"
        }
    }

    public func usesDarkAppearance(appIsDark: Bool) -> Bool {
        switch self {
        case .followApp: appIsDark
        case .light: false
        case .dark: true
        }
    }

    func palette(appIsDark: Bool, hostTheme: String) -> Palette {
        guard usesDarkAppearance(appIsDark: appIsDark) else { return .cream }
        return self == .followApp && hostTheme == Self.oledHostTheme ? .oled : .blue
    }
}
