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

    var portraitTile: UIImage? { Self.tiles[rawValue] }
    var image: Image {
        if let tile = Self.tiles[rawValue] { return Image(uiImage: tile) }
        return FadedYNStill.idle.image
    }
}

// Button illustrations only. Results always come from the media library.
enum MuseTool: Int, CaseIterable {
    case vinyl, radio, mic, turntable, photo, watercolor, sketch, camera
    case pop, rock, lofi, headphones, dawn, office, garden, feather
    static func sheet(_ name: String, columns: Int, rows: Int) -> [Int: UIImage] {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Mascots"),
              let source = UIImage(contentsOfFile: url.path)?.cgImage else { return [:] }
        let w = CGFloat(source.width) / CGFloat(columns)
        let h = CGFloat(source.height) / CGFloat(rows)
        var pictures = [Int: UIImage]()
        for i in 0..<(columns * rows) {
            let rect = CGRect(x: CGFloat(i % columns) * w, y: CGFloat(i / columns) * h, width: w, height: h)
            if let part = source.cropping(to: rect.insetBy(dx: 5, dy: 5).integral) {
                pictures[i] = UIImage(cgImage: part, scale: 2, orientation: .up)
            }
        }
        return pictures
    }
    private static let tiles = sheet("muse-tools", columns: 4, rows: 4)
    var artwork: Image? { Self.tiles[rawValue].map { Image(uiImage: $0) } }
}

struct MusePress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.68)
            .saturation(enabled ? 1 : 0.32)
            .scaleEffect(enabled && configuration.isPressed && !reduced && !calm ? 0.985 : 1)
            .animation(reduced || calm ? nil : .smooth(duration: configuration.isPressed ? 0.11 : 0.22), value: configuration.isPressed)
    }
}

/// Artwork is independent of the status avatar. Locations in the 3 × 4 scene sheet.
enum MusePlace: Int, CaseIterable {
    private static let darkTiles = MuseTool.sheet("muse-dark", columns: 3, rows: 4)
    var darkArtwork: Image? { Self.darkTiles[rawValue].map { Image(uiImage: $0) } ?? artwork }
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

    // Map by function, independent of language. Keep warning and permission symbols intact.
    static func illustration(for icon: String) -> MusePlace? {
        switch icon {
        case "film", "tv", "play.tv", "popcorn": return .cinema
        case "music.note", "music.note.list", "music.mic", "headphones", "waveform", "speaker.wave.2", "mic": return .music
        case "film.stack", "video", "video.fill", "scissors", "video.badge.plus", "play.rectangle.fill", "timeline.selection": return .video
        case "gamecontroller", "gamecontroller.fill", "arcade.stick": return .arcade
        case "house.lodge", "house", "house.fill", "person.2", "person.2.fill", "person.3", "person.crop.circle.badge.plus": return .terrace
        case "cpu", "arrow.down.circle", "internaldrive", "externaldrive", "shippingbox", "brain.head.profile": return .models
        case "desktopcomputer", "laptopcomputer", "display", "stethoscope", "computermouse": return .pc
        case "terminal", "chevron.left.forwardslash.chevron.right", "hammer", "curlybraces", "chart.xyaxis.line", "rectangle.3.group": return .code
        case "cart", "bag", "storefront", "tag", "basket", "creditcard": return .shop
        case "photo", "photo.on.rectangle", "camera", "viewfinder", "sparkles", "paintpalette", "wand.and.stars": return .studio
        case "tray", "envelope", "envelope.open", "calendar", "note.text", "doc.text", "folder": return .mail
        case "link", "network", "wifi", "globe", "key", "antenna.radiowaves.left.and.right", "bubble.left", "bubble.left.fill", "bubble.left.and.bubble.right": return .network
        case "rectangle.on.rectangle": return .pc
        default: return nil
        }
    }

    var artwork: Image? { Self.tiles[rawValue].map { Image(uiImage: $0) } }

    static func buttonImage(_ symbol: String, palette: FadedPalette) -> Image? {
        switch symbol {
        case "alarm", "calendar.badge.clock", "sun.haze": return MuseTool.dawn.artwork
        case "at", "checklist", "checkmark.bubble", "doc.viewfinder", "person.text.rectangle": return MuseTool.office.artwork
        case "person.crop.circle.badge.sparkles", "person.crop.square": return MuseTool.garden.artwork
        case "paintbrush.pointed", "sparkles.rectangle.stack": return MuseTool.watercolor.artwork
        case "square.and.pencil": return MuseTool.sketch.artwork
        case "cart.badge.plus", "shippingbox.and.arrow.backward": return palette.theme == .faded ? shop.darkArtwork : shop.artwork
        case "laptopcomputer.and.iphone", "macwindow", "wrench.and.screwdriver": return palette.theme == .faded ? pc.darkArtwork : pc.artwork
        case "brain": return palette.theme == .faded ? models.darkArtwork : models.artwork
        case "magnifyingglass": return palette.theme == .faded ? network.darkArtwork : network.artwork
        case "icloud", "network.badge.shield.half.filled", "globe.europe.africa", "safari", "personalhotspot": return palette.theme == .faded ? network.darkArtwork : network.artwork
        case "point.3.connected.trianglepath.dotted", "cpu.fill", "memorychip", "iphone", "externaldrive.fill": return palette.theme == .faded ? models.darkArtwork : models.artwork
        case "bell", "sun.max", "cloud.sun.rain", "clock", "moon.stars": return MuseTool.dawn.artwork
        case "pencil", "pencil.and.outline", "textformat", "scribble", "pencil.line": return MuseTool.sketch.artwork
        case "paintbrush", "paintpalette.fill", "swatchpalette": return MuseTool.watercolor.artwork
        case "photo.fill", "photo.stack", "camera.fill", "photo.badge.plus": return MuseTool.photo.artwork
        case "envelope.fill", "envelope.badge", "mail", "mail.stack": return palette.theme == .faded ? mail.darkArtwork : mail.artwork
        case "lock.shield", "lock", "person", "person.crop.circle", "books.vertical", "doc", "list.bullet.clipboard", "doc.richtext", "archivebox": return MuseTool.office.artwork
        case "leaf", "heart", "person.3.fill": return MuseTool.garden.artwork
        case "dial.medium", "waveform.path", "slider.vertical.3": return MuseTool.turntable.artwork
        case "music.quarternote.3", "hifispeaker": return MuseTool.radio.artwork
        case "headphones", "waveform", "speaker.wave.2": return MuseTool.headphones.artwork
        case "music.note", "music.note.list": return MuseTool.vinyl.artwork
        case "music.mic", "mic": return MuseTool.mic.artwork
        case "video", "video.fill", "video.badge.plus": return MuseTool.camera.artwork
        case "paintpalette", "slider.horizontal.3", "rectangle.bottomthird.inset.filled": return MuseTool.feather.artwork
        case "tray.full", "doc.on.doc", "person.2", "person.2.fill", "square.grid.2x2": return MuseTool.office.artwork
        case "house.lodge": return MuseTool.garden.artwork
        default:
            guard let place = illustration(for: symbol) else { return nil }
            return palette.theme == .faded ? place.darkArtwork : place.artwork
        }
    }
}

/// A quiet, non-interactive illustration. Never used as a saved result.
/// Only picture zones. Excludes controls, account badges, progress and play glyphs.
@MainActor enum MuseBoardPhoto {
    private static func crops(_ sheet: String, _ boxes: [CGRect]) -> [Image?] {
        guard let url = Bundle.main.url(forResource: sheet, withExtension: "png", subdirectory: "Mascots"),
              let source = UIImage(contentsOfFile: url.path)?.cgImage,
              source.width == 1536, source.height == 1024 else { return boxes.map { _ in nil } }
        return boxes.map { box in
            source.cropping(to: box).map { Image(uiImage: UIImage(cgImage: $0, scale: 2, orientation: .up)) }
        }
    }
    private static let create = crops("muse-create-original", [
        CGRect(x: 62, y: 185, width: 424, height: 360),
        CGRect(x: 219, y: 572, width: 119, height: 116),
        CGRect(x: 370, y: 572, width: 115, height: 116),
        CGRect(x: 552, y: 185, width: 431, height: 122),
        CGRect(x: 1048, y: 400, width: 422, height: 119)
    ])
    private static let system = crops("muse-options", [
        CGRect(x: 551, y: 172, width: 427, height: 208),
        CGRect(x: 1057, y: 173, width: 424, height: 229)
    ])
    static var device: Image? { system[0] }
    static var connections: Image? { system[1] }
    static var coast: Image? { create[3] }
    static var racing: Image? { create[4] }
    static func style(_ tool: MuseTool) -> Image? {
        switch tool {
        case .photo: create[0] ?? tool.artwork
        case .watercolor: create[1] ?? tool.artwork
        case .sketch: create[2] ?? tool.artwork
        default: tool.artwork
        }
    }
}

struct MuseThumbnail: View {
    let image: Image
    let height: CGFloat
    var radius: CGFloat = 14
    var body: some View {
        Color.clear.frame(height: height)
            .overlay { image.resizable().scaledToFill() }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .accessibilityHidden(true).allowsHitTesting(false)
    }
}

/// Keep large type and high contrast labels off the artwork.
/// Only used for controls, never for a user's media or live status.
struct MuseChoice: View {
    let title: String
    let icon: String
    var height: CGFloat = 88
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if palette.theme == .faded, let picture = MusePlace.buttonImage(icon, palette: palette) {
            LumiStudioTile(title: title, symbol: icon, picture: picture, height: max(96, height + 24))
        } else {
            captionedChoice
        }
    }

    private var captionedChoice: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let picture = MusePlace.buttonImage(icon, palette: palette) {
                MuseThumbnail(image: picture, height: height, radius: 0)
            }
            HStack(spacing: 7) {
                Image(systemName: icon).foregroundStyle(palette.cyan)
                    .accessibilityHidden(true)
                Text(title).foregroundStyle(palette.text).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, type.isAccessibilitySize ? 9 : 2)
        }
        .background(palette.card)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(palette.border) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Compact alternative to the large cards for lists, sheets and nested choices.
struct MuseControlLabel: View {
    let title: String
    let icon: String
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        HStack(spacing: 12) {
            if !type.isAccessibilitySize, let picture = MusePlace.buttonImage(icon, palette: palette) {
                MuseThumbnail(image: picture, height: 46, radius: 11)
                    .frame(width: palette.theme == .faded ? 82 : 68)
                    .mask {
                        if palette.theme == .faded {
                            LinearGradient(stops: [.init(color: .black, location: 0.6),
                                .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
                        } else { Color.black }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: icon).font(.caption2.weight(.bold)).foregroundStyle(.white)
                            .frame(width: 22, height: 22).background(.black.opacity(0.76), in: Circle())
                            .padding(3).accessibilityHidden(true)
                    }
            } else {
                Image(systemName: icon).foregroundStyle(palette.cyan).accessibilityHidden(true)
            }
            Text(title).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                .foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 3).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Uses the caller's expansion state when supplied. No copy of form state or actions.
struct MusePanel<Content: View>: View {
    let title: String
    let icon: String
    private let external: Binding<Bool>?
    private let content: () -> Content
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false

    init(_ title: String, icon: String, isExpanded: Binding<Bool>? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.icon = icon
        self.external = isExpanded
        self.content = content
    }

    var body: some View {
        let open = external ?? $expanded
        DisclosureGroup(isExpanded: open) {
            content()
        } label: {
            MuseControlLabel(title: title, icon: icon)
        }
        .animation(reduced || calm ? nil : .easeInOut(duration: 0.18), value: open.wrappedValue)
        .transaction { if reduced || calm { $0.disablesAnimations = true } }
    }
}

/// Preserves native push/pop and lazy destination construction.
struct MuseRoute<Destination: View>: View {
    let title: String
    let icon: String
    private let destination: () -> Destination
    init(_ title: String, icon: String, @ViewBuilder destination: @escaping () -> Destination) {
        self.title = title
        self.icon = icon
        self.destination = destination
    }

    var body: some View {
        NavigationLink { destination() } label: { MuseControlLabel(title: title, icon: icon) }
            .environment(\.insideMuseCard, false)
    }
}

struct MuseScene: View {
    let pose: MusePlace
    @AppStorage("fadedai.mascot.status.v1") private var figure = "youngYN"
    @Environment(\.fadedPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque
    private var shade: Color { palette.isDark ? Color(red: 0.045, green: 0.09, blue: 0.24) : FadedBrand.canvas }

    // The illustrated foreground belongs to the Normal boards. Never put a
    // second character from that sheet next to a different selected mascot.
    private var foreground: MusePose? {
        guard palette.isNormal, figure == "youngYN" else { return nil }
        switch pose {
        case .arcade: return .arcade
        case .music: return .music
        case .cinema: return .cinema
        case .code: return .code
        case .models: return .models
        default: return nil
        }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                shade
                if let picture = palette.theme == .faded ? pose.darkArtwork : pose.artwork {
                    picture.resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .trailing)
                        .saturation(palette.theme == .oled ? 0.8 : 1)
                }
                if opaque || contrast == .increased {
                    HStack(spacing: 0) { shade.frame(width: geo.size.width * 0.67); Spacer() }
                } else {
                    LinearGradient(stops: [
                        .init(color: shade.opacity(0.91), location: 0),
                        .init(color: shade.opacity(0.74), location: 0.46),
                        .init(color: shade.opacity(0.54), location: 0.62),
                        .init(color: .clear, location: 0.88)
                    ], startPoint: .leading, endPoint: .trailing)
                }
            }.frame(width: geo.size.width, height: geo.size.height)
                .overlay(alignment: .bottomTrailing) {
                    if let foreground {
                        let side = min(geo.size.width * 0.42, geo.size.height * 0.98)
                        foreground.image.resizable().scaledToFit()
                            .frame(width: side, height: side)
                            .shadow(color: .black.opacity(0.18), radius: 5, y: 3)
                            .offset(y: side * 0.055)
                    }
                }
                .clipped()
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct MuseIllustratedHeader: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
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
        let board = palette.theme == .faded
        let separate = type.isAccessibilitySize || contrast == .increased || (board && solid)
        let full = pose == .terrace
        let height: CGFloat = board ? (full ? 240 : 182) : full ? 192 : palette.isNormal ? 164 : 110
        let seamless = board && !separate
        let shape = RoundedRectangle(cornerRadius: seamless ? 0 : board ? 13 : full ? 20 : 16, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            if separate || (notebook && full) {
                Color.clear.frame(height: height)
                    .overlay { (palette.theme == .faded ? pose.darkArtwork : pose.artwork)?.resizable().scaledToFill() }
                    .overlay { sky }
                    .clipped().accessibilityHidden(true)
            }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 7) {
                    if !separate && !notebook && !board {
                        Capsule().fill(palette.isNormal ? palette.sunset : palette.cyan)
                            .frame(width: 33, height: 3)
                            .accessibilityHidden(true)
                    }
                    Text(board ? title.replacingOccurrences(of: "\n", with: " ") : title)
                        .font(.system(palette.isNormal ? .title : .title2,
                                      design: notebook ? .serif : .default, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(separate || notebook ? palette.text : Color.white)
                        .accessibilityAddTraits(.isHeader)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !separate && notebook && !full, let image = pose.artwork {
                    MuseThumbnail(image: image, height: 86, radius: 10)
                        .frame(maxWidth: 122)
                        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(palette.border) }
                } else if !separate && !notebook && !board {
                    Color.clear.frame(width: palette.isNormal ? 114 : 96, height: 1)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, notebook || separate ? 10 : 15)
            .frame(minHeight: separate || notebook ? 58 : height, alignment: full || board ? .bottomLeading : .leading)
            .background {
                if board && !separate {
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0.24),
                        .init(color: .black.opacity(0.27), location: 0.57),
                        .init(color: .black.opacity(0.62), location: 0.84),
                        .init(color: .clear, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
            }
        }
        .background {
            if separate || notebook { palette.card }
            else if board, let art = pose.darkArtwork {
                Color.clear.overlay {
                    art.resizable().scaledToFill()
                        .scaleEffect(reduced || calm || appeared ? 1 : 1.035)
                        .animation(reduced || calm ? nil : .easeOut(duration: 0.38), value: appeared)
                }.clipped().overlay { sky }
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.12),
                            .init(color: .black, location: 0.72),
                            .init(color: .clear, location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                    }.accessibilityHidden(true)
            }
            else { MuseScene(pose: pose).overlay { sky } }
        }
        .clipShape(shape)
        .overlay { if !seamless { shape.strokeBorder(palette.border).allowsHitTesting(false) } }
        .shadow(color: palette.text.opacity(notebook && !separate ? 0.065 : 0), radius: 5, y: 3)
        .animation(reduced || calm ? nil : .easeInOut(duration: 0.36), value: night)
        .offset(y: reduced || calm || appeared ? 0 : 5)
        .animation(reduced || calm ? nil : .easeOut(duration: 0.23), value: appeared)
        .onAppear { appeared = true }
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
                shape.fill(tint.opacity(0.22))
                    .overlay { shape.fill(FadedBoardTheme.reflection) }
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
            if let picture = MusePlace.buttonImage(icon, palette: palette), !size.isAccessibilitySize {
                MuseThumbnail(image: picture, height: 50, radius: 11).frame(width: 72)
            } else if !size.isAccessibilitySize {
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
        Text(title).font(palette.theme == .faded ? FadedTypography.darkSection :
            (palette.isNormal ? .system(.title3, design: .rounded, weight: .bold) : FadedTypography.section))
            .fixedSize(horizontal: false, vertical: true)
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
        let primaryRadius: CGFloat = palette.theme == .faded ? FadedRadius.primary : 25
        let shape = RoundedRectangle(cornerRadius: primary ? primaryRadius : FadedRadius.small, style: .continuous)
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
            label.background(FadedBoardTheme.action, in: shape)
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
            .environment(\.insideMuseCard, false)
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
        } else if palette.theme == .faded {
            palette.raised.opacity(0.24)
                .overlay {
                    LinearGradient(colors: [palette.cyan.opacity(0.055), palette.purple.opacity(0.045)],
                                   startPoint: .leading, endPoint: .trailing)
                }
        } else if palette.isDark {
            palette.raised.opacity(0.30)
                .overlay { FadedBoardTheme.reflection }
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

private struct InsideMuseCardKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var insideMuseCard: Bool {
        get { self[InsideMuseCardKey.self] }
        set { self[InsideMuseCardKey.self] = newValue }
    }
}

struct FadedCard<Content: View>: View {
    @Environment(\.insideMuseCard) private var nested
    let size: FadedCardSize
    let accent: Color?
    let content: Content
    @Environment(\.fadedPalette) private var palette
    @Environment(\.fadedLookPreset) private var lookPreset
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque

    init(size: FadedCardSize = .standard, accent: Color? = nil, @ViewBuilder content: () -> Content) {
        self.size = size
        self.accent = accent
        self.content = content()
    }

    var body: some View {
        let radius = palette.theme == .faded ? min(size.radius, size == .hero ? 20 : 16) : size.radius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let increased = contrast == .increased
        let preset = palette.theme == .faded ? lookPreset : nil
        let tint = increased ? palette.card : (preset?.cardColor(in: palette) ?? palette.card)
        let border = increased ? palette.secondary : (preset?.borderColor(in: palette) ?? palette.border)
        let flat = nested && palette.theme == .faded && preset == nil && !increased && !opaque && accent == nil
        content
            .environment(\.insideMuseCard, true)
            .padding(flat ? 0 : size.inset)
            .padding(.vertical, flat ? 6 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if !flat { FadedContentMaterial(radius: radius, tint: tint) }
            }
            .overlay(alignment: .leading) {
                if let accent {
                    Capsule().fill(accent).frame(width: 3)
                        .padding(.vertical, 11).padding(.leading, 3)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: flat ? 0 : radius, style: .continuous))
            .overlay {
                if flat {
                    EmptyView()
                } else if palette.theme == .faded && preset == nil && !increased && !opaque {
                    shape.strokeBorder(FadedBoardTheme.rim, lineWidth: 0.85).allowsHitTesting(false)
                } else {
                    shape.strokeBorder(border, lineWidth: increased ? 2 : 1).allowsHitTesting(false)
                }
            }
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
            .foregroundStyle(selected ? (palette.isDark ? FadedColors.deep : palette.onIris) : palette.text)
            .padding(.horizontal, 12).frame(minHeight: 32)
            .background(selected ? (palette.isDark ? accent : palette.iris) : palette.card, in: Capsule())
            .overlay { Capsule().strokeBorder(selected ? (palette.isDark ? accent : palette.iris) : palette.border, lineWidth: 1) }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(MusePress())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct FadedProgress: View {
    let value: Double
    var failed = false
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false

    private var progress: Double { value.isFinite ? min(1, max(0, value)) : 0 }

    private var colors: [Color] {
        if failed { return [palette.coral, palette.coral] }
        switch palette.theme {
        case .normal: return [palette.lime, palette.sunset]
        case .day: return [palette.iris, palette.green]
        case .faded, .oled: return [palette.cyan, palette.purple]
        }
    }

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(palette.border)
                .overlay(alignment: .leading) {
                    Capsule().fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                        .frame(width: geometry.size.width * progress)
                        .animation(reduceMotion || calm || failed || progress == 0 ? nil : .easeOut(duration: 0.18), value: progress)
                }
                .overlay { if failed { Capsule().strokeBorder(palette.coral, lineWidth: 1) } }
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
    @Environment(\.dynamicTypeSize) private var emptyType
    @Environment(\.verticalSizeClass) private var emptyHeight
    @Environment(\.colorSchemeContrast) private var emptyContrast
    @Environment(\.accessibilityReduceTransparency) private var solidEmpty
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false
    @State private var entered = false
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

    private var illustration: Image? {
        if let image = MusePlace.buttonImage(icon, palette: palette) { return image }
        guard palette.theme == .faded else { return nil }
        switch icon {
        case "person.crop.circle.badge.questionmark": return MuseTool.garden.artwork
        case "tray", "folder", "note.text", "app.badge.checkmark": return MuseTool.office.artwork
        case "link.badge.plus": return MuseBoardPhoto.connections
        case "film", "film.stack": return MusePlace.cinema.darkArtwork
        case "photo.on.rectangle", "viewfinder": return MuseTool.camera.artwork
        default: return nil
        }
    }

    @ViewBuilder var body: some View {
        if palette.theme == .faded && emptyContrast != .increased && !solidEmpty,
           let picture = illustration {
            let compact = emptyType.isAccessibilitySize || emptyHeight == .compact
            VStack(alignment: .leading, spacing: 10) {
                Color.clear.aspectRatio(compact ? 4 : 2.25, contentMode: .fit)
                    .frame(maxHeight: compact ? 90 : 196)
                    .overlay { picture.resizable().scaledToFill() }
                    .clipped()
                    .mask(LinearGradient(stops: [
                        .init(color: .clear, location: 0), .init(color: .black, location: 0.13),
                        .init(color: .black, location: 0.7), .init(color: .clear, location: 1)
                    ], startPoint: .top, endPoint: .bottom))
                    .accessibilityHidden(true).allowsHitTesting(false)
                    .opacity(entered || reduced || calm ? 1 : 0.7)
                    .animation(reduced || calm ? nil : .easeOut(duration: 0.22), value: entered)
                    .onAppear { entered = true }
                Label(title, systemImage: icon).font(FadedTypography.title)
                    .accessibilityAddTraits(.isHeader)
                Text(detail).font(FadedTypography.body).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let actionTitle, let action {
                    FadedSecondaryButton(actionTitle, action: action)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            framedEmpty
        }
    }

    private var framedEmpty: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 8) {
                if let picture = MusePlace.buttonImage(icon, palette: palette) {
                    MuseThumbnail(image: picture, height: action == nil ? 84 : 122)
                        .overlay(alignment: .bottomLeading) {
                            Image(systemName: icon).foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(.black.opacity(0.72), in: Circle())
                                .padding(8).accessibilityHidden(true)
                        }
                        .opacity(entered || reduced || calm ? 1 : 0.78)
                        .animation(reduced || calm ? nil : .easeOut(duration: 0.20), value: entered)
                        .onAppear { entered = true }
                } else {
                    Image(systemName: icon)
                        .font(.system(size: min(iconSize * 0.60, 42), weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(palette.iris)
                        .padding(12)
                        .background(palette.actionFill.opacity(palette.isDark ? 0.14 : 0.18),
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .rotationEffect(.degrees(palette.isNormal ? -5 : 0))
                        .accessibilityHidden(true)
                }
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
