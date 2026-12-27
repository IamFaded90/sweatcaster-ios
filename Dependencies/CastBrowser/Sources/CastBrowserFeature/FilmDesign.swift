import SwiftUI
import UIKit

public enum FadedSmokeStyle: String, CaseIterable {
    case ink = "Ink Smoke", blue = "Blå røg", plain = "Uden røg"
    public static let key = "appearance.smokeStyle"
}

public enum FadedActionSymbol {
    public static let chat = "bubble.left"
    public static let work = "briefcase"
    public static let browser = "safari"
}

/// Only the Film area uses a navy cinema surface in Normal mode.
/// Explicit Film settings keep their saved light and OLED behavior.
struct FilmLook: DynamicProperty {
    @AppStorage(FilmAppearance.storageKey) private var appearance = FilmAppearance.followApp.rawValue
    @AppStorage(FilmAppearance.hostThemeKey) private var appTheme = "Faded"
    @AppStorage("appearance.mode") private var appMode = ""

    var selection: FilmAppearance { FilmAppearance(storedValue: appearance) }
    var hostNormal: Bool { appMode == "Normal" }
    var normal: Bool { selection == .followApp && hostNormal }
    func palette(for scheme: ColorScheme) -> FilmAppearance.Palette {
        normal ? .blue : selection.palette(appIsDark: scheme == .dark, hostTheme: appTheme)
    }
    func tint(for palette: FilmAppearance.Palette) -> Color {
        normal ? Style.sunset : Style.accent.color(in: palette.colorScheme)
    }
}

/// The host dock and the film screens share this exact canvas and theme choice.
public struct FilmBackground: View {
    private var look = FilmLook()
    @Environment(\.colorScheme) private var appScheme
    @Environment(\.filmPalette) private var palette

    public init() { }

    public var body: some View {
        FilmCanvas(palette: palette ?? look.palette(for: appScheme), normal: look.normal)
    }
}

struct FilmCanvas: View {
    let palette: FilmAppearance.Palette
    let normal: Bool
    var allowsMotion = true
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            if palette == .oled { Color.black }
            else {
                if normal { Style.midnight }
                else { Rectangle().fill(Style.canvas) }
                if !opaque && contrast == .standard {
                    BlueGlassSmoke(dense: true)
                        .fadedWallpaperPaused(!allowsMotion)
                }
            }
        }
        .environment(\.colorScheme, palette.colorScheme)
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Keep the shader colors independent of local accents and hue rotation.
/// Light surfaces and dense reading areas show more of the underlying surface.
public struct BlueGlassSmoke: View {
    @AppStorage(FadedSmokeStyle.key) private var style = FadedSmokeStyle.ink
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    private let dense: Bool

    public init(dense: Bool = false) { self.dense = dense }

    public var body: some View {
        if style != .plain && !opaque && contrast == .standard {
            BlueSmokeMotionReader { state in
                BlueSmokeFrames(playback: state, ink: style == .ink)
            }
            .opacity(scheme == .dark ? (dense ? 0.32 : 0.62) : (dense ? 0.10 : 0.16))
            .allowsHitTesting(false).accessibilityHidden(true)
        }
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
    private var look = FilmLook()
    @Environment(\.filmHostScheme) private var hostScheme
    @Environment(\.colorScheme) private var inheritedScheme

    func body(content: Content) -> some View {
        let palette = look.palette(for: hostScheme ?? inheritedScheme)
        content
            .foregroundStyle(Style.ink)
            .tint(look.tint(for: palette))
            .presentationBackground { FilmCanvas(palette: palette, normal: look.normal, allowsMotion: false) }
            .environment(\.colorScheme, palette.colorScheme)
            .environment(\.filmPalette, palette)
            .preferredColorScheme(hostScheme == nil && look.selection == .followApp && !look.normal ? nil : palette.colorScheme)
    }
}

struct FilmSurface: View {
    var radius: CGFloat = Style.radius
    var glass = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.filmPalette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if reduceTransparency || contrast == .increased || palette == .oled || palette == .cream {
                shape.fill(glass ? Style.raised : Style.card)
            } else if #available(iOS 26, *), glass {
                Color.clear.glassEffect(.regular.tint(Style.card.color(in: scheme).opacity(0.20)), in: shape)
            } else {
                shape.fill(.regularMaterial)
                    .overlay { shape.fill((glass ? Style.raised : Style.card).opacity(scheme == .dark ? 0.62 : 0.72)) }
            }
        }
        .overlay {
            if contrast == .increased {
                shape.strokeBorder(Style.muted, lineWidth: 1.5)
            } else {
                shape.strokeBorder(LinearGradient(
                    colors: [.primary.opacity(scheme == .dark ? 0.36 : 0.16), .primary.opacity(0.06),
                             .primary.opacity(0.17)], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct FilmShortcut: View {
    let title: String
    let icon: String
    var compact = true
    var action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: icon).font(.title3).accessibilityHidden(true)
                }
                Text(title).font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: compact, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(Style.muted).accessibilityHidden(true)
            }
            .padding(.horizontal, 4)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// Shared by the two media destinations without touching UIAppearance or
/// changing selection anywhere else in the application.
public struct FadedMediaPicker<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    @Environment(\.filmPalette) private var filmPalette
    @Environment(\.colorScheme) private var scheme
    private var filmLook = FilmLook()
    private var normal: Bool { filmPalette == nil ? filmLook.hostNormal : filmLook.normal }
    let values: [Value]
    let icons: [Value: String]
    let title: (Value) -> String
    @Environment(\.dynamicTypeSize) private var size

    public init(_ label: String, selection: Binding<Value>, values: [Value], icons: [Value: String] = [:],
                title: @escaping (Value) -> String) {
        self.label = label
        self._selection = selection
        self.values = values
        self.icons = icons
        self.title = title
    }

    public var body: some View {
        Group {
            if size.isAccessibilitySize {
                menu
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        ForEach(values, id: \.self) { value in
                            let selected = selection == value
                            Button { selection = value } label: {
                                HStack(spacing: 4) {
                                    if let symbol = icons[value] { Image(systemName: symbol).accessibilityHidden(true) }
                                    Text(title(value))
                                }
                                    .font(.subheadline.weight(selected ? .bold : .medium))
                                    .fixedSize(horizontal: true, vertical: false)
                                    .foregroundStyle(selected ? Style.ink : Style.muted)
                                    .padding(.horizontal, 8)
                                    .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
                                    .overlay(alignment: .bottom) {
                                        if selected {
                                            Capsule().fill(normal ? Style.sunset : Style.accent.color(in: scheme))
                                                .frame(height: 3)
                                                .padding(.horizontal, 7)
                                                .accessibilityHidden(true)
                                        }
                                    }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    menu
                }
            }
        }
        .background(alignment: .bottom) { Rectangle().fill(Style.muted.opacity(0.23)).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private var menu: some View {
        Picker(label, selection: $selection) {
            ForEach(values, id: \.self) { value in
                Group {
                    if let symbol = icons[value] { Label(title(value), systemImage: symbol) }
                    else { Text(title(value)) }
                }.tag(value)
            }
        }
        .pickerStyle(.menu)
        .frame(maxWidth: .infinity, minHeight: 44)
    }
}

public struct FadedMediaActionFill: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var look = FilmLook()
    public init() {}

    public var body: some View {
        let tone = look.normal ? Style.sunset : Style.accent.color(in: scheme)
        let colors = !look.normal && scheme == .dark && contrast == .standard
            ? [tone, Color(red: 0.30, green: 0.76, blue: 0.94)]
            : [tone, tone]
        Capsule().fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
            .overlay { Capsule().strokeBorder(.white.opacity(0.40)) }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension View {
    func filmPresentation() -> some View { modifier(FilmPresentation()) }

    func filmSurface(radius: CGFloat = Style.radius, glass: Bool = false) -> some View {
        background { FilmSurface(radius: radius, glass: glass) }
    }
}
