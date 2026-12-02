import SwiftUI

/// The host dock and the film screens share this exact canvas and theme choice.
public struct FilmBackground: View {
    @AppStorage(FilmAppearance.storageKey) private var appearance = FilmAppearance.followApp.rawValue
    @AppStorage(FilmAppearance.hostThemeKey) private var appTheme = "Faded"
    @Environment(\.colorScheme) private var appScheme
    @Environment(\.filmPalette) private var palette

    public init() { }

    public var body: some View {
        FilmCanvas(palette: palette ?? FilmAppearance(storedValue: appearance)
            .palette(appIsDark: appScheme == .dark, hostTheme: appTheme))
    }
}

private struct FilmCanvas: View {
    let palette: FilmAppearance.Palette

    var body: some View {
        ZStack {
            if palette == .oled { Color.black }
            else {
                Rectangle().fill(Style.canvas)
                BlueGlassSmoke().opacity(palette == .cream ? 0.65 : 1)
            }
        }
        .environment(\.colorScheme, palette.colorScheme)
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Shared blue artwork for Film and the host app; movement follows the app setting.
public struct BlueGlassSmoke: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init() { }

    public var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let light = scheme == .light
            ZStack {
                RadialGradient(colors: [Color(red: 0.22, green: 0.46, blue: 0.75).opacity(light ? 0.10 : 0.28), .clear],
                               center: .topTrailing, startRadius: 0,
                               endRadius: max(size.width, size.height) * 0.8)
                if !reduceTransparency {
                    InfernoBlueSmoke()
                    LinearGradient(colors: [.white.opacity(light ? 0.10 : 0.025), .clear, .blue.opacity(0.03)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }.clipped()
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension FilmAppearance.Palette {
    var colorScheme: ColorScheme { isDark ? .dark : .light }
}

struct FilmTone: ShapeStyle {
    let light: Color
    let dark: Color
    var oled: Color? = nil

    func color(in scheme: ColorScheme) -> Color { scheme == .dark ? dark : light }
    func resolve(in environment: EnvironmentValues) -> Color {
        if environment.filmPalette == .oled, let oled { return oled }
        return color(in: environment.colorScheme)
    }
    func opacity(_ amount: Double) -> Self {
        .init(light: light.opacity(amount), dark: dark.opacity(amount), oled: oled?.opacity(amount))
    }
}

private struct FilmHostSchemeKey: EnvironmentKey {
    static let defaultValue: ColorScheme? = nil
}

private struct FilmPaletteKey: EnvironmentKey {
    static let defaultValue: FilmAppearance.Palette? = nil
}

extension EnvironmentValues {
    var filmHostScheme: ColorScheme? {
        get { self[FilmHostSchemeKey.self] }
        set { self[FilmHostSchemeKey.self] = newValue }
    }

    var filmPalette: FilmAppearance.Palette? {
        get { self[FilmPaletteKey.self] }
        set { self[FilmPaletteKey.self] = newValue }
    }
}

/// Scope the preference to the sheet so SwiftUI and UIKit chrome agree with
/// Film without changing the app's appearance outside of the presentation.
private struct FilmPresentation: ViewModifier {
    @AppStorage(FilmAppearance.storageKey) private var appearance = FilmAppearance.followApp.rawValue
    @AppStorage(FilmAppearance.hostThemeKey) private var appTheme = "Faded"
    @Environment(\.filmHostScheme) private var hostScheme
    @Environment(\.colorScheme) private var inheritedScheme

    func body(content: Content) -> some View {
        let selection = FilmAppearance(storedValue: appearance)
        let palette = selection.palette(appIsDark: (hostScheme ?? inheritedScheme) == .dark, hostTheme: appTheme)
        content
            .foregroundStyle(Style.ink)
            .tint(Style.accent.color(in: palette.colorScheme))
            .presentationBackground { FilmCanvas(palette: palette) }
            .environment(\.colorScheme, palette.colorScheme)
            .environment(\.filmPalette, palette)
            .preferredColorScheme(hostScheme == nil && selection == .followApp ? nil : palette.colorScheme)
    }
}

struct FilmSurface: View {
    var radius: CGFloat = Style.radius
    var glass = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.filmPalette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        Group {
            if reduceTransparency || palette == .oled {
                shape.fill(glass ? Style.raised : Style.card)
            } else if #available(iOS 26, *), glass {
                Color.clear.glassEffect(.regular, in: shape)
            } else {
                shape.fill(.regularMaterial)
                    .overlay { shape.fill((glass ? Style.raised : Style.card).opacity(scheme == .dark ? 0.62 : 0.72)) }
            }
        }
        .overlay { shape.strokeBorder(.primary.opacity(scheme == .dark ? 0.12 : 0.10)) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    func filmPresentation() -> some View { modifier(FilmPresentation()) }

    func filmSurface(radius: CGFloat = Style.radius, glass: Bool = false) -> some View {
        background { FilmSurface(radius: radius, glass: glass) }
    }
}
