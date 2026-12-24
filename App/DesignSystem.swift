import SwiftUI
import CastBrowserFeature

enum FadedTheme: String, CaseIterable, Identifiable {
    case faded = "Faded"
    case oled = "OLED Sort"
    case day = "Dag"
    case normal = "Normal"

    var id: Self { self }
    var colorScheme: ColorScheme { self == .day || self == .normal ? .light : .dark }

    static func migrateIfNeeded(_ defaults: UserDefaults = .standard, domain: String? = Bundle.main.bundleIdentifier) {
        guard let domain,
              let saved = defaults.persistentDomain(forName: domain) else { return }
        let mode = saved[AppStorageKeys.appearanceMode] as? String
        // Day used to be both a palette and an appearance override. Keep the look,
        // but let the explicit light/dark control be the only appearance override.
        if saved[AppStorageKeys.appearanceTheme] as? String == day.rawValue {
            if mode == nil || mode == FadedAppearance.system.rawValue {
                defaults.set(FadedAppearance.light.rawValue, forKey: AppStorageKeys.appearanceMode)
            }
            defaults.set(faded.rawValue, forKey: AppStorageKeys.appearanceTheme)
            return
        }
        guard saved[AppStorageKeys.appearanceTheme] == nil else { return }
        let legacyOLED = saved[AppStorageKeys.spacesTheme] as? String == oled.rawValue
        let legacyMode: FadedAppearance?
        if saved[AppStorageKeys.appFollowSystemAppearance] as? Bool == false,
           let legacyDark = saved[AppStorageKeys.appManualDarkMode] as? Bool {
            legacyMode = legacyDark ? .dark : .light
        } else {
            legacyMode = nil
        }
        if legacyOLED || legacyMode != nil {
            defaults.set((legacyOLED ? oled : faded).rawValue, forKey: AppStorageKeys.appearanceTheme)
        }
        if mode == nil, let legacyMode {
            defaults.set(legacyMode.rawValue, forKey: AppStorageKeys.appearanceMode)
        }
    }
}

enum FadedAppearance: String, CaseIterable {
    case normal = "Normal"
    case system = "Følg system"
    case dark = "Altid mørk"
    case light = "Altid lys"

    var title: String {
        switch self {
        case .normal: "Normal"
        case .light: "Light"
        case .dark: "Dark"
        case .system: "Følg iPhone"
        }
    }

    func preferredScheme(for theme: FadedTheme) -> ColorScheme? {
        switch self {
        case .system: nil
        case .dark: .dark
        case .light, .normal: .light
        }
    }

    func resolve(theme: FadedTheme, system: ColorScheme) -> FadedTheme {
        if self == .normal { return .normal }
        if (preferredScheme(for: theme) ?? system) == .light { return .day }
        return theme == .oled ? .oled : .faded
    }
}

// 20E (Plan 5, kort 022): farvenuance som @AppStorage-værdi. Nøglen bor
// her som en udvidelse, fordi AppStorageKeys.swift ikke er en del af
// denne gruppes filer; navnet og værdien er den aftalte "appearance.hue".
extension AppStorageKeys {
    static var appearanceHue: String { "appearance.hue" }
}

/// Standarden 0 grader er præcis det nuværende, godkendte blå→lilla-
/// forløb. Skyderen i Indstillinger forskubber kun nuancen omkring det
/// udgangspunkt via hueRotation — ingen nye temaer eller farver indføres.
enum FadedAppearanceHue {
    static let standard: Double = 0
    static let range: ClosedRange<Double> = -60...60
}

// 20A-undtagelse (dokumenteret ved sweepet): Color(red:)-literalerne i
// FadedColors og FadedBrand HERUNDER er selve de fælles tokens, som alle
// skærmflader skal bruge — de er definitionerne, ikke skærm-krom, der
// duplikerer dem. Det samme gælder FadedBackground.Variant.accent og de
// faste variantflader længere nede: de er variantens identitetsfarver
// (indhold), ikke baggrunds-krom. Derfor erstattes de ikke med sig selv.
enum FadedColors {
    static let deep = Color(red: 13 / 255, green: 14 / 255, blue: 18 / 255)
    static let gradientEnd = Color(red: 18 / 255, green: 19 / 255, blue: 26 / 255)
    static let card = Color(red: 23 / 255, green: 24 / 255, blue: 31 / 255)
    static let raised = Color(red: 30 / 255, green: 31 / 255, blue: 41 / 255)
    static let border = Color(red: 42 / 255, green: 44 / 255, blue: 58 / 255)
    static let text = Color(red: 242 / 255, green: 242 / 255, blue: 237 / 255)
    static let secondary = Color(red: 168 / 255, green: 171 / 255, blue: 184 / 255)
    static let muted = Color(red: 107 / 255, green: 110 / 255, blue: 125 / 255)
    static let babyBlue = Color(red: 168 / 255, green: 216 / 255, blue: 255 / 255)
    static let lime = Color(red: 144 / 255, green: 213 / 255, blue: 255 / 255)
    static let cyan = Color(red: 63 / 255, green: 232 / 255, blue: 255 / 255)
    static let purple = Color(red: 183 / 255, green: 140 / 255, blue: 255 / 255)
    static let green = Color(red: 74 / 255, green: 222 / 255, blue: 128 / 255)
    static let coral = Color(red: 255 / 255, green: 107 / 255, blue: 74 / 255)
    static let dayCanvas = Color(red: 251 / 255, green: 245 / 255, blue: 229 / 255)
    static let dayCard = Color(red: 255 / 255, green: 251 / 255, blue: 240 / 255)
    static let dayRaised = Color(red: 240 / 255, green: 232 / 255, blue: 210 / 255)
    static let dayBorder = Color(red: 213 / 255, green: 204 / 255, blue: 179 / 255)
    static let dayText = Color(red: 18 / 255, green: 49 / 255, blue: 39 / 255)
    static let daySecondary = Color(red: 69 / 255, green: 86 / 255, blue: 73 / 255)
    static let dayBlue = Color(red: 28 / 255, green: 87 / 255, blue: 64 / 255)
    static let dayTeal = Color(red: 25 / 255, green: 85 / 255, blue: 62 / 255)
    static let dayViolet = Color(red: 158 / 255, green: 59 / 255, blue: 15 / 255)
    static let dayGreen = Color(red: 21 / 255, green: 106 / 255, blue: 65 / 255)
    static let dayAmber = Color(red: 139 / 255, green: 66 / 255, blue: 21 / 255)
    static let dayAction = Color(red: 255 / 255, green: 169 / 255, blue: 102 / 255)
    static let dayCoralText = Color(red: 154 / 255, green: 44 / 255, blue: 23 / 255)
    static let privateGlow = Color(red: 23 / 255, green: 18 / 255, blue: 31 / 255)
    static let sunset = Color(red: 26 / 255, green: 20 / 255, blue: 16 / 255)
    static let terminal = Color(red: 10 / 255, green: 10 / 255, blue: 14 / 255)
    static let daylightWindow = Color(red: 242 / 255, green: 195 / 255, blue: 95 / 255)
    static let officeInk = Color(red: 26 / 255, green: 26 / 255, blue: 46 / 255)
    static let officePaper = Color(red: 255 / 255, green: 248 / 255, blue: 231 / 255)
    static let officeWorkers = [
        Color(red: 124 / 255, green: 108 / 255, blue: 242 / 255),
        Color(red: 233 / 255, green: 169 / 255, blue: 46 / 255),
        Color(red: 47 / 255, green: 185 / 255, blue: 138 / 255),
        Color(red: 224 / 255, green: 96 / 255, blue: 126 / 255),
        Color(red: 138 / 255, green: 143 / 255, blue: 152 / 255),
        Color(red: 61 / 255, green: 143 / 255, blue: 232 / 255),
        Color(red: 232 / 255, green: 132 / 255, blue: 58 / 255),
        Color(red: 47 / 255, green: 175 / 255, blue: 194 / 255)
    ]
}

struct FadedPalette {
    var theme: FadedTheme = .faded
    var isNormal: Bool { theme == .normal }
    var isDark: Bool { theme == .faded || theme == .oled }
    var sunset: Color { Color(red: 1, green: 0.58, blue: 0.29) }
    var notebookAction: Color { Color(red: 0.73, green: 0.25, blue: 0.055) }
    var iris: Color { isNormal ? text : isDark ? FadedBoardTheme.accent : FadedColors.dayTeal }
    var onIris: Color { isDark ? Color(red: 0.07, green: 0.08, blue: 0.19) : .white }
    var background: Color {
        switch theme {
        case .faded: FadedBrand.canvas
        case .oled: .black
        case .normal: Color(red: 255 / 255, green: 242 / 255, blue: 219 / 255)
        case .day: FadedColors.dayCanvas
        }
    }
    var card: Color { isNormal ? Color(red: 255 / 255, green: 249 / 255, blue: 235 / 255) : theme == .faded ? FadedBrand.panel : isDark ? FadedColors.card : FadedColors.dayCard }
    var raised: Color { isNormal ? Color(red: 246 / 255, green: 228 / 255, blue: 201 / 255) : theme == .faded ? FadedBrand.raised : isDark ? FadedColors.raised : FadedColors.dayRaised }
    var border: Color { isNormal ? Color(red: 212 / 255, green: 188 / 255, blue: 153 / 255) : theme == .faded ? FadedBrand.border : isDark ? FadedColors.border : FadedColors.dayBorder }
    var text: Color { isNormal ? Color(red: 13 / 255, green: 39 / 255, blue: 66 / 255) : theme == .faded ? FadedBrand.text : isDark ? FadedColors.text : FadedColors.dayText }
    var secondary: Color { isNormal ? Color(red: 61 / 255, green: 78 / 255, blue: 94 / 255) : theme == .faded ? FadedBrand.secondary : isDark ? FadedColors.secondary : FadedColors.daySecondary }
    var muted: Color { theme == .faded ? FadedBrand.secondary : !isDark ? secondary : FadedColors.secondary }
    var lime: Color { isNormal ? Color(red: 160 / 255, green: 59 / 255, blue: 11 / 255) : theme == .faded ? FadedBrand.mint : isDark ? FadedColors.lime : FadedColors.dayBlue }
    var cyan: Color { isNormal ? Color(red: 23 / 255, green: 67 / 255, blue: 103 / 255) : isDark ? FadedColors.cyan : FadedColors.dayTeal }
    var purple: Color { isNormal ? Color(red: 157 / 255, green: 59 / 255, blue: 14 / 255) : isDark ? FadedColors.purple : FadedColors.dayViolet }
    var green: Color { theme == .faded ? FadedBrand.phone : isDark ? FadedColors.green : FadedColors.dayGreen }
    var coral: Color { theme == .faded ? FadedBrand.destructive : isDark ? FadedColors.coral : FadedColors.dayCoralText }
    var coralText: Color { coral }
    var warning: Color { isDark ? .yellow : FadedColors.dayAmber }
    var actionFill: Color { isNormal ? sunset : isDark ? cyan : FadedColors.dayAction }

    // Fields have an opaque base even when their parent is glass or a live image.
    var inputFill: Color { isDark ? raised : card }
    var inputFocus: Color { cyan }
    func controlBorder(focused: Bool, increasedContrast: Bool) -> Color {
        if focused { return inputFocus }
        return increasedContrast ? text : secondary.opacity(isDark ? 0.62 : 0.68)
    }
    func supportingText(increasedContrast: Bool) -> Color {
        increasedContrast ? text : secondary
    }
}

enum FadedBrand {
    static let canvas = Color(red: 6 / 255, green: 12 / 255, blue: 23 / 255)
    static let panel = Color(red: 15 / 255, green: 29 / 255, blue: 61 / 255)
    static let raised = Color(red: 29 / 255, green: 47 / 255, blue: 83 / 255)
    static let border = Color(red: 206 / 255, green: 217 / 255, blue: 237 / 255, opacity: 0.15)
    static let text = Color(red: 245 / 255, green: 247 / 255, blue: 247 / 255)
    static let secondary = Color(red: 192 / 255, green: 203 / 255, blue: 219 / 255)
    static let actionText = Color(red: 6 / 255, green: 28 / 255, blue: 36 / 255)
    static let sky = Color(red: 157 / 255, green: 205 / 255, blue: 255 / 255)
    // Kept as a source-compatible token for existing controls; the brand is now blue.
    static let mint = sky
    static let blue = Color(red: 69 / 255, green: 150 / 255, blue: 251 / 255)
    static let phone = Color(red: 94 / 255, green: 231 / 255, blue: 139 / 255)
    static let pc = Color(red: 129 / 255, green: 190 / 255, blue: 255 / 255)
    static let destructive = Color(red: 255 / 255, green: 114 / 255, blue: 98 / 255)

    // Keep existing surfaces stable. New themed controls may provide their own endpoints.
    static func accentGradient(from start: Color, to end: Color) -> LinearGradient {
        LinearGradient(colors: [start, end], startPoint: .top, endPoint: .bottom)
    }
    static let gradient = LinearGradient(
        colors: [Color(red: 0.32, green: 0.91, blue: 1), Color(red: 0.54, green: 0.73, blue: 1),
                 Color(red: 0.72, green: 0.65, blue: 1)],
        startPoint: .leading, endPoint: .trailing)
}

private struct FadedPaletteKey: EnvironmentKey {
    static let defaultValue = FadedPalette()
}

extension EnvironmentValues {
    var fadedPalette: FadedPalette {
        get { self[FadedPaletteKey.self] }
        set { self[FadedPaletteKey.self] = newValue }
    }

    var fadedLookPreset: V0LookPreset? {
        get { self[FadedLookPresetKey.self] }
        set { self[FadedLookPresetKey.self] = newValue }
    }
}

private struct FadedLookPresetKey: EnvironmentKey {
    static let defaultValue: V0LookPreset? = nil
}

enum FadedSpacing {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let edge: CGFloat = 16
    static let l: CGFloat = 20
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 40
    static let huge: CGFloat = 48

    static let section = m
    static let action = l
}

enum FadedRadius {
    static let small: CGFloat = 11
    static let medium: CGFloat = 14
    static let card: CGFloat = 20
    static let hero: CGFloat = 26
    static let media = hero
    static let primary: CGFloat = 14
}

enum FadedTypography {
    static let title = Font.system(.title2).bold()
    static let section = Font.system(.title3).weight(.semibold)
    static let action = Font.system(.subheadline).weight(.semibold)
    static let body = Font.system(.body)
    static let code = Font.system(.footnote, design: .monospaced)
    static let number = Font.system(.body, design: .monospaced).monospacedDigit()
}

struct FadedBackground: View {
    enum Variant: Equatable {
        case standard, privateChat, village, terminal, agents, arcade, clips, studio, conversation, pages
        var accent: Color {
            switch self {
            case .standard: return FadedBrand.blue
            case .privateChat: return Color(red: 0.63, green: 0.40, blue: 0.96)
            case .village: return Color(red: 0.43, green: 0.72, blue: 0.78)
            case .terminal: return Color(red: 0.42, green: 0.78, blue: 0.98)
            case .agents: return Color(red: 0.23, green: 0.52, blue: 1)
            case .arcade: return Color(red: 0.75, green: 0.39, blue: 1)
            case .clips: return Color(red: 0.88, green: 0.50, blue: 0.45)
            case .studio: return Color(red: 0.51, green: 0.45, blue: 1)
            case .conversation: return Color(red: 0.31, green: 0.64, blue: 1)
            case .pages: return Color(red: 0.29, green: 0.71, blue: 0.85)
            }
        }
    }

    var variant: Variant = .standard
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @Environment(\.colorSchemeContrast) private var surfaceContrast
    @Environment(\.fadedPalette) private var palette
    @Environment(\.fadedLookPreset) private var lookPreset
    // 20E: brugerens farvenuance. Kun .faded-temaets forløb roteres —
    // Dag og OLED beholder deres faste flader uændret.
    @AppStorage(AppStorageKeys.appearanceHue) private var appearanceHue = FadedAppearanceHue.standard

    private var hueShift: Double {
        palette.theme == .faded ? appearanceHue - FadedAppearanceHue.standard : 0
    }

    private var surface: Color {
        switch (palette.theme, variant) {
        case (.oled, _): .black
        case (.day, _), (.normal, _): palette.background
        case (.faded, .standard): palette.background
        case (.faded, .privateChat): Color(red: 0.052, green: 0.043, blue: 0.095)
        case (.faded, .village): Color(red: 0.12, green: 0.17, blue: 0.25)
        case (.faded, .terminal), (.faded, .arcade), (.faded, .clips),
             (.faded, .studio), (.faded, .conversation): palette.background
        default: palette.background
        }
    }

    @ViewBuilder private var baseLayer: some View {
        if opaque {
            // Plan 4 runde E (20A/20D): ved reduceret gennemsigtighed
            // erstattes det lagdelte blå→lilla forløb af variantens
            // faste, ugennemsigtige flade — samme farveidentitet, men
            // intet indhold skal kunne skinne igennem baggrunden.
            surface
        } else if palette.isNormal {
            LinearGradient(stops: [
                .init(color: palette.sunset.opacity(0.35), location: 0),
                .init(color: palette.background, location: 0.36),
                .init(color: palette.card, location: 1)
            ], startPoint: .top, endPoint: .bottom)
        } else if palette.theme == .faded && variant == .standard {
            // Visuel runde (22.12.2026): boardsenes samlede blå-til-lilla
            // skærmforløb som fælles baggrund for .faded-temaet. Dag, OLED
            // og områdevarianterne beholder deres hidtidige flader uændret.
            FadedBoardTheme.screenGradient
        } else if palette.theme == .faded {
            // Færdiggørelsesrunde (22.12.2026): board-forløbet nu også under
            // områdevarianterne (landsby, terminal, arkade, klip, studie,
            // samtale, agenter, sider, privat chat) i .faded-temaet.
            // Variantens egen overfladefarve lægges tonet ovenpå, så hver
            // variant beholder sin identitet, mens det samlede blå-til-lilla
            // forløb går igennem. Dag og OLED er bevidst urørte, og
            // tekstur-, preset- og kontrast-overlagene ovenfor gælder
            // fortsat uændret.
            ZStack {
                FadedBoardTheme.screenGradient
                surface.opacity(variant == .terminal ? 0.56 : 0.26)
            }
        } else {
            surface
        }
    }

    var body: some View {
        baseLayer
            .overlay {
                if palette.theme != .oled {
                    LinearGradient(colors: [palette.text.opacity(0.025), .clear],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            .overlay {
                if palette.theme == .faded && !opaque && surfaceContrast != .increased &&
                    (variant == .village || variant == .terminal || variant == .arcade) { texture }
            }
            .overlay {
                if let lookPreset, palette.theme == .faded && variant == .standard {
                    lookPreset.background(in: palette)
                }
            }
            .overlay {
                // Presets keep their pattern, but must not swallow the motion setting.
                // Runde E (20D): systemets reducerede bevægelse gælder også
                // her — røgen er bevægelse og vises ikke, når den er slået til.
                if palette.theme == .faded && !opaque && !reduceMotion && !calmMotion && surfaceContrast != .increased {
                    FadedBlueWallpaper().opacity(0.21)
                    if variant != .standard {
                        RadialGradient(colors: [variant.accent.opacity(palette.isDark ? 0.085 : 0.095), .clear],
                                       center: .topLeading, startRadius: 8, endRadius: 410)
                    }
                }
            }
            .overlay {
                if !palette.isDark && !opaque && surfaceContrast != .increased {
                    RadialGradient(colors: [palette.sunset.opacity(0.07), .clear], center: .bottomTrailing,
                                   startRadius: 14, endRadius: 420)
                }
            }
            .overlay {
                if !palette.isDark && !opaque && surfaceContrast != .increased {
                    MusePaperGrain().opacity(palette.isNormal ? 0.066 : 0.038)
                }
            }
            // 20E: nuanceforskydningen lægges på hele baggrundsforløbet
            // (0 grader = det godkendte blå→lilla-udgangspunkt).
            .hueRotation(.degrees(hueShift))
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var texture: some View {
        Canvas { context, size in
            var path = Path()
            let step: CGFloat = variant == .terminal ? 28 : 18
            let columns = Int(size.width / step)
            let rows = Int(size.height / step)
            for row in 0...rows {
                for column in 0...columns {
                    let offset = CGFloat((row * 7 + column * 13) % 9)
                    let x = CGFloat(column) * step
                    let y = CGFloat(row) * step
                    if variant == .terminal {
                        path.addRect(CGRect(x: x, y: y, width: 1, height: 1))
                    } else {
                        path.addRect(CGRect(x: x + offset, y: y + offset, width: 1, height: 1))
                    }
                }
            }
            context.fill(path, with: .color(palette.text.opacity(0.035)))
        }
    }
}

private struct MusePaperGrain: View {
    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: true) { context, size in
            // A fixed paper texture, drawn once per layout. No time-based redraw.
            var dots = Path()
            var seed: UInt32 = 230411
            for _ in 0..<min(7500, Int(size.width * size.height / 52)) {
                seed = seed &* 1664525 &+ 1013904223
                let x = size.width * CGFloat(seed & 65535) / 65536
                let y = size.height * CGFloat(seed >> 16) / 65536
                dots.addRect(CGRect(x: x, y: y, width: 0.85, height: 0.65))
            }
            context.fill(dots, with: .color(Color(red: 0.26, green: 0.14, blue: 0.06)))
        }
    }
}

/// The same smoked-glass artwork and motion settings used by Film.
/// Runde E (20D): røgen er en animeret, gennemsigtig effekt, så den
/// vises ikke ved systemets reducerede bevægelse eller reducerede
/// gennemsigtighed — uanset hvilket kaldested der bruger tapetet.
/// Baggrunden under tapetet (FadedBackground) står tilbage som fast flade.
struct FadedBlueWallpaper: View {
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if calmMotion || reduceMotion || reduceTransparency {
            Color.clear
        } else {
            BlueGlassSmoke()
        }
    }
}

enum FadedTextSize: Int, CaseIterable {
    case system, large, larger, largest, accessible, moreAccessible

    init(stored: Double) {
        self = stored.isFinite ? Self(rawValue: Int(min(5, max(0, stored.rounded())))) ?? .system : .system
    }

    var title: String {
        switch self {
        case .system: "Følg iPhone"
        case .large: "Stor"
        case .larger: "Større"
        case .largest: "Ekstra stor"
        case .accessible: "Meget stor"
        case .moreAccessible: "Størst"
        }
    }

    func resolve(system: DynamicTypeSize) -> DynamicTypeSize {
        switch self {
        case .system: system
        case .large: .xLarge
        case .larger: .xxLarge
        case .largest: .xxxLarge
        case .accessible: .accessibility1
        case .moreAccessible: .accessibility2
        }
    }
}
