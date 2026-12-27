import AVKit
import AVFoundation
import ImageIO
import SwiftUI
import UIKit

/// Lokale, stillestående illustrationer fra den tidligere app. Ingen afspiller eller timer.
enum FadedYNStill: String {
    case idle, working, waiting, done = "milestone_level_up"

    // Reuse a single downsampled copy in the pill and the Live Activity.
    static let approvedPortrait: UIImage? = {
        guard let url = Bundle.main.url(forResource: "portraet", withExtension: "webp", subdirectory: "Mascots/youngYN"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 320,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        // The approved Young YN is a full-body square. Match the shoulder framing
        // of the other three portraits at the pill's actual display size.
        let edge = (CGFloat(min(thumbnail.width, thumbnail.height)) * 0.35).rounded()
        let crop = CGRect(x: ((CGFloat(thumbnail.width) - edge) * 0.5).rounded(), y: 0,
                          width: edge, height: edge)
        return UIImage(cgImage: thumbnail.cropping(to: crop) ?? thumbnail)
    }()

    var image: Image {
        if self == .idle, let portrait = Self.approvedPortrait { return Image(uiImage: portrait) }
        let path = "Mascots/youngYN/" + rawValue + ".webp"
        if let source = UIImage(named: path) { return Image(uiImage: source) }
        if let url = Bundle.main.url(forResource: rawValue, withExtension: "webp", subdirectory: "Mascots/youngYN"),
           let source = UIImage(contentsOfFile: url.path) { return Image(uiImage: source) }
        return Image("FadedChatPortraitIllustrated")
    }
}

// MARK: - Visuel runde (Muse, 22. december 2026)
//
// Fælles visuelle komponenter fra de godkendte boards (01–11), som runde 1–3
// ikke implementerede: ét samlet blå-til-lilla forløb med cyan accent og
// iOS-glas, plus statusboblen (kun tekst og ikon — maskotfiguren bor kun
// i Dynamic Island, se FadedStatusBubble). Alt her er additivt:
// ingen eksisterende visning, navigation eller datakilde er ændret.
// Brugerens valgte farve, sort/grafit, eget foto og tilgængelighedsindstillinger
// respekteres stadig via FadedPalette/FadedTheme — forløbet herunder gælder
// kun det mørke .faded-tema, præcis som på boardsene.

/// Board-temaets fælles farver. Én kilde, så alle flader kan trække på det
/// samme forløb i stedet for hver sin lokale farve.
enum FadedBoardTheme {
    // Sampled across the uncovered areas of boards 01–04. The violet light sits
    // at the upper right, while the base behind the wheel returns to blue.
    static let screenGradient = FadedVideoSurface.screenGradient

    // A card picks up the surrounding light without a second moving backdrop.
    static let reflection = LinearGradient(
        colors: [rgb(192, 230, 255).opacity(0.15), Color.white.opacity(0.083),
                 rgb(178, 169, 255).opacity(0.13)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let rim = LinearGradient(
        colors: [Color.white.opacity(0.39), rgb(184, 225, 255).opacity(0.16),
                 Color.white.opacity(0.095), rgb(170, 181, 255).opacity(0.25)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let action = LinearGradient(
        colors: [rgb(74, 235, 255), rgb(48, 196, 255), rgb(59, 163, 255)],
        startPoint: .leading, endPoint: .trailing)

    private static func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color {
        Color(.sRGB, red: red / 255, green: green / 255, blue: blue / 255)
    }

    /// Cyan accent fra boardsene (samme værdi som FadedColors.cyan).
    static let accent = FadedColors.cyan

    /// Svag violet toning til glasflader på forløbet.
    static let glassTint = Color(red: 99 / 255, green: 72 / 255, blue: 168 / 255)
}

/// Portrætter til chattens brandmærke og øvrige statiske visninger.
enum FadedMascot {
    /// Historiske portrætnavne i asset-kataloget.
    static let portraitNames = [
        "FadedChatPortraitPixel",
        "FadedChatPortraitSculpture",
        "FadedChatPortraitPuppet",
        "FadedChatPortraitIllustrated"
    ]

    static let defaultPortraitName = "FadedChatPortraitIllustrated"
}

/// Det lille Young YN-portræt som cirkel med forløbsring. Portrætnavnet er en
/// parameter, så kaldesteder ikke hardkoder et asset.
struct FadedMascotPortrait: View {
    var name: String = FadedMascot.defaultPortraitName
    var size: CGFloat = 22
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        ZStack {
            Circle().fill(palette.raised)
            Image(name)
                .resizable()
                .scaledToFill()
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay { Circle().strokeBorder(palette.iris.opacity(0.55), lineWidth: 1) }
        .accessibilityHidden(true)
    }
}

/// Tilstande for en maskotfigur. Råværdierne ER filnavnene i figurens
/// mappe (arbejder.mp4, faerdig.mp4, …), så kode og medier aldrig kan
/// drive fra hinanden.
enum FadedMascotState: String, CaseIterable {
    case arbejder, faerdig, musik, film, arkade, pc, sovende
}

/// Delt adgang til de tre nye maskotfigurers medier i app-bundlen.
///
/// Appens ressourcemappe Mascots har én
/// undermappe pr. figur — `Mascots/twists-mand/`, `Mascots/hestehale-dame/`
/// og `Mascots/space-buns-dame/` — hver med `portraet.webp` og ét klip pr.
/// tilstand. To klip findes ikke i pakken (hestehale-dame/sovende og
/// space-buns-dame/pc) — opslaget giver da nil, og visningen falder tilbage
/// til figurens eget portræt, aldrig til en anden figur.
enum FadedMascotFigure {
    /// Sandt kun for de tre maskotnøgler fra VillageCharacterCatalog.
    static func isFigure(_ key: String) -> Bool { VillageCharacterCatalog.isMascot(key) }

    static func portraitURL(_ key: String) -> URL? {
        guard isFigure(key) else { return nil }
        return Bundle.main.url(forResource: "portraet", withExtension: "webp", subdirectory: "Mascots/\(key)")
    }

    static func clipURL(_ key: String, state: FadedMascotState) -> URL? {
        guard isFigure(key) else { return nil }
        return Bundle.main.url(forResource: state.rawValue, withExtension: "mp4", subdirectory: "Mascots/\(key)")
    }

    private static let portraitCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()

    /// Figurens eget portræt, eller nil for ikke-maskotter og ved manglende
    /// fil. WebP aflæses af systemets ImageIO som de øvrige billedformater.
    static func portraitImage(_ key: String) -> UIImage? {
        guard let url = portraitURL(key) else { return nil }
        if let cached = portraitCache.object(forKey: key as NSString) { return cached }
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        portraitCache.setObject(image, forKey: key as NSString, cost: (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0))
        return image
    }
}

/// Statiske billeder under afspilleren forhindrer et tomt felt under indlæsning.
struct FadedMascotFigureView: View {
    let figure: String
    var state: FadedMascotState? = nil
    var size: CGFloat = 22

    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @State private var finished = false
    @State private var visible = false

    var body: some View {
        ZStack {
            Circle().fill(palette.raised)
            if let image = FadedMascotFigure.portraitImage(figure) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: size * 0.6)).foregroundStyle(palette.iris)
            }
            if let state, visible, !finished, scenePhase == .active, !reduceMotion, !calmMotion,
               let url = FadedMascotFigure.clipURL(figure, state: state) {
                FadedMascotClipView(url: url, playsOnce: state == .faerdig) { finished = true }
                    .id(url)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay { Circle().strokeBorder(palette.iris.opacity(0.55), lineWidth: 1) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: figure) { _, _ in finished = false }
        .onChange(of: state) { _, _ in finished = false }
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }
}

/// AVPlayerLayer har ingen transportknapper eller egen lydsession.
/// SwiftUI fjerner laget ved figur- og statusskift, baggrund og reduceret bevægelse.
private struct FadedMascotClipView: UIViewRepresentable {
    let url: URL
    let playsOnce: Bool
    let finished: () -> Void

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        private var player: AVPlayer?
        private var end: NSObjectProtocol?
        private var failure: NSObjectProtocol?
        private var itemStatus: NSKeyValueObservation?

        func start(_ url: URL, playsOnce: Bool, finished: @escaping () -> Void) {
            guard let display = layer as? AVPlayerLayer else { return }
            let item = AVPlayerItem(url: url)
            let video = AVPlayer(playerItem: item)
            video.isMuted = true
            video.volume = 0
            video.allowsExternalPlayback = false
            video.actionAtItemEnd = .pause
            player = video
            display.videoGravity = .resizeAspectFill
            display.player = video
            itemStatus = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                guard item.status == .failed else { return }
                Task { @MainActor in self?.stop() }
            }
            failure = NotificationCenter.default.addObserver(
                forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.stop() }
            }
            end = NotificationCenter.default.addObserver(
                forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.player != nil else { return }
                    if playsOnce {
                        self.stop()
                        finished()
                    } else {
                        self.replay()
                    }
                }
            }
            video.play()
        }

        private func replay() {
            player?.seek(to: .zero)
            player?.play()
        }

        func stop() {
            itemStatus?.invalidate()
            itemStatus = nil
            if let end { NotificationCenter.default.removeObserver(end) }
            if let failure { NotificationCenter.default.removeObserver(failure) }
            end = nil
            failure = nil
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            player = nil
            (layer as? AVPlayerLayer)?.player = nil
        }
    }

    func makeUIView(context: Context) -> Surface {
        let surface = Surface()
        surface.isOpaque = false
        surface.backgroundColor = .clear
        surface.start(url, playsOnce: playsOnce, finished: finished)
        return surface
    }

    func updateUIView(_ uiView: Surface, context: Context) {}
    static func dismantleUIView(_ uiView: Surface, coordinator: ()) { uiView.stop() }
}

private enum YNExpression {
    static let items: [(key: String, title: String)] = [
        ("arbejder","Arbejder"), ("tommel-op","Tommel op"), ("vinker","Vinker"),
        ("taenker","Tænker"), ("forvirret","Forvirret"), ("glad","Glad"),
        ("griner","Griner"), ("stolt","Stolt"), ("fejrer","Fejrer"), ("staerk","Stærk"),
        ("spiser","Spiser"), ("sulten","Sulten"), ("toerstig","Tørstig"),
        ("traet","Træt"), ("frisk","Frisk"), ("kold","Fryser"), ("varm","Har det varmt"),
        ("overrasket","Overrasket"), ("forelsket","Forelsket"), ("sur","Sur"),
        ("ked-af-det","Ked af det"), ("syg","Syg"), ("breakdance","Breakdance"),
        ("vinker-griner-tommel-op","Hilsen"), ("arbejder-med-headset-lang","Med headset"),
        ("sulten-spiser-toerstig","Spisepause"), ("traet-frisk-kold-varm","Dagens gang"),
        ("udtryks-montage","Flere udtryk")
    ]
    static func url(_ key: String, _ ext: String) -> URL? {
        Bundle.main.url(forResource: key, withExtension: ext, subdirectory: "Mascots/youngYN/udtryk")
    }
}

struct YNExpressionGallery: View {
    @State private var key: String
    init(initial: String = "vinker") {
        _key = State(initialValue: initial)
    }
    @State private var replay = 0
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false
    @State private var visible = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        ScrollViewReader { proxy in
          ScrollView {
            VStack(spacing: 14) {
                Color.clear.frame(height: 1).id("yn-top")
                if let clip = YNExpression.url(key, "mp4"), visible, phase == .active, !calm, !reduced {
                    FadedMascotClipView(url: clip, playsOnce: false, finished: {})
                        .id(key + String(replay))
                        .frame(width: 162, height: 288).clipShape(.rect(cornerRadius: 22))
                } else if let url = YNExpression.url(key, "webp"), let still = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: still).resizable().scaledToFit().frame(height: 288)
                } else {
                    FadedYNStill.idle.image.resizable().scaledToFit().frame(height: 160)
                    Text("Klippet vises kun med bevægelse slået til.").font(.footnote)
                }
                Text(YNExpression.items.first { $0.key == key }?.title ?? "Young YN").font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 240 : 138))]) {
                    ForEach(YNExpression.items.indices, id: \.self) { i in
                        let item = YNExpression.items[i]
                        Button {
                            key = item.key
                            replay += 1
                            proxy.scrollTo("yn-top", anchor: .top)
                        } label: {
                            Label(item.title, systemImage: key == item.key ? "checkmark.circle.fill" :
                                (YNExpression.url(item.key, "mp4") == nil ? "photo" : "play.circle"))
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }.buttonStyle(.bordered)
                    }
                }
            }.padding()
          }
        }
        .navigationTitle("Young YNs udtryk")
        .musePageSurface()
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }
}

/// Vis kun boblen ved en reel hændelse.
///
/// Maskot-reglen (Plan 11, chat-runden): figuren må KUN optræde i Dynamic
/// Island (Live Activity). Boblen viser derfor kun status som tekst og
/// ikon — intet portræt og intet klip, heller ikke ved .working/.ready.
/// Tone.mascotState bevares: den er mappingen til figurens tilstande på
/// Island-siden og bruges af maskottens egen indstillingsflade
/// (SettingsOverview), men boblen tegner ikke længere figuren selv.
/// Parametrene bot/usingHeadsetClip/previewFigure er bevaret, så alle
/// eksisterende kaldesteder uændret kan kalde boblen; de styrer ikke
/// længere nogen figur — kun previewFigure påvirker stadig, om boblen
/// tegnes som pille (forhåndsvisningen i indstillinger) eller indlejret.
struct FadedStatusBubble: View {
    enum Tone: CaseIterable, Hashable {
        case working, ready, waiting, music, film, arcade, pc, offline

        func tint(in palette: FadedPalette) -> Color {
            switch self {
            case .working, .arcade: palette.iris
            case .ready: palette.green
            case .waiting: palette.warning
            case .offline: palette.secondary
            case .music, .pc: palette.purple
            case .film: palette.cyan
            }
        }

        var icon: String {
            switch self {
            case .working: "gearshape.fill"
            case .ready: "checkmark.circle.fill"
            case .waiting: "clock"
            case .offline: "zzz"
            case .music: "music.note"
            case .film: "film"
            case .arcade: "gamecontroller.fill"
            case .pc: "wrench.fill"
            }
        }

        var mascotState: FadedMascotState? {
            switch self {
            case .working: .arbejder
            case .ready: .faerdig
            case .music: .musik
            case .film: .film
            case .arcade: .arkade
            case .pc: .pc
            case .offline: .sovende
            case .waiting: nil
            }
        }
    }

    let status: String
    var tone: Tone = .waiting
    // bot/usingHeadsetClip bevares i signaturen, så de 12 eksisterende
    // kaldesteder ikke skal ændres, men de har INGEN visuel effekt
    // længere: portrættet blev fjernet i Plan 11 Chat-runden (maskotten
    // bor kun i Dynamic Island). Tone.mascotState læses heller ikke
    // herfra — den hører til Island-fladen.
    var bot: VillageBot? = nil
    var usingHeadsetClip = false
    var previewFigure: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false

    private var animatesSymbol: Bool {
        guard !reduceMotion && !calm && phase == .active else { return false }
        switch tone {
        case .working, .music, .film, .arcade, .offline, .pc: return true
        case .waiting, .ready: return false
        }
    }
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    // Runde E (20D/20F): status gives altid som tekst, og teksten må
    // aldrig klippes af stor skrift. Ved almindelig skrift står ikon og
    // tekst på én række; ved tilgængelighedsstørrelser stables de lodret,
    // så hele statusteksten kan ombrydes og læses. Der er bevidst intet
    // portræt i rækken: figuren bor kun i Dynamic Island, og den gamle
    // formildning (portræt skjult, når Live Activity viste portræt) er
    // derfor fjernet sammen med portrættet — ChatIslandStatus.hasPortrait
    // læses ikke længere herfra.
    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 7))
        let inline = palette.theme == .faded && previewFigure == nil
        return layout {
            if !palette.isDark {
                Image(systemName: tone.icon)
                    .font(.caption.bold()).foregroundStyle(tone.tint(in: palette))
                    .symbolEffect(.pulse, options: .repeating.speed(0.7), isActive: animatesSymbol)
                    .accessibilityHidden(true)
            }
            Text(status).font(palette.isDark ? FadedTypography.darkStatus : .caption.bold())
                .contentTransition(reduceMotion || calm ? .identity : .opacity)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            if palette.isDark {
                Image(systemName: tone == .working ? "ellipsis" : tone == .waiting ? "circle.fill" : tone == .ready ? "checkmark" : tone.icon)
                    .font(tone == .waiting ? .caption2 : .subheadline.bold())
                    .foregroundStyle(tone == .offline ? palette.secondary : palette.cyan)
                    .shadow(color: palette.cyan.opacity(tone == .offline ? 0 : 0.75), radius: 5)
                    .symbolEffect(.pulse, options: .repeating.speed(0.7), isActive: animatesSymbol)
                    .padding(.leading, 5).accessibilityHidden(true)
            }
        }
        .frame(minWidth: !inline && palette.isDark && !typeSize.isAccessibilitySize ? 146 : nil)
        .padding(.leading, inline ? 0 : palette.isDark ? 5 : 10)
        .padding(.trailing, inline ? 0 : palette.isDark ? 12 : 10)
        .padding(.vertical, inline ? 0 : palette.isDark ? 4 : 5)
        .foregroundStyle(palette.isDark ? Color.white : palette.text)
        .background {
            if inline {
                Color.clear
            } else if palette.isDark {
                RoundedRectangle(cornerRadius: 19, style: .continuous).fill(.black)
            } else {
                Color.clear.fadedGlassSurface(radius: 19, tint: palette.card)
            }
        }
        .animation(reduceMotion || calm || phase != .active ? nil : .easeInOut(duration: 0.18), value: status)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Status: \(status)")
    }
}

// MARK: - Opt-in media cards
extension EnvironmentValues {
    @Entry var mediaCardLoadingVisible: Bool = false
}

struct MediaCardZoom<ID: Hashable>: ViewModifier {
    let source: ID?
    let namespace: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false

    @ViewBuilder func body(content: Content) -> some View {
        if let source, !reduced, !calm {
            content.navigationTransition(.zoom(sourceID: source, in: namespace))
        } else {
            content
        }
    }
}

/// Only mounted by a real decoder or partial artwork download, never by a permanent fallback.
struct MediaCardGlint: View {
    @Environment(\.mediaCardLoadingVisible) private var enabled
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false
    @State private var visible = false
    @State private var swept = false

    var body: some View {
        GeometryReader { proxy in
            // Horizontal shelves can remain visible to their own scroller below the fold.
            let viewport = proxy.bounds(of: .scrollView(axis: .vertical))
            if enabled, phase == .active, visible, !reduced, !calm,
               viewport?.intersects(CGRect(origin: .zero, size: proxy.size)) != false {
                LinearGradient(colors: [.clear, .white.opacity(0.10), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: proxy.size.width * 0.6)
                    .offset(x: proxy.size.width * (swept ? 1 : -0.6))
                    .transition(.identity)
                    .task {
                        do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                        guard !Task.isCancelled, !swept else { return }
                        withAnimation(.easeInOut(duration: 0.85)) { swept = true }
                    }
            }
        }
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
        .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
        .transition(.identity)
    }
}

// MARK: - Bevægelse
enum FadedMotion {
    static let pressDuration = 0.15
    static let navigationDuration = 0.27

    static func pressAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: pressDuration)
    }

    static func navigationAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: navigationDuration)
    }

    static func appear(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .identity : .opacity.combined(with: .offset(y: 8))
    }
}

struct FadedPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion && !calmMotion ? 0.97 : 1)
            .animation(FadedMotion.pressAnimation(reduceMotion: reduceMotion || calmMotion), value: configuration.isPressed)
    }
}
