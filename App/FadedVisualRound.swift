import AVKit
import SwiftUI
import UIKit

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

/// Delt adgang til Young YN-portrætterne.
///
/// Undersøgelse (visuel runde): ChatView cykler de samme fire asset-navne i en
/// privat statisk liste og vælger via lokal @State (chatPortraitIndex), så der
/// findes ingen delt eller gemt valgt-værdi, andre visninger kan læse uden at
/// ændre ChatView. VillageBotAvatar kræver et helt VillageBot-objekt (id,
/// farve, sprite-data, landsbyfigur) og kan derfor ikke bruges til den lille
/// statusfigur. Derfor spejles asset-navnene her som én delt kilde, og
/// komponenterne tager portrætnavnet som parameter, så Codex senere kan
/// injicere brugerens faktiske valg ét sted.
enum FadedMascot {
    /// Samme fire portrætter som ChatView cykler (asset-katalog-navne).
    static let portraitNames = [
        "FadedChatPortraitPixel",
        "FadedChatPortraitSculpture",
        "FadedChatPortraitPuppet",
        "FadedChatPortraitIllustrated"
    ]

    /// Standardportræt i statusboblen for kaldesteder, der ikke kender
    /// brugerens valg. ChatView sender altid sit faktiske valg med
    /// (chatPortraitName eller den valgte bot, se FadedStatusBubble.bot).
    static let defaultPortraitName = "FadedChatPortraitIllustrated"
}

/// Det lille Young YN-portræt som cirkel med forløbsring. Portrætnavnet er en
/// parameter, så kaldesteder ikke hardkoder et asset.
struct FadedMascotPortrait: View {
    var name: String = FadedMascot.defaultPortraitName
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            Circle().fill(FadedBoardTheme.screenGradient)
            Image(name)
                .resizable()
                .scaledToFill()
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay { Circle().strokeBorder(FadedBoardTheme.accent.opacity(0.55), lineWidth: 1) }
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
/// Ressourcekort: bundlen indeholder én mappe `Mascots/` med én
/// undermappe pr. figur — `Mascots/twists-mand/`, `Mascots/hestehale-dame/`
/// og `Mascots/space-buns-dame/` — hver med `portraet.webp` og ét klip pr.
/// tilstand (`arbejder.mp4` … `sovende.mp4`). Filerne medtages kun den ene
/// gang og skal føjes til App-target hos Codex; de er ikke en del af denne
/// kodeændring. To klip findes ikke i pakken (hestehale-dame/sovende og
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

/// Den valgte maskotfigur som cirkel: portræt i hvile og ved ventende/
/// ukendt tilstand, lydløst klip kun ved en faktisk tilstand.
///
/// Regler (START.md, punkt 2): klippet spiller kun, mens visningen er på en
/// aktiv skærm (scenePhase .active — aldrig på låst skærm), og aldrig ved
/// Reducer bevægelse eller appens egen rolige indstilling; så vises kun
/// portrættet. `faerdig` spiller én gang og falder derefter tilbage til
/// portrættet; de øvrige tilstande looper, mens tilstanden varer. Afspilleren
/// stoppes og frigives ved forsvinden, baggrund og figur-/tilstandsskift
/// (visningen får ny identitet pr. figur+tilstand), så der kun kan være ét
/// aktivt klip ad gangen. Klippene har intet lydspor, afspilleren er dæmpet,
/// og der aktiveres aldrig en lydsession.
struct FadedMascotFigureView: View {
    let figure: String
    var state: FadedMascotState? = nil
    var size: CGFloat = 22

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false

    private var clipURL: URL? {
        guard let state, !reduceMotion, !calmMotion, scenePhase == .active else { return nil }
        return FadedMascotFigure.clipURL(figure, state: state)
    }

    var body: some View {
        ZStack {
            Circle().fill(FadedBoardTheme.screenGradient)
            if let clipURL, let state {
                FadedMascotClipView(figure: figure, url: clipURL, playsOnce: state == .faerdig)
                    .id("\(figure).\(state.rawValue)")
            } else if let image = FadedMascotFigure.portraitImage(figure) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: size * 0.6)).foregroundStyle(FadedBoardTheme.accent)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay { Circle().strokeBorder(FadedBoardTheme.accent.opacity(0.55), lineWidth: 1) }
        .accessibilityHidden(true)
    }
}

/// Mindste AVPlayer-baserede klipvisning i app-laget: køafspiller med
/// looper til de gentagne tilstande, enkelt gennemspilning til `faerdig`.
/// Ingen AVAudioSession berøres, og afspilleren er altid dæmpet.
private struct FadedMascotClipView: View {
    let figure: String
    let url: URL
    var playsOnce = false

    @State private var queuePlayer: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    @State private var endObserver: NSObjectProtocol?
    @State private var playedOnce = false

    var body: some View {
        ZStack {
            if playedOnce || queuePlayer == nil {
                if let image = FadedMascotFigure.portraitImage(figure) {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            } else if let queuePlayer {
                VideoPlayer(player: queuePlayer).allowsHitTesting(false)
            }
        }
        .onAppear { start() }
        .onDisappear { stop() }
    }

    private func start() {
        guard !playedOnce, queuePlayer == nil else { return }
        let item = AVPlayerItem(url: url)
        let player = AVQueuePlayer()
        player.isMuted = true
        if playsOnce {
            endObserver = NotificationCenter.default.addObserver(
                forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { _ in
                    playedOnce = true
                    player.pause()
                }
            player.replaceCurrentItem(with: item)
        } else {
            looper = AVPlayerLooper(player: player, templateItem: item)
        }
        queuePlayer = player
        player.play()
    }

    private func stop() {
        queuePlayer?.pause()
        looper?.disableLooping()
        looper = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        queuePlayer?.removeAllItems()
        queuePlayer = nil
    }
}

/// Statusboblen fra boardsene: den lille Young YN i en glasboble ved
/// statusområdet med en kort, reel status. I hvile (ingen aktiv hændelse)
/// skal kaldestedet slet ikke vise boblen — den må aldrig vise en opfundet
/// arbejdsstatus. Er `bot` sat (en anden bot end hovedbotten), vises den
/// bots egen figur i stedet for asset-portrættet: en maskotfigur med
/// FadedMascotFigureView (portræt eller klip efter tonen, se mascotState),
/// en landsbyfigur med VillageBotAvatar — samme figur som i AI-vælgeren
/// og på botprofilen; hovedbotten og kaldesteder uden bot bruger
/// `portraitName`.
struct FadedStatusBubble: View {
    enum Tone {
        case working, ready, waiting, offline, music, film, arcade, pc

        var dot: Color {
            switch self {
            case .working: FadedBoardTheme.accent
            case .ready: FadedColors.green
            case .waiting: .yellow
            case .offline: FadedColors.muted
            case .music: FadedColors.purple
            case .film: FadedBrand.blue
            case .arcade: FadedBrand.mint
            case .pc: FadedColors.purple
            }
        }

        var icon: String? {
            switch self {
            case .music: "music.note"
            case .film: "film"
            case .arcade: "gamecontroller"
            case .pc: "wrench.and.screwdriver"
            default: nil
            }
        }
    }

    let status: String
    // Plan 6, Pakke 5: standardtonen var før `.working`, så et kaldested,
    // der glemte tonen, automatisk signalerede arbejde. Alle nuværende
    // kaldesteder angiver tonen eksplicit (kontrolleret ved søgning:
    // ChatView, AgentHubView, AgentRemoteDesktop, ContinueView,
    // MusicPlayingView), så standarden er nu den neutrale `.waiting` —
    // aktivitet (`.working`) skal vælges bevidst ud fra en reel,
    // aktiv opgave hos kalderen, aldrig arves som standard.
    var tone: Tone = .waiting
    var portraitName: String = FadedMascot.defaultPortraitName
    /// Den valgte bot, når den ikke er hovedbotten. Står sidst med
    /// standardværdien nil, så eksisterende kaldesteder (hub, musik,
    /// film, fjernskrivebord) er uændrede.
    var bot: VillageBot? = nil

    @Environment(\.dynamicTypeSize) private var typeSize

    /// Maskotfigurens tilstand ud fra boblens tone. Kun faktiske
    /// hændelsestoner giver et klip: arbejde, bekræftet resultat, musik,
    /// film, arkade og pc. Ventende og offline er ingen af delene —
    /// offline er ikke dokumenteret hvile, så `sovende` vises aldrig
    /// ud fra den; begge viser figurens portræt.
    private var mascotState: FadedMascotState? {
        switch tone {
        case .working: .arbejder
        case .ready: .faerdig
        case .music: .musik
        case .film: .film
        case .arcade: .arkade
        case .pc: .pc
        case .waiting, .offline: nil
        }
    }

    @ViewBuilder private var portrait: some View {
        if let bot, FadedMascotFigure.isFigure(bot.villageFigure) {
            FadedMascotFigureView(figure: bot.villageFigure, state: mascotState, size: 22)
        } else if let bot {
            VillageBotAvatar(bot: bot, size: 22, radius: 11)
        } else {
            FadedMascotPortrait(name: portraitName, size: 22)
        }
    }

    // Runde E (20D/20F): status gives altid som tekst, og teksten må
    // aldrig klippes af stor skrift. Ved almindelig skrift står portræt,
    // prik og tekst på én række som før; ved tilgængelighedsstørrelser
    // stables de lodret, så hele statusteksten kan ombrydes og læses.
    // Der er ingen animation i boblen — kun den ene lille Young YN fra
    // det eksisterende maskotmateriale ovenfor.
    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 7))
        return layout {
            HStack(spacing: 7) {
                portrait
                Circle().fill(tone.dot).frame(width: 8, height: 8).accessibilityHidden(true)
                if let icon = tone.icon {
                    Image(systemName: icon).font(.caption2.bold()).foregroundStyle(tone.dot).accessibilityHidden(true)
                }
            }
            Text(status).font(.caption.bold())
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .fadedGlassSurface(radius: 18, tint: FadedBoardTheme.glassTint)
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
