import SwiftUI
import UIKit


/// A single transparent illustration sheet. Keep only the nine decoded tiles in memory.
/// Each grid square includes its own gutter, so no neighbouring motif is visible.
enum MusePose: Int, CaseIterable {
    case wave, phone, checklist, celebrate, music, cinema, arcade, code, models

    private static let tiles: [Int: UIImage] = {
        guard let path = Bundle.main.path(forResource: "muse-poses", ofType: "png", inDirectory: "Mascots/youngYN"),
              let source = UIImage(contentsOfFile: path)?.cgImage,
              source.width == source.height, source.width.isMultiple(of: 3) else { return [:] }
        let edge = CGFloat(source.width / 3)
        var tiles = [Int: UIImage]()
        for pose in Self.allCases {
            let frame = CGRect(x: CGFloat(pose.rawValue % 3) * edge, y: CGFloat(pose.rawValue / 3) * edge,
                               width: edge, height: edge)
            if let cg = source.cropping(to: frame) {
                tiles[pose.rawValue] = UIImage(cgImage: cg, scale: 2, orientation: .up)
            }
        }
        return tiles
    }()

    var image: Image {
        if let tile = Self.tiles[rawValue] { return Image(uiImage: tile) }
        return FadedYNStill.idle.image
    }
}

/// Artwork is independent of the status avatar. Locations in the 3 × 4 scene sheet.
enum MusePlace: Int, CaseIterable {
    case terrace, music, cinema, arcade, pc, code, models, studio, video, shop, mail, network

    private static let tiles: [Int: UIImage] = {
        guard let url = Bundle.main.url(forResource: "muse-scenes", withExtension: "png", subdirectory: "Mascots"),
              let source = UIImage(contentsOfFile: url.path)?.cgImage,
              source.width == 1536, source.height == 1024 else { return [:] }
        var result: [Int: UIImage] = [:]
        for place in MusePlace.allCases {
            let frame = CGRect(x: place.rawValue % 3 * 512 + 3, y: place.rawValue / 3 * 256 + 3,
                               width: 506, height: 250)
            if let tile = source.cropping(to: frame) {
                result[place.rawValue] = UIImage(cgImage: tile, scale: 2, orientation: .up)
            }
        }
        return result
    }()

    var artwork: Image? { Self.tiles[rawValue].map { Image(uiImage: $0) } }
}

struct MuseScene: View {
    let pose: MusePlace
    @Environment(\.fadedPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque
    private var shade: Color { palette.isDark ? Color(red: 0.045, green: 0.09, blue: 0.24) : FadedBrand.canvas }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                shade
                if let picture = pose.artwork {
                    picture.resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .trailing)
                        .saturation(palette.isDark ? 0.8 : 1)
                }
                if opaque || contrast == .increased {
                    HStack(spacing: 0) { shade.frame(width: geo.size.width * 0.67); Spacer() }
                } else {
                    LinearGradient(stops: [
                        .init(color: shade.opacity(0.94), location: 0),
                        .init(color: shade.opacity(0.72), location: 0.44),
                        .init(color: shade.opacity(0.06), location: 0.83)
                    ], startPoint: .leading, endPoint: .trailing)
                }
            }.frame(width: geo.size.width, height: geo.size.height).clipped()
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct MuseIllustratedHeader: View {
    private let title: String
    private let pose: MusePlace
    private let night: Bool
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false
    @State private var appeared = false

    init(_ title: String, pose: MusePlace, night: Bool = false) {
        self.title = title
        self.pose = pose
        self.night = night
    }

    @ViewBuilder private var sky: some View {
        if pose == .terrace && night {
            LinearGradient(colors: [Color(red: 0.04, green: 0.07, blue: 0.24).opacity(0.73),
                                    Color.indigo.opacity(0.12), .clear],
                           startPoint: .top, endPoint: .bottom)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "moon.stars.fill")
                        .foregroundStyle(Color(red: 1, green: 0.94, blue: 0.76))
                        .font(.title3).padding(14)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    var body: some View {
        let notebook = palette.theme == .day
        let separate = type.isAccessibilitySize || contrast == .increased
        let full = pose == .terrace
        let height: CGFloat = full ? 174 : palette.isNormal ? 146 : 110
        let shape = RoundedRectangle(cornerRadius: full ? 20 : 16, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            if separate || (notebook && full) {
                Color.clear.frame(height: height)
                    .overlay { pose.artwork?.resizable().scaledToFill() }
                    .overlay { sky }
                    .clipped().accessibilityHidden(true)
            }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 7) {
                    if !separate && !notebook {
                        Capsule().fill(palette.isNormal ? palette.sunset : palette.cyan)
                            .frame(width: 33, height: 3)
                            .accessibilityHidden(true)
                    }
                    Text(title)
                        .font(.system(palette.isNormal ? .title : .title2,
                                      design: notebook ? .serif : .default, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(separate || notebook ? palette.text : Color.white)
                        .accessibilityAddTraits(.isHeader)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !separate && notebook && !full {
                    pose.artwork?.resizable().scaledToFill().frame(width: 104, height: 80)
                        .clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityHidden(true)
                } else if !separate && !notebook {
                    Color.clear.frame(width: 95, height: 1)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, notebook || separate ? 10 : 15)
            .frame(minHeight: separate || notebook ? 58 : height, alignment: full ? .bottomLeading : .leading)
        }
        .background {
            if separate || notebook { palette.card }
            else { MuseScene(pose: pose).overlay { sky } }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(palette.border).allowsHitTesting(false) }
        .animation(reduced || calm ? nil : .easeInOut(duration: 0.36), value: night)
        .offset(y: reduced || calm || appeared ? 0 : 5)
        .onAppear { withAnimation(reduced || calm ? nil : .easeOut(duration: 0.23)) { appeared = true } }
    }
}

/// FadedAI's existing app-icon silhouette, drawn at the size of the label.
struct FadedArtwork: View {
    enum Glyph { case mark }
    init(_ glyph: Glyph) {}
    @Environment(\.fadedPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast

    private struct Monogram: Shape {
        func path(in rect: CGRect) -> Path {
            let width = min(rect.width, rect.height * 0.94) * 0.84
            let height = width / 0.94
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: rect.midX + (x - 0.5) * width, y: rect.midY + (y - 0.5) * height)
            }
            var p = Path()
            p.move(to: point(0, 1))
            p.addLine(to: point(0, 0.13))
            p.addLine(to: point(0.125, 0))
            p.addLine(to: point(1, 0))
            p.addLine(to: point(0.79, 0.20))
            p.addLine(to: point(0.23, 0.20))
            p.addLine(to: point(0.23, 0.37))
            p.addLine(to: point(0.81, 0.37))
            p.addLine(to: point(0.62, 0.56))
            p.addLine(to: point(0.23, 0.56))
            p.addLine(to: point(0.23, 0.79))
            p.closeSubpath()
            return p
        }
    }

    var body: some View {
        Monogram()
            .fill(LinearGradient(colors: contrast == .increased ? [palette.text, palette.text] : [palette.cyan, palette.iris],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .accessibilityHidden(true).allowsHitTesting(false)
    }
}

private struct FadedGlassSurface: ViewModifier {
    let radius: CGFloat
    let tint: Color?
    let border: Color?
    let interactive: Bool
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        surface(content, shape: shape)
            .contentShape(shape)
    }

    @ViewBuilder private func surface(_ content: Content, shape: RoundedRectangle) -> some View {
        if !palette.isDark {
            content.background {
                shape.fill(palette.card)
                    .overlay { if let tint { shape.fill(tint.opacity(0.10)) } }
                    .shadow(color: palette.text.opacity(reduceTransparency || contrast == .increased ? 0 : 0.07), radius: 5, y: 2)
            }
            .overlay { shape.strokeBorder(border ?? (contrast == .increased ? palette.secondary : palette.border)).allowsHitTesting(false) }
        } else if reduceTransparency || contrast == .increased || palette.theme == .oled {
            content.background {
                shape.fill(palette.raised)
                    .overlay { if let tint { shape.fill(tint) } }
            }
                .overlay { shape.strokeBorder(border ?? palette.border).allowsHitTesting(false) }
        } else if #available(iOS 26.0, *) {
            let glassTint = tint ?? palette.card
            let glass = Glass.regular.tint(glassTint.opacity(palette.isDark ? 0.32 : 0.16))
                .interactive(interactive && !reduceMotion && !calmMotion)
            content.glassEffect(glass, in: shape)
                .overlay {
                    if let border { shape.strokeBorder(border).allowsHitTesting(false) }
                    else if palette.isDark { shape.strokeBorder(FadedBrand.glint, lineWidth: 0.8).allowsHitTesting(false) }
                }
        } else {
            content.background { FadedContentMaterial(radius: radius, tint: tint ?? palette.raised) }
                .overlay { shape.strokeBorder(border ?? palette.border).allowsHitTesting(false) }
        }
    }
}

extension FadedBrand {
    static let glint = LinearGradient(colors: [Color.white.opacity(0.19), Color.white.opacity(0.04),
                                               Color.white.opacity(0.08), Color.white.opacity(0.12)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct FadedContentMaterial: View {
    let radius: CGFloat
    let tint: Color
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if !palette.isDark {
                shape.fill(palette.card)
                    .overlay { shape.fill(tint.opacity(contrast == .increased || reduceTransparency ? 0 : 0.12)) }
            } else if reduceTransparency || contrast == .increased || palette.theme == .oled {
                shape.fill(palette.card)
                    .overlay { shape.fill(tint) }
            } else {
                shape.fill(.thinMaterial)
                    .overlay { shape.fill(tint.opacity(palette.isDark ? 0.60 : 0.65)) }
                    .overlay {
                        if palette.isDark {
                            shape.fill(LinearGradient(colors: [Color.white.opacity(0.025), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
                        }
                    }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    func fadedGlassSurface(radius: CGFloat = FadedRadius.small, tint: Color? = nil, border: Color? = nil,
                           interactive: Bool = false) -> some View {
        modifier(FadedGlassSurface(radius: radius, tint: tint, border: border, interactive: interactive))
    }
}

private struct FadedInputSurface: ViewModifier {
    let focused: Bool
    @Environment(\.fadedPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let increased = contrast == .increased
        let shape = RoundedRectangle(cornerRadius: FadedRadius.medium, style: .continuous)
        content
            .foregroundStyle(palette.text).tint(palette.inputFocus)
            .background(palette.inputFill, in: shape)
            .overlay {
                shape.strokeBorder(palette.controlBorder(focused: focused, increasedContrast: increased),
                                   lineWidth: focused || increased ? 2 : 1)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .contentShape(shape)
    }
}

extension View {
    func fadedInputSurface(focused: Bool = false) -> some View {
        modifier(FadedInputSurface(focused: focused))
    }
}

/// Search, clear and VoiceOver behave identically in settings and global search.
struct FadedSearchField: View {
    let title: String
    @Binding var query: String
    let focus: FocusState<Bool>.Binding
    let clear: () -> Void
    @Environment(\.fadedPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let secondary = palette.supportingText(increasedContrast: contrast == .increased)
        HStack(spacing: FadedSpacing.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(secondary).accessibilityHidden(true)
            TextField(title, text: $query, prompt: Text(title).foregroundStyle(secondary))
                .textFieldStyle(.plain)
                .focused(focus).submitLabel(.search)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit { focus.wrappedValue = false }
                .accessibilityLabel(title)
            if !query.isEmpty {
                Button(action: clear) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Ryd søgning")
            }
        }
        .padding(.leading, FadedSpacing.edge).padding(.trailing, query.isEmpty ? FadedSpacing.edge : 4)
        .frame(minHeight: 52)
        .fadedInputSurface(focused: focus.wrappedValue)
    }
}

/// Use in plain buttons or in NavigationLink, which adds its own chevron.
struct FadedNavigationRow: View {
    let title: String
    let detail: String
    let icon: String
    var accent: Color? = nil
    var showsChevron = true
    @Environment(\.fadedPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let color = accent ?? palette.cyan
        let secondary = palette.supportingText(increasedContrast: contrast == .increased)
        HStack(spacing: FadedSpacing.m) {
            if !size.isAccessibilitySize {
                Image(systemName: icon)
                    .foregroundStyle(contrast == .increased ? palette.text : color)
                    .frame(width: 36, height: 36)
                    .background(color.opacity(palette.isDark ? 0.13 : 0.08), in: .rect(cornerRadius: 11))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                Text(title).font(FadedTypography.action).foregroundStyle(palette.text)
                if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsChevron {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(secondary).accessibilityHidden(true)
            }
        }
        .frame(minHeight: 44).padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Shared input surface for agent task sheets, including multiline text fields.
struct FadedTaskFieldStyle: TextFieldStyle {
    @Environment(\.fadedPalette) private var palette
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.foregroundStyle(palette.text)
            .padding(12).frame(minHeight: 48, alignment: .leading)
            .fadedInputSurface()
    }
}

extension TextFieldStyle where Self == FadedTaskFieldStyle {
    static var fadedTask: FadedTaskFieldStyle { .init() }
}
import UIKit

struct FadedSignature: View {
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        let colors = palette.isDark
            ? [palette.cyan, FadedBrand.blue, FadedColors.purple]
            : [palette.iris, palette.sunset, palette.purple]
        LinearGradient(colors: colors,
                       startPoint: .leading, endPoint: .trailing)
            .frame(height: 2)
            .opacity(0.6)
            .accessibilityHidden(true)
    }
}

struct FadedSectionLabel: View {
    let title: String
    @Environment(\.fadedPalette) private var palette

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title).font(palette.isNormal ? .system(.title3, design: .rounded, weight: .bold) : FadedTypography.section)
            .foregroundStyle(palette.text).accessibilityAddTraits(.isHeader)
    }
}

struct FadedFieldLabel: View {
    let title: String
    @Environment(\.fadedPalette) private var palette

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(palette.text)
            .accessibilityHidden(true)
    }
}

struct FadedDetailText: View {
    let text: String
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.fadedPalette) private var palette

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.footnote).foregroundStyle(palette.supportingText(increasedContrast: contrast == .increased))
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct FadedSectionHeader: View {
    let title: String
    let detail: String?

    init(_ title: String, detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            FadedSectionLabel(title)
            if let detail { FadedDetailText(detail) }
        }
    }
}

struct ChatWorkStatus: View {
    @State private var visibleSince = Date.now
    let title: String
    let detail: String
    let stop: () -> Void
    var body: some View {
        FadedCard(size: .compact) {
            HStack(alignment: .top, spacing: 12) {
                ProgressView().accessibilityLabel(title)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.updatesFrequently)
                    Text(visibleSince, style: .timer)
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityLabel("Tid med denne status på skærmen")
                    if !detail.isEmpty { FadedDetailText(detail) }
                }
                Spacer(minLength: 0)
                Button("Stop", systemImage: "stop.fill", action: stop).frame(minWidth: 44, minHeight: 44)
            }
        }
    }
}

struct ScreenHelpHeader: View {
    let title: String
    let picture: String
    let control: String
    var audio = false
    var microphone = false
    var detail = ""
    var body: some View {
        FadedCard(size: .compact) {
            VStack(alignment: .leading, spacing: 10) {
                Label(title, systemImage: "rectangle.on.rectangle").font(.headline).lineLimit(2)
                Label(picture, systemImage: "video").font(.subheadline).accessibilityAddTraits(.updatesFrequently)
                Label(control, systemImage: "hand.point.up.left").font(.subheadline)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { soundLabels }
                    VStack(alignment: .leading, spacing: 8) { soundLabels }
                }.font(.caption)
                if !detail.isEmpty { FadedDetailText(detail) }
            }
        }
    }
    @ViewBuilder private var soundLabels: some View {
        Label(audio ? "Skærmlyd til" : "Skærmlyd fra", systemImage: audio ? "speaker.wave.2" : "speaker.slash")
        Label(microphone ? "Mikrofon lytter" : "Mikrofon slukket", systemImage: microphone ? "mic.fill" : "mic.slash")
    }
}

struct FadedButtonStyle: ButtonStyle {
    enum Kind: Equatable { case primary, secondary, destructive }

    let kind: Kind
    @Environment(\.fadedPalette) private var palette
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolHaptics) private var haptics = true
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false

    private var primary: Bool { kind == .primary }
    private var destructive: Bool { kind == .destructive }

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: primary ? 25 : FadedRadius.small, style: .continuous)
        let fill = enabled && primary ? (palette.theme == .day ? palette.notebookAction : palette.actionFill) : palette.raised
        let text = !enabled ? palette.secondary : primary ? (palette.theme == .day ? Color.white : FadedBrand.actionText) : destructive ? palette.coralText : palette.text
        let label = configuration.label
            .font(FadedTypography.action)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, FadedSpacing.m)
            .padding(.vertical, FadedSpacing.s)
            .frame(minHeight: primary ? 52 : 44)
            .foregroundStyle(text)
        buttonSurface(label, shape: shape, fill: fill)
            .overlay {
                if enabled && configuration.isPressed {
                    shape.fill(palette.text.opacity(palette.isDark ? 0.10 : 0.06))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(shape)
            .scaleEffect(enabled && configuration.isPressed && !reduceMotion && !calmMotion ? 0.98 : 1)
            .animation(reduceMotion || calmMotion ? nil : .easeOut(duration: FadedMotion.pressDuration), value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: primary ? .medium : .light), trigger: configuration.isPressed) { _, pressed in
                haptics && enabled && pressed
            }
    }

    @ViewBuilder private func buttonSurface<Label: View>(_ label: Label, shape: RoundedRectangle, fill: Color) -> some View {
        if enabled && kind == .secondary {
            label.fadedGlassSurface(interactive: true)
        } else if enabled && primary && palette.theme == .faded && contrast != .increased {
            label.background(FadedBrand.gradient, in: shape)
                .overlay { shape.strokeBorder(FadedBrand.glint).allowsHitTesting(false) }
        } else {
            label.background(fill, in: shape)
                .overlay { shape.strokeBorder(destructive && enabled ? palette.coral : palette.border).allowsHitTesting(false) }
        }
    }
}

// Keep native list interactions (swipe, search, edit and Dynamic Type).
private struct MusePageSurface: ViewModifier {
    @Environment(\.fadedPalette) private var palette
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background { FadedBackground(variant: .pages) }
            .tint(palette.cyan)
    }
}

private struct MuseRowSurface: View {
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        if opaque || contrast == .increased || palette.theme == .oled {
            palette.card
        } else if palette.isDark {
            palette.raised.opacity(0.65)
                .overlay { Color.white.opacity(0.035) }
        } else {
            palette.card.opacity(palette.isNormal ? 0.94 : 0.86)
        }
    }
}

extension View {
    func musePageSurface() -> some View { modifier(MusePageSurface()) }
    func museRowSurface() -> some View { listRowBackground(MuseRowSurface()) }
}

struct FadedPrimaryButton: View {
    let title: String
    let icon: String?
    let action: () -> Void

    init(_ title: String, icon: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Group {
                if let icon { Label(title, systemImage: icon) }
                else { Text(title) }
            }.frame(maxWidth: .infinity)
        }.buttonStyle(FadedButtonStyle(kind: .primary))
    }
}

struct FadedSecondaryButton: View {
    let title: String
    let icon: String?
    let role: ButtonRole?
    let action: () -> Void

    init(_ title: String, icon: String? = nil, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.role = role
        self.action = action
    }

    var body: some View {
        Button(role: role, action: action) {
            if let icon { Label(title, systemImage: icon) }
            else { Text(title) }
        }.buttonStyle(FadedButtonStyle(kind: role == .destructive ? .destructive : .secondary))
    }
}

enum FadedCardSize {
    case compact, standard, hero

    var inset: CGFloat {
        switch self {
        case .compact: FadedSpacing.s
        case .standard: FadedSpacing.edge
        case .hero: FadedSpacing.l
        }
    }

    var radius: CGFloat {
        switch self {
        case .compact: FadedRadius.medium
        case .standard: FadedRadius.card
        case .hero: FadedRadius.hero
        }
    }
}

struct FadedCard<Content: View>: View {
    let size: FadedCardSize
    let accent: Color?
    let content: Content
    @Environment(\.fadedPalette) private var palette
    @Environment(\.fadedLookPreset) private var lookPreset
    @Environment(\.colorSchemeContrast) private var contrast

    init(size: FadedCardSize = .standard, accent: Color? = nil, @ViewBuilder content: () -> Content) {
        self.size = size
        self.accent = accent
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size.radius, style: .continuous)
        let increased = contrast == .increased
        let preset = palette.theme == .faded ? lookPreset : nil
        let tint = increased ? palette.card : (preset?.cardColor(in: palette) ?? palette.card)
        let border = increased ? palette.secondary : (preset?.borderColor(in: palette) ?? palette.border)
        content
            .padding(size.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { FadedContentMaterial(radius: size.radius, tint: tint) }
            .overlay(alignment: .leading) {
                if let accent {
                    Capsule().fill(accent).frame(width: 3)
                        .padding(.vertical, 11).padding(.leading, 3)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(border, lineWidth: increased ? 2 : 1).allowsHitTesting(false) }
    }
}

enum FadedStatusTone {
    case success, info, warning, error

    func color(in palette: FadedPalette) -> Color {
        switch self {
        case .success: palette.green
        case .info: palette.cyan
        case .warning: palette.warning
        case .error: palette.coral
        }
    }

    var icon: String {
        switch self {
        case .success: "checkmark.circle.fill"
        case .info: "info.circle"
        case .warning: "exclamationmark.triangle"
        case .error: "exclamationmark.circle.fill"
        }
    }
}

struct FadedBadge: View {
    let title: String
    let tone: FadedStatusTone
    @Environment(\.fadedPalette) private var palette

    init(_ title: String, tone: FadedStatusTone) {
        self.title = title
        self.tone = tone
    }

    var body: some View {
        let accent = tone.color(in: palette)
        Label(title, systemImage: tone.icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.isDark ? accent : palette.text)
            .padding(.horizontal, FadedSpacing.s)
            .padding(.vertical, FadedSpacing.xs)
            .background(accent.opacity(palette.isDark ? 0.13 : 0.22), in: Capsule())
            .accessibilityLabel(title)
    }
}

struct FadedChip: View {
    let title: String
    let accent: Color
    let selected: Bool
    let icon: String?
    let action: () -> Void
    @Environment(\.fadedPalette) private var palette
    @AppStorage(AppStorageKeys.qolHaptics) private var haptics = true

    init(_ title: String, accent: Color, selected: Bool, icon: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.accent = accent
        self.selected = selected
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button {
            if haptics && !selected { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            action()
        } label: {
            Group {
                if let icon { Label(title, systemImage: icon) }
                else { Text(title) }
            }
            .font(.system(.subheadline, design: .rounded).weight(.semibold))
            .foregroundStyle(selected && palette.isDark ? FadedColors.deep : palette.text)
            .padding(.horizontal, 12).frame(minHeight: 32)
            .background(selected ? accent.opacity(palette.isDark ? 1 : 0.13) : palette.card, in: Capsule())
            .overlay { Capsule().strokeBorder(selected ? (palette.isDark ? accent : palette.lime) : palette.border, lineWidth: 1) }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct FadedProgress: View {
    let value: Double
    var failed = false
    @Environment(\.fadedPalette) private var palette

    private var progress: Double { value.isFinite ? min(1, max(0, value)) : 0 }

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(palette.border)
                .overlay(alignment: .leading) {
                    Capsule().fill(LinearGradient(colors: failed ? [palette.coral, palette.coral] : [palette.lime, palette.cyan],
                                                  startPoint: .leading, endPoint: .trailing))
                        .frame(width: geometry.size.width * (failed ? 1 : progress))
                }
        }
        .frame(height: 8)
        .accessibilityLabel("Fremdrift")
        .accessibilityValue(failed ? "Fejlet" : progress.formatted(.percent.precision(.fractionLength(0))))
    }
}

// Shared video status for Home and Video Studio. Progress represents PC job stages.
struct VideoJobStatusLine: View {
    let status: Stage
    let progress: Double
    let isCurrent: Bool
    let accent: Color
    var updatedAt: Date? = nil
    var outputAvailable = false
    var failureDetail: String? = nil
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.xs) {
            if !isCurrent { FadedDetailText("Sidst set på PC’en") }
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.isDark ? accent : palette.text)
            if isCurrent || status == .failed { FadedDetailText(detail) }
            if status.active {
                FadedProgress(value: progress).accessibilityHidden(true)
                if progress.isFinite, (0...1).contains(progress) {
                    Text("Fremdrift \(progress.formatted(.percent.precision(.fractionLength(0))))")
                        .font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                }
            }
            if let updatedAt {
                Text("Seneste status \(updatedAt, format: .dateTime.day().month().hour().minute())")
                    .font(.caption).foregroundStyle(palette.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        if status == .completed { return outputAvailable ? "Klar til afspilning" : "Videofilen er ikke tilgængelig" }
        return status.title
    }

    private var icon: String {
        switch status {
        case .queued: "clock"
        case .analyzing: "film"
        case .commentating: "text.bubble"
        case .synthesizing: "waveform"
        case .rendering: "film.stack"
        case .completed: outputAvailable ? "film" : "film.slash"
        case .failed: "exclamationmark.circle"
        case .cancelled: "stop.circle"
        }
    }

    private var detail: String {
        switch status {
        case .queued: "PC’en har modtaget jobbet. Det venter på sin tur."
        case .analyzing: "PC’en gennemgår klippet før redigeringen."
        case .commentating: "PC’en skriver en kommentar ud fra klippet."
        case .synthesizing: "Kommentaren bliver lavet om til lyd."
        case .rendering: "PC’en samler billede og lyd til den færdige video."
        case .completed: outputAvailable ? "PC’en har gemt videofilen." : "Jobbet er afsluttet, men PC’en kan ikke levere videofilen."
        case .failed: failureDetail ?? "PC’en kunne ikke gøre videoen færdig."
        case .cancelled: "PC’en har stoppet jobbet."
        }
    }
}

struct FadedEmptyState: View {
    let icon: String
    let title: String
    let detail: String
    let actionTitle: String?
    let action: (() -> Void)?
    @Environment(\.fadedPalette) private var palette
    @ScaledMetric(relativeTo: .title) private var iconSize = 48.0

    init(icon: String, title: String, detail: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.icon = icon
        self.title = title
        self.detail = detail
        self.actionTitle = actionTitle
        self.action = action
    }

    var body: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: min(iconSize * 0.60, 42), weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(palette.iris)
                    .padding(12)
                    .background(palette.actionFill.opacity(palette.isDark ? 0.14 : 0.18),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .rotationEffect(.degrees(palette.isNormal ? -5 : 0))
                    .accessibilityHidden(true)
                Text(title).font(FadedTypography.title).tracking(-0.5).accessibilityAddTraits(.isHeader)
                Text(detail).font(FadedTypography.body).foregroundStyle(palette.secondary)
                if let actionTitle, let action {
                    FadedSecondaryButton(actionTitle, action: action)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct FadedDiff: View {
    let diff: String

    private var coloredDiff: AttributedString {
        var text = AttributedString()
        for row in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = AttributedString(String(row) + "\n")
            if row.hasPrefix("+") && !row.hasPrefix("+++") { line.foregroundColor = FadedColors.green }
            else if row.hasPrefix("-") && !row.hasPrefix("---") { line.foregroundColor = FadedColors.coral }
            else { line.foregroundColor = FadedColors.secondary }
            text += line
        }
        return text
    }

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            Text(coloredDiff).font(FadedTypography.code).lineSpacing(4).textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: true).padding(12)
        }
        .frame(minHeight: 100, maxHeight: 260)
        .background(FadedColors.terminal, in: RoundedRectangle(cornerRadius: FadedRadius.small))
        .overlay { RoundedRectangle(cornerRadius: FadedRadius.small).strokeBorder(FadedColors.border).allowsHitTesting(false) }
    }
}

struct FadedJobFeedback: ViewModifier {
    let status: Stage
    @Environment(\.fadedPalette) private var palette
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @State private var signal: Stage?
    @State private var flash = false
    @State private var offset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .overlay {
                RoundedRectangle(cornerRadius: FadedRadius.card)
                    .strokeBorder(signal == .failed ? palette.coral : palette.lime, lineWidth: 2)
                    .opacity(flash ? 1 : 0).allowsHitTesting(false).accessibilityHidden(true)
            }
            .onChange(of: status) { _, current in
                guard phase == .active, current == .completed || current == .failed else { return }
                signal = current
            }
            .onChange(of: phase) { _, current in
                if current != .active { signal = nil; flash = false; offset = 0 }
            }
            .task(id: signal) { await animate() }
    }

    private func animate() async {
        guard let signal, phase == .active else { return }
        let scale = calmMotion ? 2.0 : 1.0
        flash = true
        if signal == .failed && !reduceMotion && !calmMotion {
            let steps: [CGFloat] = [-4, 4, -4, 4, 0]
            for step in steps {
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.055 * scale)) { offset = step }
                do { try await Task.sleep(for: .seconds(0.055 * scale)) } catch { return }
            }
        } else {
            do { try await Task.sleep(for: .seconds(0.18 * scale)) } catch { return }
        }
        withAnimation(.easeOut(duration: 0.12 * scale)) { flash = false; offset = 0 }
    }
}
