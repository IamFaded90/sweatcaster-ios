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
// iOS-glas, plus statusboblen med den lille Young YN. Alt her er additivt:
// ingen eksisterende visning, navigation eller datakilde er ændret.
// Brugerens valgte farve, sort/grafit, eget foto og tilgængelighedsindstillinger
// respekteres stadig via FadedPalette/FadedTheme — forløbet herunder gælder
// kun det mørke .faded-tema, præcis som på boardsene.

/// Board-temaets fælles farver. Én kilde, så alle flader kan trække på det
/// samme forløb i stedet for hver sin lokale farve.
enum FadedBoardTheme {
    /// Skærmbaggrund på boardsene: dyb blå øverst til violet nederst.
    static let screenGradient = LinearGradient(
        colors: [Color(red: 10 / 255, green: 24 / 255, blue: 64 / 255),
                 Color(red: 38 / 255, green: 32 / 255, blue: 92 / 255),
                 Color(red: 66 / 255, green: 34 / 255, blue: 108 / 255)],
        startPoint: .topLeading, endPoint: .bottomTrailing)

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

/// Young YN er leveret som ti ark med seks billeder pr. ark, 12 billeder/s.
/// Afkod kun det aktuelle ark i miniaturestørrelse uden for hovedtråden.
private actor YoungYNSheets {
    static let shared = YoungYNSheets()
    func sheet(_ pose: FadedYNStill, index: Int) -> CGImage? {
        guard !Task.isCancelled,
              let url = Bundle.main.url(forResource: "\(pose.rawValue)-\(index)", withExtension: "webp",
                                        subdirectory: "Mascots/youngYN"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 288,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              image.width == 288, image.height == 192 else { return nil }
        return image
    }
}

private struct YoungYNStatusPortrait: View {
    let pose: FadedYNStill
    let size: CGFloat
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @State private var frame: CGImage?
    @State private var finished = false
    @State private var visible = false

    var body: some View {
        let moving = visible && !reduceMotion && !calmMotion && scenePhase == .active
        ZStack {
            Circle().fill(palette.raised)
            if moving, let frame {
                Image(decorative: frame, scale: 1).resizable().scaledToFit()
            } else {
                (finished ? FadedYNStill.idle : pose).image.resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay { Circle().strokeBorder(palette.iris.opacity(0.55)) }
        .accessibilityHidden(true)
        .task(id: moving) {
            frame = nil
            guard moving, !finished else { return }
            await play()
        }
        .onAppear { visible = true }
        .onDisappear { visible = false; frame = nil }
    }

    private func play() async {
        let clock = ContinuousClock()
        var deadline = clock.now
        repeat {
            for index in 0..<10 {
                guard !Task.isCancelled else { return }
                let sheet = await YoungYNSheets.shared.sheet(pose, index: index)
                guard !Task.isCancelled else { return }
                guard let sheet else { frame = nil; return }
                for cell in 0..<6 {
                    guard !Task.isCancelled else { return }
                    let box = CGRect(x: (cell % 3) * 96, y: (cell / 3) * 96, width: 96, height: 96)
                    guard let image = sheet.cropping(to: box) else { frame = nil; return }
                    frame = image
                    deadline = max(deadline + .nanoseconds(83_333_333), clock.now)
                    do { try await clock.sleep(until: deadline) }
                    catch { return }
                }
            }
        } while pose == .working && !Task.isCancelled
        if !Task.isCancelled { finished = true; frame = nil }
    }
}

/// Vis kun boblen ved en reel hændelse. En konkret bot beholder altid sin egen
/// figur, også når dens klip mangler eller bevægelse er slået fra.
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

        var youngYNImage: Image {
            switch self {
            case .music: MusePose.music.image
            case .film: MusePose.cinema.image
            case .arcade: MusePose.arcade.image
            case .pc: MusePose.code.image
            case .waiting: FadedYNStill.idle.image
            case .offline: FadedYNStill.idle.image
            case .working: FadedYNStill.working.image
            case .ready: FadedYNStill.done.image
            }
        }
    }

    let status: String
    var tone: Tone = .waiting
    var bot: VillageBot? = nil
    var previewFigure: String? = nil
    @AppStorage("fadedai.mascot.status.v1") private var selectedFigure = "youngYN"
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

    @ViewBuilder private var portrait: some View {
        let owner: VillageBot? = bot?.id == ChatView.mainPreferenceOwnerID ? nil : bot
        let figure = owner?.villageFigure ?? previewFigure ?? selectedFigure
        if FadedMascotFigure.isFigure(figure) {
            FadedMascotFigureView(figure: figure, state: tone.mascotState, size: 28)
                .id(figure + "/" + (tone.mascotState?.rawValue ?? "still"))
        } else if let owner {
            VillageBotAvatar(bot: owner, size: 28, radius: 14)
        } else if tone == .working || tone == .ready || tone == .waiting {
            let pose: FadedYNStill = tone == .ready ? .done : (tone == .waiting ? .idle : .working)
            YoungYNStatusPortrait(pose: pose, size: 28)
                .id(tone.mascotState)
        } else {
            tone.youngYNImage.renderingMode(.original).resizable().scaledToFit()
                .frame(width: 28, height: 28)
                .background(palette.raised, in: Circle())
                .clipShape(Circle())
                .overlay { Circle().strokeBorder(palette.iris.opacity(0.55)) }
                .accessibilityHidden(true)
        }
    }

    // Runde E (20D/20F): status gives altid som tekst, og teksten må
    // aldrig klippes af stor skrift. Ved almindelig skrift står portræt,
    // ikon og tekst på én række som før; ved tilgængelighedsstørrelser
    // stables de lodret, så hele statusteksten kan ombrydes og læses.
    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 7))
        return layout {
            HStack(spacing: 7) {
                portrait
                Image(systemName: tone.icon)
                    .font(.caption.bold()).foregroundStyle(tone.tint(in: palette))
                    .symbolEffect(.pulse, options: .repeating.speed(0.7), isActive: animatesSymbol)
                    .accessibilityHidden(true)
            }
            Text(status).font(.caption.bold())
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .foregroundStyle(palette.text)
        .fadedGlassSurface(radius: 19, tint: palette.theme == .faded ? FadedBoardTheme.glassTint : palette.card)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Status: \(status)")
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
