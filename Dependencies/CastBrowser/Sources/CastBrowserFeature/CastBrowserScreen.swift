import SwiftUI
import WebKit
import GoogleCast
import Combine
import UIKit
import AVFoundation

let castWebsiteProfile = UUID(uuidString: "81462E40-5CCA-41CF-A5CE-AE1CD75E6A48")!

public typealias CastFilmAdvisor = @MainActor (@escaping @MainActor (FilmPlaybackRequest) -> Void) -> AnyView

public extension EnvironmentValues {
    @Entry var filmPosterVisible: Bool = false
}

@MainActor public struct CastBrowserScreen: View {
    @StateObject private var model: CastAppModel
    @State private var showLibrary = false
    @State private var browserOpened = false
    @State private var showSettings = false
    @State private var showAdvisor = false
    @State private var advisedPlayback: FilmPlaybackRequest?
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var hostColorScheme
    private var look = FilmLook()
    private let onBack: (() -> Void)?
    private let isVisible: Bool
    private let filmAdvisor: CastFilmAdvisor?
    private let filmLibrary: (@MainActor () -> AnyView)?
    private let filmShelf: (@MainActor () -> AnyView)?
    private let filmLibraryDismissed: (@MainActor () -> Void)?
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    public init() {
        onBack = nil
        isVisible = true
        filmAdvisor = nil
        filmLibrary = nil
        filmShelf = nil
        filmLibraryDismissed = nil
        _ = Self.castContext
        _model = StateObject(wrappedValue: CastAppModel())
    }

    init(model: CastAppModel, onBack: (() -> Void)? = nil, isVisible: Bool = true,
         filmAdvisor: CastFilmAdvisor? = nil, filmLibrary: (@MainActor () -> AnyView)? = nil,
         filmShelf: (@MainActor () -> AnyView)? = nil,
         filmLibraryDismissed: (@MainActor () -> Void)? = nil) {
        self.onBack = onBack
        self.isVisible = isVisible
        self.filmAdvisor = filmAdvisor
        self.filmLibrary = filmLibrary
        self.filmShelf = filmShelf
        self.filmLibraryDismissed = filmLibraryDismissed
        _ = Self.castContext
        _model = StateObject(wrappedValue: model)
    }

    public static func clearWebsiteData() {
        WKWebsiteDataStore(forIdentifier: castWebsiteProfile).removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast, completionHandler: {}
        )
    }

    private static let castContext: GCKCastContext = {
        let criteria = GCKDiscoveryCriteria(applicationID: kGCKDefaultMediaReceiverApplicationID)
        let options = GCKCastOptions(discoveryCriteria: criteria)
        options.stopReceiverApplicationWhenEndingSession = false
        GCKCastContext.setSharedInstanceWith(options)
        let context = GCKCastContext.sharedInstance()
        context.useDefaultExpandedMediaControls = true
        return context
    }()

    public var body: some View {
        let palette = look.palette(for: hostColorScheme)
        NavigationStack {
            VStack(spacing: 0) {
                FadedMediaPicker("Vis i Film", selection: $model.selectedTab,
                                 values: [.home, .browser, .videos, .remote], icons: [.browser: FadedActionSymbol.browser]) { page in
                    switch page {
                    case .home: return "Overblik"
                    case .browser: return "Browser"
                    case .videos: return "Videoer"
                    case .remote: return "TV"
                    }
                }
                .frame(maxWidth: 720)
                FilmLaunchPanel(launch: model.filmLaunch)
                selectedPage
            }
            .background {
                if isVisible {
                    FilmCanvas(palette: palette, normal: look.normal,
                               allowsMotion: model.selectedTab == .home && !model.hasActiveMedia &&
                                   !showSettings && !showLibrary && !showAdvisor)
                }
            }
            .navigationTitle("Film").navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if let onBack {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Tilbage", systemImage: "chevron.left", action: onBack)
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Indstillinger til Film", systemImage: "gearshape") { showSettings = true }
                        .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                    CastButton().frame(width: 44, height: 44).accessibilityLabel("Vælg Chromecast")
                }
            }
            .sheet(isPresented: $showSettings) { SettingsSheet(model: model).filmPresentation() }
            .sheet(isPresented: $showLibrary, onDismiss: { filmLibraryDismissed?() }) {
                if let filmLibrary {
                    filmLibrary().filmPresentation().environment(\.filmPosterVisible, isVisible)
                }
            }
            .sheet(isPresented: $showAdvisor, onDismiss: takeAdvisedPlayback) {
                if let filmAdvisor {
                    filmAdvisor { request in
                        advisedPlayback = request
                        showAdvisor = false
                    }.filmPresentation()
                }
            }
        }
        .onAppear { model.observeCastSession() }
        .onChange(of: model.selectedTab, initial: true) {
            if model.selectedTab == .browser { browserOpened = true }
        }
        .onReceive(timer) { tick in
            if phase == .active { model.refreshRemote(tick: tick) }
        }
        .onChange(of: phase) { _, value in
            if value == .inactive, !model.castInBackground { model.prepareForScreenLock() }
            if value == .background { model.enteredBackground() }
            if value == .active {
                model.castBackground.stop()
                if let receipt = model.transferMeter?.finishBackground() { model.relayReceipt = receipt }
                model.castInBackground = false
                model.refreshAfterReconnect()
            }
        }
        .alert("Fortsæt afspilning?", isPresented: Binding(
            get: { model.resumePromptVideo != nil },
            set: { if !$0 { model.cancelResumePrompt() } }
        )) {
            Button("Fortsæt fra \(model.resumePromptPosition.clockString)") { model.chooseResume(continueFromSaved: true) }
            Button("Start forfra") { model.chooseResume(continueFromSaved: false) }
            Button("Annuller", role: .cancel) { model.cancelResumePrompt() }
        } message: {
            Text("Vil du fortsætte \(model.resumePromptVideo?.title ?? "videoen") fra \(model.resumePromptPosition.clockString)?")
        }
        .foregroundStyle(Style.ink)
        .tint(look.tint(for: palette))
        .environment(\.colorScheme, palette.colorScheme)
        .environment(\.filmPalette, palette)
        .environment(\.filmHostScheme, hostColorScheme)
    }

    private func takeAdvisedPlayback() {
        guard let request = advisedPlayback else { return }
        advisedPlayback = nil
        model.filmLaunch.begin(request)
    }

    private var selectedPage: some View {
        let browserSelected = model.selectedTab == .browser
        return ZStack {
            if browserOpened || browserSelected {
                // Keep the live WKWebView mounted for playback and history.
                // The other pages have translucent surfaces, so hide its pixels too.
                BrowserScreen(model: model, isVisible: browserSelected && isVisible)
                    .opacity(browserSelected ? 1 : 0)
                    .animation(nil, value: browserSelected)
                    .allowsHitTesting(browserSelected)
                    .accessibilityHidden(!browserSelected)
            }
            if !browserSelected {
                Group {
                    switch model.selectedTab {
                    case .home:
                        HomeScreen(model: model,
                                   openFilmAdvisor: filmAdvisor == nil ? nil : { showAdvisor = true },
                                   openFilmLibrary: filmLibrary == nil ? nil : { showLibrary = true },
                                   filmShelf: filmShelf)
                            .environment(\.filmPosterVisible, isVisible && !model.hasActiveMedia &&
                                         !showSettings && !showLibrary && !showAdvisor)
                    case .browser: Color.clear
                    case .videos: VideosScreen(model: model)
                    case .remote: RemoteScreen(model: model)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// Keeps CastBrowser's web view mounted while the host switches between pages.
@MainActor public struct CastBrowserHost<Content: View>: View {
    private let isSelected: Bool
    private let background: AnyView
    private let showsPlaybackControls: Bool
    private let onOpen: () -> Void
    private let onBack: (() -> Void)?
    private let onPhoneCastWake: (Bool) -> Void
    private let pcRelayID: String?
    private let pcRelay: CastPCRelay?
    private let pcRelayWithContext: CastPCRelayWithContext?
    private let filmAnalysis: CastFilmAnalysis?
    private let filmSpeech: CastFilmSpeech?
    private let phoneFilmHelp: (@MainActor () -> AnyView)?
    private let phoneFilmPrompt: (@MainActor (CastFilmCompanionPrompt) -> AnyView)?
    private let filmAdvisor: CastFilmAdvisor?
    private let filmLibrary: (@MainActor () -> AnyView)?
    private let filmShelf: (@MainActor () -> AnyView)?
    private let filmLibraryDismissed: (@MainActor () -> Void)?
    private let content: () -> Content
    @Environment(\.scenePhase) private var phase
    @State private var model: CastAppModel?
    @State private var playingOnPhone = false

    public init(isSelected: Bool, background: AnyView, showsPlaybackControls: Bool = true,
                onOpen: @escaping () -> Void, onBack: (() -> Void)? = nil, onPhoneCastWake: @escaping (Bool) -> Void = { _ in },
                pcRelayID: String? = nil, pcRelay: CastPCRelay? = nil,
                pcRelayWithContext: CastPCRelayWithContext? = nil,
                filmAnalysis: CastFilmAnalysis? = nil,
                filmSpeech: CastFilmSpeech? = nil,
                phoneFilmHelp: (@MainActor () -> AnyView)? = nil,
                phoneFilmPrompt: (@MainActor (CastFilmCompanionPrompt) -> AnyView)? = nil,
                filmAdvisor: CastFilmAdvisor? = nil,
                filmLibrary: (@MainActor () -> AnyView)? = nil,
                filmShelf: (@MainActor () -> AnyView)? = nil,
                filmLibraryDismissed: (@MainActor () -> Void)? = nil,
                @ViewBuilder content: @escaping () -> Content) {
        self.isSelected = isSelected
        self.background = background
        self.showsPlaybackControls = showsPlaybackControls
        self.onOpen = onOpen
        self.onBack = onBack
        self.onPhoneCastWake = onPhoneCastWake
        self.pcRelayID = pcRelayID
        self.pcRelay = pcRelay
        self.pcRelayWithContext = pcRelayWithContext
        self.filmAnalysis = filmAnalysis
        self.filmSpeech = filmSpeech
        self.phoneFilmHelp = phoneFilmHelp
        self.phoneFilmPrompt = phoneFilmPrompt
        self.filmAdvisor = filmAdvisor
        self.filmLibrary = filmLibrary
        self.filmShelf = filmShelf
        self.filmLibraryDismissed = filmLibraryDismissed
        self.content = content
    }

    public var body: some View {
        ZStack {
            if let model {
                CastBrowserScreen(model: model, onBack: onBack, isVisible: isSelected,
                                  filmAdvisor: filmAdvisor, filmLibrary: filmLibrary, filmShelf: filmShelf,
                                  filmLibraryDismissed: filmLibraryDismissed)
                    .fadedWallpaperPaused(!isSelected || playingOnPhone)
                    .opacity(isSelected ? 1 : 0)
                    .animation(nil, value: isSelected)
                    .allowsHitTesting(isSelected)
                    .accessibilityHidden(!isSelected)
                    .background(CastWakeObserver(model: model, update: onPhoneCastWake))
            }
            // The host may contain a TabView and bottom chat composers. Give the
            // player its own layout space rather than an inset those hosts can lose.
            VStack(spacing: 0) {
                content().frame(maxWidth: .infinity, maxHeight: .infinity)
                if showsPlaybackControls && !isSelected, let model {
                    playbackBar(model)
                }
            }
            .background {
                if !isSelected && model != nil { background.fadedWallpaperPaused(true) }
            }
            .fadedWallpaperPaused(isSelected || playingOnPhone)
            .opacity(isSelected ? 0 : 1)
            .animation(nil, value: isSelected)
            .allowsHitTesting(!isSelected)
            .accessibilityHidden(isSelected)
        }
        .task(id: isSelected) {
            if isSelected && model == nil {
                let controller = CastAppModel()
                controller.pcRelay = pcRelay
                controller.pcRelayWithContext = pcRelayWithContext
                controller.filmAnalysis = filmAnalysis
                controller.filmSpeech = filmSpeech
                controller.phoneFilmHelp = phoneFilmHelp
                controller.phoneFilmPrompt = phoneFilmPrompt
                model = controller
                if let page = CastLibraryBridge.takePending() { controller.open(.init(title: page.host ?? "Film", url: page.absoluteString)) }
                if CastLibraryBridge.takeControls(for: controller) { controller.selectedTab = .remote }
                if let intent = CastLibraryBridge.takePlay() {
                    controller.filmLaunch.begin(intent.request, onSavePage: intent.onSavePage)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: CastLibraryBridge.openRequested)) { _ in
            if let model, let page = CastLibraryBridge.takePending() {
                model.filmLaunch.cancel()
                model.open(.init(title: page.host ?? "Film", url: page.absoluteString))
            }
            if !isSelected { onOpen() }
        }
        .onReceive(NotificationCenter.default.publisher(for: CastLibraryBridge.controlsRequested)) { _ in
            if let model, CastLibraryBridge.takeControls(for: model) { model.selectedTab = .remote; onOpen() }
        }
        .onReceive(NotificationCenter.default.publisher(for: CastLibraryBridge.playRequested)) { _ in
            if let model, let intent = CastLibraryBridge.takePlay() {
                model.filmLaunch.begin(intent.request, onSavePage: intent.onSavePage)
            }
            if !isSelected { onOpen() }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("FadedAIMusicPlaying"))) { _ in
            if playingOnPhone { model?.browser.webView.pauseAllMediaPlayback(completionHandler: nil); playingOnPhone = false }
        }
        .onChange(of: pcRelayID) { _, _ in
            model?.pcSwitchID = nil
            model?.pcSwitchFailure = nil
            model?.pcRelay = pcRelay
            model?.pcRelayWithContext = pcRelayWithContext
            model?.filmAnalysis = filmAnalysis
            model?.filmSpeech = filmSpeech
        }
        .task(id: model != nil && phase == .active) {
            guard phase == .active, let webView = model?.browser.webView else { return }
            while !Task.isCancelled {
                if webView.url != nil {
                    let state = await webView.requestMediaPlaybackState()
                    let playing = state == .playing
                    if !Task.isCancelled && playingOnPhone != playing {
                        playingOnPhone = playing
                        if playing { NotificationCenter.default.post(name: Notification.Name("FadedAILocalVideoPlaying"), object: nil) }
                    }
                }
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
            }
        }
    }

    private func playbackBar(_ model: CastAppModel) -> some View {
        CastPlaybackBar(model: model, playingOnPhone: playingOnPhone, open: onOpen,
                        pausePhone: { playingOnPhone = false })
    }
}

@MainActor private struct CastWakeObserver: View {
    @ObservedObject var model: CastAppModel
    @Environment(\.scenePhase) private var phase
    let update: (Bool) -> Void

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .onChange(of: phase == .active && model.needsPhoneAwake, initial: true) { _, value in update(value) }
            .onChange(of: "\(model.hasActiveMedia)|\(model.nowPlayingTitle)|\(Int(model.playbackPosition.isFinite ? model.playbackPosition : 0))|\(model.isPlaying)|\(model.transferState == .running)|\(model.needsStatusCheck)|\(model.attemptID)", initial: true) { _, _ in
                CastLibraryBridge.update(model)
            }
            .onDisappear { update(false) }
    }
}

@MainActor private struct CastPlaybackBar: View {
    @ObservedObject var model: CastAppModel
    let playingOnPhone: Bool
    let open: () -> Void
    let pausePhone: () -> Void

    var body: some View {
        if model.hasActiveMedia || model.canRetryCast || playingOnPhone { controls }
    }

    private var controls: some View {
        let television = model.hasActiveMedia || model.canRetryCast
        let pause = television ? model.isPlaying : playingOnPhone
        return HStack(spacing: 8) {
            Button {
                model.selectedTab = television ? .remote : .browser
                open()
            } label: {
                Label(television ? model.connectionTitle : "Tilbage til afspilleren", systemImage: television ? "tv" : "play.rectangle")
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            Button {
                if model.canRetryCast { model.retryCast() }
                else if television { model.togglePlayback() }
                else { model.browser.webView.pauseAllMediaPlayback(completionHandler: pausePhone) }
            } label: {
                Image(systemName: model.canRetryCast ? "arrow.clockwise" : pause ? "pause.fill" : "play.fill")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(model.canRetryCast ? model.retryPlaybackTitle : pause ? "Sæt afspilning på pause" : "Fortsæt afspilning")
            .disabled(television && !model.canRetryCast && !model.canControlConfirmedPlayback)
        }
        .buttonStyle(.plain)
        .font(.subheadline.weight(.semibold))
        .padding(.leading, 14).padding(.trailing, 5)
        .filmSurface(radius: 16, glass: true)
        .padding(.horizontal, 12).padding(.vertical, 4)
    }
}

enum Style {
    static let midnight = rgb(13, 39, 66)
    static let sunset = rgb(255, 148, 74)
    static let accent = FilmTone(light: rgb(25, 85, 62), dark: rgb(63, 232, 255))
    static let canvas = FilmTone(light: rgb(251, 245, 229), dark: rgb(7, 17, 30), oled: .black)
    static let card = FilmTone(light: rgb(255, 251, 240), dark: rgb(20, 36, 54), oled: rgb(23, 24, 31))
    static let raised = FilmTone(light: rgb(240, 232, 210), dark: rgb(30, 48, 68), oled: rgb(30, 31, 41))
    static let ink = FilmTone(light: rgb(18, 49, 39), dark: rgb(242, 247, 255))
    static let muted = FilmTone(light: rgb(69, 86, 73), dark: rgb(193, 212, 236))
    static let actionInk = FilmTone(light: .white, dark: rgb(18, 20, 48))
    static let title = Font.system(.title2, design: .default, weight: .bold)
    static let body = Font.system(.body, design: .default)
    static let meta = Font.system(.caption, design: .default)
    static let small: CGFloat = 8
    static let space: CGFloat = 16
    static let radius: CGFloat = 22

    private static func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color {
        Color(red: red / 255, green: green / 255, blue: blue / 255)
    }
}

enum AppTab: Hashable { case home, browser, videos, remote }

struct VideoCandidate: Identifiable, Codable, Equatable {
    var id: String { url }
    let url: String
    let mime: String
    let title: String
    let pageTitle: String
    let pageURL: String
    let poster: String?
    let duration: Double
    let isDirect: Bool
    let subtitles: [SubtitleCandidate]
    let isHLSMaster: Bool?
    let hasAudioTrack: Bool?
}

struct SubtitleCandidate: Codable, Equatable {
    let url: String
    let name: String
    let language: String
    let mime: String
}

struct RecentCast: Identifiable, Codable {
    var id: String { video.pageURL + "|" + video.title }
    let video: VideoCandidate
    let castAt: Date
    var receiverAttempt: UUID?
}

struct BrowserLink: Identifiable, Codable, Equatable {
    var id: String { url }
    var title: String
    var url: String
}
