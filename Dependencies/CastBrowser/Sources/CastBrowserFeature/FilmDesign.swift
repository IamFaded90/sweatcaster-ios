import SwiftUI

/// The host dock and the film screens share this exact canvas and theme choice.
public struct FilmBackground: View {
    @AppStorage(FilmAppearance.storageKey) private var appearance = FilmAppearance.followApp.rawValue
    @AppStorage("appearance.theme") private var appTheme = "Faded"
    @Environment(\.colorScheme) private var appScheme

    public init() { }

    public var body: some View {
        let followsOLED = FilmAppearance(storedValue: appearance) == .followApp && appScheme == .dark && appTheme == "OLED Sort"
        ZStack {
            if followsOLED { Color.black }
            else {
                Style.canvas
                BlueGlassSmoke()
            }
        }
            .environment(\.colorScheme, FilmAppearance(storedValue: appearance).colorScheme(following: appScheme))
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

extension FilmAppearance {
    func colorScheme(following appScheme: ColorScheme) -> ColorScheme {
        usesDarkAppearance(appIsDark: appScheme == .dark) ? .dark : .light
    }
}
