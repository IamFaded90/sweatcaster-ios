import CastBrowserFeature
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UserNotifications

struct EntertainmentBackdrop: View {
    var body: some View { FilmBackground() }
}

/// Chromecast must reach the relay itself, even when the phone is connected over Tailscale.
struct CastHomePairing {
    let server: Server
    private let activeHome: LiveAPI?

    init?(active: LiveAPI?, savedHomeAddress: String?) {
        guard let active else { return nil }
        if active.server.profile == .home {
            server = active.server
            activeHome = active
        } else {
            guard let address = savedHomeAddress, let home = try? Server(address),
                  home.profile == .home else { return nil }
            server = home
            activeHome = nil
        }
    }

    func connection(loadToken: (String) throws -> String = Pairing.load) throws -> LiveAPI {
        if let activeHome { return activeHome }
        return try LiveAPI(server: server, token: loadToken(server.address))
    }
}

@MainActor struct EntertainmentView<Content: View>: View {
    @State private var castWakeID = UUID()
    @StateObject private var filmVoice = FilmAppSpeech()
    @StateObject private var viewingStore = FilmViewingShelfStore()
    let isSelected: Bool
    let background: AnyView
    let showsPlaybackControls: Bool
    let api: LiveAPI?
    var savedHomeAddress: String? = nil
    let onOpen: () -> Void
    let onBack: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        let home = CastHomePairing(active: api, savedHomeAddress: savedHomeAddress)
        let relayID = api.map { $0.queueTargetID + "|" + (home?.server.address ?? "") }
        let relay: CastPCRelay? = home.map { pairing in
            { source, page in try await pairing.connection().castRelayURL(source: source, page: page) }
        }
        let relayWithContext: CastPCRelayWithContext? = home.map { pairing in
            { source, page, userAgent in
                try await pairing.connection().castRelayURL(source: source, page: page, userAgent: userAgent)
            }
        }
        let filmAnalysis: CastFilmAnalysis? = api.map { connection in
            { request in
                try await connection.moduleJSON("film-companion", upload: JSONEncoder().encode(request),
                                                 timeout: 100, maximumBytes: 400_000)
            }
        }
        let filmSpeech: CastFilmSpeech = { text, language in filmVoice.speak(text, language: language, api: api) }
        CastBrowserHost(isSelected: isSelected, background: background,
                        showsPlaybackControls: showsPlaybackControls, onOpen: onOpen, onBack: onBack,
                        onPhoneCastWake: { ChatScreenWake.hold(castWakeID, whileReplying: $0) },
                        pcRelayID: relayID, pcRelay: relay, pcRelayWithContext: relayWithContext,
                        filmAnalysis: filmAnalysis,
                        filmSpeech: filmSpeech, phoneFilmHelp: { AnyView(PhoneFilmCompanionView()) },
                        phoneFilmPrompt: { AnyView(PhoneFilmCompanionView(initialPrompt: $0)) },
                        filmAdvisor: { choose in AnyView(FilmAdvisorView(api: api, choose: choose)) },
                        filmLibrary: { AnyView(FilmViewingShelfView(store: viewingStore).modifier(FilmShelfTheme())) },
                        filmShelf: { AnyView(FilmViewingStrip(store: viewingStore).modifier(FilmShelfTheme())) },
                        filmLibraryDismissed: { viewingStore.finishLibraryDismissal() }, content: content)
            .alert("Min se-liste", isPresented: Binding(get: { viewingStore.problem != nil }, set: {
                if !$0 { viewingStore.problem = nil }
            })) {
                Button("Luk") { viewingStore.problem = nil }
            } message: { Text(viewingStore.problem ?? "") }
            .alert("Oplæsning", isPresented: Binding(get: { filmVoice.notice != nil }, set: { if !$0 { filmVoice.notice = nil } })) {
                Button("Luk") { filmVoice.notice = nil }
            } message: { Text(filmVoice.notice ?? "") }
    }
}

private enum PhoneFilmMetadata {
    struct Show: Decodable, Identifiable {
        let id: Int
        let name: String
        let url: URL
        let premiered: String?
        var year: Int? { premiered.flatMap { Int($0.prefix(4)) } }
        var permitted: Bool {
            id > 0 && name.utf8.count <= 200 && url.scheme == "https"
                && ["tvmaze.com", "www.tvmaze.com"].contains(url.host?.lowercased() ?? "")
        }
    }

    private struct SearchResult: Decodable { let show: Show }
    private struct RemoteEpisode: Decodable {
        let id: Int
        let season: Int
        let number: Int?
        let name: String
        let airstamp: String?
        let airdate: String?
    }

    static func findSeries(_ title: String) async throws -> [Show] {
        var url = URLComponents(string: "https://api.tvmaze.com/search/shows")!
        url.queryItems = [URLQueryItem(name: "q", value: title)]
        guard let query = url.url else { throw PhoneFilmLibrary.Failure.invalid }
        let result = try await request([SearchResult].self, from: query)
        return Array(result.map(\.show).filter(\.permitted).prefix(10))
    }

    static func episodes(for id: Int) async throws -> [PhoneFilmLibrary.Episode] {
        guard id > 0, let url = URL(string: "https://api.tvmaze.com/shows/\(id)/episodes")
        else { throw PhoneFilmLibrary.Failure.invalid }
        let raw = try await request([RemoteEpisode].self, from: url)
        guard raw.count <= 1_000 else { throw PhoneFilmLibrary.Failure.unavailable }
        let iso = ISO8601DateFormatter()
        return raw.compactMap { episode in
            guard episode.id > 0, episode.season > 0, let number = episode.number, number > 0,
                  episode.name.utf8.count <= 240 else { return nil }
            return PhoneFilmLibrary.Episode(id: episode.id, season: episode.season, number: number,
                title: episode.name, airsAt: episode.airstamp.flatMap { iso.date(from: $0) }, airDate: episode.airdate)
        }.sorted { ($0.season, $0.number, $0.id) < ($1.season, $1.number, $1.id) }
    }

    private static func request<T: Decodable>(_ type: T.Type, from url: URL) async throws -> T {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (bytes, result) = try await session.bytes(for: request)
        guard let http = result as? HTTPURLResponse, http.statusCode == 200,
              http.url?.host?.lowercased() == "api.tvmaze.com",
              http.expectedContentLength <= 2_500_000 else { throw PhoneFilmLibrary.Failure.unavailable }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 2_500_000 else { throw PhoneFilmLibrary.Failure.unavailable }
            data.append(byte)
        }
        try Task.checkCancellation()
        return try JSONDecoder().decode(type, from: data)
    }
}

@MainActor final class FilmViewingShelfStore: ObservableObject {
    enum Action {
        case open(PhoneFilmLibrary.Target)
        case search(PhoneFilmLibrary.Target)
    }

    @Published private(set) var shelf = PhoneFilmLibrary.Shelf()
    @Published private(set) var ready = false
    @Published private(set) var pages: [CastLibraryBridge.Item] = []
    private var pagesByKey: [String: CastLibraryBridge.Item] = [:]
    @Published var problem: String?
    var pendingLibraryAction: Action?
    private let root = URL.applicationSupportDirectory.appending(path: "FadedAI", directoryHint: .isDirectory)
    private var path: URL { root.appending(path: "film-viewing-shelf.json") }
    private var files: LocalFileStore { .init(root: root, maximumBytes: 16_000_000) }

    func load() throws {
        refreshPages()
        do {
            let loaded = try files.read(PhoneFilmLibrary.Shelf.self, from: path)
            guard loaded.valid else { throw PhoneFilmLibrary.Failure.invalid }
            shelf = loaded
            ready = true
        } catch let failure where LocalFileStore.isMissing(failure) {
            shelf = .init()
            ready = true
        } catch { ready = false; throw error }
    }

    func commit(_ edit: (inout PhoneFilmLibrary.Shelf) throws -> Void) throws {
        guard ready else { throw PhoneFilmLibrary.Failure.invalid }
        var latest: PhoneFilmLibrary.Shelf
        do { latest = try files.read(PhoneFilmLibrary.Shelf.self, from: path) }
        catch let failure where LocalFileStore.isMissing(failure) { latest = .init() }
        guard latest.valid, latest == shelf else { throw PhoneFilmLibrary.Failure.invalid }
        try edit(&latest)
        guard latest.valid else { throw PhoneFilmLibrary.Failure.invalid }
        try files.write(latest, to: path)
        shelf = latest
    }

    func update(_ id: UUID, _ edit: (inout PhoneFilmLibrary.Entry) -> Void) throws {
        try commit { data in
            guard var item = data.entries.first(where: { $0.id == id }) else { throw PhoneFilmLibrary.Failure.invalid }
            edit(&item)
            try data.replace(item)
        }
    }

    func refreshPages() {
        let available = CastLibraryBridge.linkableItems()
        pagesByKey = Dictionary(available.map { ($0.pageKey, $0) }, uniquingKeysWith: { first, _ in first })
        pages = available
    }

    func page(for target: PhoneFilmLibrary.Target) -> CastLibraryBridge.Item? {
        guard let key = target.pageKey else { return nil }
        return pagesByKey[key]
    }

    // When only a series page is known, name that destination explicitly.
    // An episode button must never silently open a different episode.
    func destination(for entry: PhoneFilmLibrary.Entry) -> PhoneFilmLibrary.Target? {
        let next = entry.cardTarget(asOf: .now)
        if page(for: next) != nil { return next }
        return page(for: entry.titleTarget) == nil ? nil : entry.titleTarget
    }

    func connect(_ key: String?, to target: PhoneFilmLibrary.Target) throws {
        if let key, CastLibraryBridge.savedItem(key: key) == nil {
            refreshPages()
            throw PhoneFilmLibrary.Failure.unavailable
        }
        try commit { data in
            guard var item = data.entries.first(where: { $0.id == target.entryID }) else {
                throw PhoneFilmLibrary.Failure.invalid
            }
            try item.setPageKey(key, for: target)
            try data.replace(item)
        }
        refreshPages()
    }

    // Both the strip and the full library wait for their own last sheet to
    // close. Clearing the action first prevents replays on a later dismissal.
    func finishLibraryDismissal() {
        guard let pending = pendingLibraryAction else { return }
        pendingLibraryAction = nil
        perform(pending)
    }

    func perform(_ action: Action) {
        let target: PhoneFilmLibrary.Target
        switch action {
        case .open(let value), .search(let value): target = value
        }
        guard ready, shelf.entries.contains(where: { $0.contains(target) }) else {
            problem = "Titlen er ændret. Vælg den igen i se-listen."
            return
        }
        switch action {
        case .open:
            guard let key = target.pageKey, CastLibraryBridge.openSavedPage(key: key) else {
                refreshPages()
                problem = "Den gemte side mangler. Tryk på titlen, og vælg en ny side."
                return
            }
        case .search:
            CastLibraryBridge.play(FilmPlaybackRequest(title: target.query), onSavePage: { [weak self] key in
                do { try self?.connect(key, to: target) }
                catch { self?.problem = "Siden blev gemt, men kortet kunne ikke opdateres. Vælg siden i se-listen." }
            })
        }
    }

    func remove(_ entry: PhoneFilmLibrary.Entry) throws {
        try commit { $0.entries.removeAll { $0.id == entry.id } }
        cancel(entry)
    }

    func cancel(_ entry: PhoneFilmLibrary.Entry) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [entry.reminderID])
    }

    func remind(_ entry: PhoneFilmLibrary.Entry, for episode: PhoneFilmLibrary.Episode) async throws {
        guard let date = episode.airsAt, date.timeIntervalSinceNow > 60,
              shelf.entries.first(where: { $0.id == entry.id })?.upcoming(asOf: .now) == episode
        else { throw PhoneFilmLibrary.Failure.reminder }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            guard try await center.requestAuthorization(options: [.alert, .sound]) else { throw PhoneFilmLibrary.Failure.reminder }
        case .authorized, .provisional, .ephemeral: break
        default: throw PhoneFilmLibrary.Failure.reminder
        }
        try Task.checkCancellation()
        guard date.timeIntervalSinceNow > 60 else { throw PhoneFilmLibrary.Failure.reminder }
        let content = UNMutableNotificationContent()
        content.title = "Ny episode"
        content.body = "\(entry.title) · sæson \(episode.season), afsnit \(episode.number)."
        content.sound = .default
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        var fields = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        fields.timeZone = utc.timeZone
        let trigger = UNCalendarNotificationTrigger(dateMatching: fields, repeats: false)
        try await center.add(UNNotificationRequest(identifier: entry.reminderID, content: content, trigger: trigger))
        do { try update(entry.id) { $0.reminderEpisode = episode.id } }
        catch { cancel(entry); throw error }
    }
}

/// CastBrowser supplies the effective scheme after applying the Film override.
/// Keep this mapping local to the film shelf and its sheets.
private struct FilmShelfTheme: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.fadedPalette) private var host
    @AppStorage(FilmAppearance.storageKey) private var appearance = FilmAppearance.followApp.rawValue
    @AppStorage(AppStorageKeys.appearanceMode) private var appMode = FadedAppearance.system

    func body(content: Content) -> some View {
        let normal = appMode == .normal && FilmAppearance(storedValue: appearance) == .followApp
        let theme: FadedTheme = normal ? .normal : scheme == .light ? .day : host.theme == .oled ? .oled : .faded
        content.environment(\.fadedPalette, FadedPalette(theme: theme))
    }
}

// The cells observe the horizontal scroll, the row observes the vertical shelf.
private struct FilmPosterRow<Content: View>: View {
    @Environment(\.filmPosterVisible) private var hostVisible
    @State private var rowVisible = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) { content() }
            .environment(\.filmPosterVisible, hostVisible && rowVisible)
            .onScrollVisibilityChange(threshold: 0.01) { rowVisible = $0 }
    }
}

private struct FilmPosterTransition: ViewModifier {
    let id: UUID
    let namespace: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false

    @ViewBuilder func body(content: Content) -> some View {
        if reducedMotion || calmMotion {
            content
        } else {
            content.navigationTransition(.zoom(sourceID: id, in: namespace))
        }
    }
}

// One soft pass. Removing the placeholder removes the animation and cancels the delay.
private struct FilmPosterGlint: View {
    @State private var visible = false
    @State private var swept = false

    var body: some View {
        GeometryReader { proxy in
            if visible {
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
        .clipped()
        .allowsHitTesting(false)
        .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
    }
}

/// The same artwork is used on the shelf, in history and in the queue.
/// A user-picked cover belongs to its shelf entry only.
@MainActor struct FilmShelfPoster: View {
    private let title: String
    private let series: Bool
    private let favorite: Bool
    private let photo: Data?
    private let page: CastLibraryBridge.Item?
    private let showWholeImage: Bool
    private let cinematic: Bool
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @Environment(\.filmPosterVisible) private var filmPosterVisible
    @Environment(\.scenePhase) private var scene
    @State private var decoding: (key: String, id: UUID)?
    @State private var cached: (key: String, image: UIImage)?
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(entry: PhoneFilmLibrary.Entry, page: CastLibraryBridge.Item?, showWholeImage: Bool = false,
         cinematic: Bool = false) {
        title = entry.title
        series = entry.kind == .series
        favorite = entry.favorite
        photo = entry.posterJPEG
        self.page = page
        self.showWholeImage = showWholeImage
        self.cinematic = cinematic
    }

    init(page: CastLibraryBridge.Item, title: String) {
        self.title = title
        self.page = page
        series = false
        favorite = false
        photo = nil
        showWholeImage = false
        cinematic = false
    }

    @ViewBuilder private func artwork(_ poster: UIImage) -> some View {
        if showWholeImage {
            if !reduceTransparency {
                Image(uiImage: poster).resizable().scaledToFill().blur(radius: 24).opacity(0.32)
            }
            Image(uiImage: poster).resizable().scaledToFit()
                .padding(.vertical, cinematic && !reduceTransparency ? 28 : 0)
        } else {
            Image(uiImage: poster).resizable().scaledToFill()
        }
    }

    var body: some View {
        palette.raised.overlay {
            if let data = photo, let poster = UIImage(data: data),
               poster.size.width <= 480, poster.size.height <= 480 {
                artwork(poster)
            } else if let cached, cached.key == page?.pageKey {
                artwork(cached.image)
            } else {
                // A typographic ticket from the real title, never a stand-in film still.
                let accent = series ? palette.purple : palette.cyan
                LinearGradient(colors: [accent.opacity(0.25), palette.raised, accent.opacity(0.13)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if let decoding, decoding.key == page?.pageKey, photo == nil,
                   !showWholeImage, filmPosterVisible, scene == .active, !reducedMotion, !calmMotion {
                    FilmPosterGlint().id(decoding.id).transition(.identity)
                }
                VStack(spacing: 6) {
                    Image(systemName: series ? "tv" : "film").foregroundStyle(accent)
                    Text(title.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased())
                        .font(.system(.title, design: .rounded).bold()).foregroundStyle(palette.text)
                        .minimumScaleFactor(0.5).lineLimit(1)
                }.padding(6)
            }
        }
        .clipShape(.rect(cornerRadius: cinematic ? 0 : 12))
        .mask {
            if cinematic && !reduceTransparency {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.1),
                    .init(color: .black, location: showWholeImage ? 0.9 : 0.75),
                    .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            } else { Color.black }
        }
        .animation(cinematic && !reducedMotion && !calmMotion ? .easeOut(duration: 0.22) : nil, value: cached?.key)
        .overlay(alignment: .topTrailing) {
            if favorite {
                Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow)
                    .padding(6).background(.black.opacity(0.7), in: Circle()).padding(cinematic ? 18 : 5)
            }
        }
        .accessibilityHidden(true)
        .task(id: photo == nil ? page?.pageKey : nil) {
            decoding = nil
            cached = nil
            guard photo == nil, let page, let bytes = page.cachedPosterData else { return }
            guard !Task.isCancelled else { return }
            let request = UUID()
            decoding = (page.pageKey, request)
            defer { if decoding?.id == request { decoding = nil } }
            let thumbnail = await Task.detached(priority: .utility) { try? FilmShelfPoster.jpeg(bytes) }.value
            if !Task.isCancelled, decoding?.id == request, let thumbnail, let image = UIImage(data: thumbnail) {
                cached = (page.pageKey, image)
            }
        }
    }

    nonisolated static func jpeg(_ data: Data) throws -> Data {
        guard data.count <= 24_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw PhoneFilmLibrary.Failure.invalid }
        for side in [480, 320, 220] {
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                           kCGImageSourceCreateThumbnailWithTransform: true,
                           kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary
            if let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
               let bytes = UIImage(cgImage: thumbnail).jpegData(compressionQuality: 0.78),
               bytes.count <= 64_000 { return bytes }
        }
        throw PhoneFilmLibrary.Failure.invalid
    }
}

private struct FilmShelfProgress: View {
    let entry: PhoneFilmLibrary.Entry
    @Environment(\.fadedPalette) private var palette
    var body: some View {
        if entry.kind == .movie, entry.movieWatchedAt != nil {
            Label("Set", systemImage: "checkmark.circle.fill").font(.caption)
        } else if entry.kind == .series, !entry.episodes.isEmpty {
            let seen = entry.episodes.filter { entry.watchedEpisodes[$0.id] != nil }.count
            ProgressView(value: Double(seen), total: Double(entry.episodes.count)) {
                Text("\(seen) af \(entry.episodes.count) afsnit set").font(.caption)
            }
            .tint(palette.cyan)
        }
    }
}

@MainActor private struct FilmViewingStrip: View {
    @ObservedObject var store: FilmViewingShelfStore
    @Namespace private var posters
    @Environment(\.filmPosterVisible) private var posterHostVisible
    @State private var detail: PhoneFilmLibrary.Entry?
    @State private var showLibrary = false
    @State private var showGames = false
    @State private var pendingPlayback: FilmViewingShelfStore.Action?
    @State private var showClips = false
    @State private var loadFailed = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if store.ready && !store.shelf.entries.isEmpty {
                if palette.theme == .faded,
                   let first = store.shelf.entries.first(where: { store.destination(for: $0) != nil }),
                   let target = store.destination(for: first), let page = store.page(for: target) {
                    VStack(alignment: .leading, spacing: 6) {
                        Button { store.perform(.open(target)) } label: {
                            FilmShelfPoster(entry: first, page: page, cinematic: true)
                                .frame(height: typeSize.isAccessibilitySize ? 188 : 248)
                                .matchedTransitionSource(id: first.id, in: posters)
                                .padding(.horizontal, -12)
                                .overlay(alignment: .bottomLeading) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        if !typeSize.isAccessibilitySize {
                                            Text(first.title).font(.title.bold()).lineLimit(2)
                                        }
                                        Text(first.kind.title + (first.year.map { " · \($0)" } ?? ""))
                                            .font(.subheadline)
                                    }
                                    .multilineTextAlignment(.leading).foregroundStyle(.white)
                                    .padding(.horizontal, 4).padding(.bottom, 10).padding(.top, 24)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .shadow(color: .black, radius: 4, y: 1)
                                    .background {
                                        LinearGradient(colors: [.clear, .black.opacity(0.64), .clear],
                                                       startPoint: .top, endPoint: .bottom)
                                            .padding(.horizontal, -12)
                                    }
                                }
                                .contentShape(Rectangle())
                        }.buttonStyle(MusePress()).accessibilityLabel("Åbn " + first.title + " · " + target.label)
                        if typeSize.isAccessibilitySize {
                            Text(first.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                        }
                        FilmShelfProgress(entry: first)
                        let row = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
                        row {
                            FadedPrimaryButton("Åbn " + target.label, icon: "arrow.up.right.square") {
                                store.perform(.open(target))
                            }
                            FadedSecondaryButton(first.kind == .series ? "Afsnit" : "Detaljer", icon: "info.circle") {
                                detail = first
                            }
                        }
                    }
                    posterRows(excluding: first.id)
                } else {
                    posterRows(excluding: nil)
                }
            } else if store.ready {
                Button { showLibrary = true } label: {
                    MuseIllustratedHeader("Tilføj film eller serie", pose: .cinema)
                }.buttonStyle(MusePress()).accessibilityLabel("Åbn se-listen og tilføj en titel")
            } else if loadFailed {
                Button("Se-listen kunne ikke læses. Prøv igen", systemImage: "arrow.clockwise") {
                    loadShelf()
                }.frame(minHeight: 44)
            }
            if palette.theme == .faded {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    destination("Arkade", place: .arcade, symbol: "gamecontroller") { showGames = true }
                    destination("Gamingklip", place: .video, symbol: "film") { showClips = true }
                }
                FilmGamingClipRow()
            }
        }
        .environment(\.filmPosterVisible, posterHostVisible && detail == nil && !showLibrary && !showGames && !showClips)
        .task { if !store.ready { loadShelf() } else { store.refreshPages() } }
        .sheet(item: $detail, onDismiss: {
            guard let request = pendingPlayback else { return }
            pendingPlayback = nil
            store.perform(request)
        }) { item in
            FilmViewingDetails(id: item.id, store: store, parentPlay: { action in
                pendingPlayback = action
                detail = nil
            })
            .modifier(FilmPosterTransition(id: item.id, namespace: posters))
        }
        .sheet(isPresented: $showLibrary, onDismiss: { store.finishLibraryDismissal() }) {
            FilmViewingShelfView(store: store)
        }
        .fullScreenCover(isPresented: $showGames) { ArcadeView { showGames = false } }
        .fullScreenCover(isPresented: $showClips) { GamingClipsView { showClips = false } }
    }

    @ViewBuilder private func posterRows(excluding featuredID: UUID?) -> some View {
        let remaining = store.shelf.entries.filter { $0.id != featuredID }
        if palette.theme == .faded {
            let movies = remaining.filter { $0.kind == .movie }
            let series = remaining.filter { $0.kind == .series }
            if !movies.isEmpty {
                FadedSectionLabel("Film").accessibilityAddTraits(.isHeader)
                posterRow(movies)
            }
            if !series.isEmpty {
                FadedSectionLabel("Serier").accessibilityAddTraits(.isHeader)
                posterRow(series)
            }
        } else {
            posterRow(remaining)
        }
    }

    private func posterRow(_ entries: [PhoneFilmLibrary.Entry]) -> some View {
        FilmPosterRow {
            LazyHStack(alignment: .top, spacing: 8) {
                ForEach(entries) { entry in
                    card(entry)
                }
            }
        }
    }

    private func card(_ entry: PhoneFilmLibrary.Entry) -> some View {
        let target = store.destination(for: entry)
        let page = store.page(for: target ?? entry.titleTarget)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if let target { store.perform(.open(target)) }
                else { detail = entry }
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    FilmShelfPoster(entry: entry, page: page)
                        .aspectRatio(0.76, contentMode: .fit)
                        .matchedTransitionSource(id: entry.id, in: posters)
                        .overlay(alignment: .bottomLeading) {
                            if target != nil {
                                Image(systemName: "arrow.up.right.square.fill")
                                    .font(.title3).foregroundStyle(.white)
                                    .padding(8).background(.black.opacity(0.78), in: Circle())
                                    .padding(5).accessibilityHidden(true)
                            }
                        }
                    Text(entry.title).font(.headline).foregroundStyle(palette.text)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    Text(entry.kind.title + (entry.year.map { " · \($0)" } ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                    FilmShelfProgress(entry: entry)
                    Label(target.map { "Åbn " + $0.label } ?? "Vælg side",
                          systemImage: target == nil ? "link" : "arrow.up.right.square")
                        .font(.caption.bold()).foregroundStyle(palette.cyan)
                        .padding(.bottom, target == nil ? 12 : 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }.buttonStyle(MusePress())
                .accessibilityValue(entry.favorite ? "Favorit" : "")
                .accessibilityHint(target.map { "Åbn " + $0.label } ?? "Vælg en side til titlen")
            if target != nil {
                Button { detail = entry } label: {
                    Label(entry.kind == .series ? "Afsnit og info" : "Filmoplysninger", systemImage: "info.circle")
                        .font(.caption.bold()).foregroundStyle(palette.cyan)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(MusePress()).accessibilityLabel("Detaljer og sider for " + entry.title)
            }
        }
        .padding(.horizontal, palette.theme == .faded ? 6 : 10).padding(.top, palette.theme == .faded ? 6 : 10)
        .frame(width: typeSize.isAccessibilitySize ? 238 : (palette.theme == .faded ? 138 : 166), alignment: .leading)
        .fadedGlassSurface(radius: 19)
    }

    private func loadShelf() {
        do { try store.load(); loadFailed = false }
        catch { loadFailed = true }
    }

    private func destination(_ title: String, place: MusePlace, symbol: String, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            Label(title, systemImage: symbol)
                .font(.subheadline.bold()).foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 68, alignment: .bottomLeading)
                .padding(10)
                .background {
                    palette.raised.overlay {
                        if let art = place.darkArtwork { art.resizable().scaledToFill() }
                    }.overlay {
                        LinearGradient(colors: [.clear, .black.opacity(0.88)], startPoint: .top, endPoint: .bottom)
                    }
                }
                .clipShape(.rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(palette.border) }
                .contentShape(Rectangle())
        }.buttonStyle(MusePress())
    }
}

@MainActor private struct FilmViewingShelfView: View {
    private struct NewTitle: Identifiable {
        let id = UUID()
        var title = ""
        var kind = PhoneFilmLibrary.Kind.movie
        var year = ""
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @ObservedObject var store: FilmViewingShelfStore
    @State private var draft: NewTitle?
    @Namespace private var posters
    @Environment(\.filmPosterVisible) private var posterHostVisible
    @State private var detail: PhoneFilmLibrary.Entry?
    @State private var pending: FilmViewingShelfStore.Action?
    @State private var favorites = false
    @State private var collection: String?
    @State private var error: String?
    @State private var removing: PhoneFilmLibrary.Entry?

    private var collections: [String] {
        Array(Set(store.shelf.entries.map(\.collection).filter { !$0.isEmpty })).sorted()
    }

    var body: some View {
        NavigationStack {
            List {
                if let error { FadedDetailText(error).listRowBackground(FadedContentMaterial(radius: 0, tint: palette.raised)) }
                if store.ready {
                    Section {
                        Toggle("Kun favoritter", isOn: $favorites)
                        Picker("Samling", selection: $collection) {
                            Text("Alle").tag(Optional<String>.none)
                            ForEach(collections, id: \.self) { Text($0).tag(Optional($0)) }
                        }
                    }.listRowBackground(FadedContentMaterial(radius: 0, tint: palette.raised))
                    Section("På din se-liste") {
                        let visible = store.shelf.filtered(favorites: favorites, collection: collection)
                        if visible.isEmpty {
                            if store.shelf.entries.isEmpty {
                                Button { draft = .init() } label: {
                                    MuseIllustratedHeader("Tilføj film eller serie", pose: .cinema)
                                }.buttonStyle(MusePress())
                            } else {
                                Button("Vis alle titler") { favorites = false; collection = nil }
                            }
                        }
                        ForEach(visible) { entry in
                            row(entry)
                                .swipeActions { Button("Fjern", role: .destructive) { removing = entry } }
                        }
                    }.listRowBackground(FadedContentMaterial(radius: 0, tint: palette.raised))
                } else {
                    Button("Indlæs igen", action: load).listRowBackground(FadedContentMaterial(radius: 0, tint: palette.raised))
                }
            }.scrollContentBackground(.hidden)
            .background { FadedBackground(variant: .pages) }
            .tint(palette.cyan)
            .environment(\.filmPosterVisible, posterHostVisible && detail == nil && draft == nil && removing == nil)
            .navigationTitle("Min se-liste")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu("Tilføj", systemImage: "plus") {
                        Button("Ny film eller serie") { draft = .init() }
                        if let playing = CastLibraryBridge.nowPlaying {
                            Button("Brug titlen fra afspilleren") { draft = .init(title: String(playing.title.prefix(120))) }
                        }
                    }.disabled(!store.ready)
                }
            }
            .task { if !store.ready { load() } else { store.refreshPages() } }
            .sheet(item: $draft, onDismiss: { draft = nil }) { item in
                addSheet(item)
            }
            .sheet(item: $detail, onDismiss: {
                guard let action = pending else { return }
                pending = nil
                open(action)
            }) { item in
                FilmViewingDetails(id: item.id, store: store) { action in
                    pending = action
                    detail = nil
                }
                .modifier(FilmPosterTransition(id: item.id, namespace: posters))
            }
            .confirmationDialog("Fjern fra se-listen?", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }),
                presenting: removing) { item in
                    Button("Fjern titel og dens historik", role: .destructive) {
                        do { try store.remove(item); error = nil; if !collections.contains(collection ?? "") { collection = nil } }
                        catch { self.error = "Titlen kunne ikke fjernes." }
                    }
                } message: { _ in
                    Text("Filmfanens afspilning og bogmærker ændres ikke.")
                }
        }
    }

    private func open(_ action: FilmViewingShelfStore.Action) {
        store.pendingLibraryAction = action
        dismiss()
    }

    private func row(_ entry: PhoneFilmLibrary.Entry) -> some View {
        let target = store.destination(for: entry)
        return HStack(spacing: 4) {
            Button {
                if let target { open(.open(target)) }
                else { detail = entry }
            } label: {
                HStack(spacing: 12) {
                    FilmShelfPoster(entry: entry, page: store.page(for: target ?? entry.titleTarget))
                        .frame(width: 72, height: 92)
                        .matchedTransitionSource(id: entry.id, in: posters)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.title + (entry.year.map { " (\($0))" } ?? "")).font(.headline)
                        Text(summary(entry)).font(.caption).foregroundStyle(.secondary)
                        FilmShelfProgress(entry: entry)
                        Label(target.map { "Åbn " + $0.label } ?? "Vælg side",
                              systemImage: target == nil ? "link" : "arrow.up.right.square")
                            .font(.caption.bold()).foregroundStyle(.tint)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(MusePress()).accessibilityValue(entry.favorite ? "Favorit" : "")
            if target != nil {
                Button { detail = entry } label: {
                    Image(systemName: "info.circle").frame(width: 44, height: 44)
                }.buttonStyle(.borderless).accessibilityLabel("Detaljer og sider for " + entry.title)
            }
        }
    }

    private func addSheet(_ initial: NewTitle) -> some View {
        FilmViewingAdd(title: initial.title, kind: initial.kind, year: initial.year, pages: store.pages) { title, kind, year, key in
            if let key, CastLibraryBridge.savedItem(key: key) == nil { throw PhoneFilmLibrary.Failure.unavailable }
            let entry = PhoneFilmLibrary.Entry(id: UUID(), title: title, kind: kind, year: year, pageKey: key)
            try store.commit { try $0.add(entry) }
            collection = nil
            favorites = false
            return entry.id
        } enrich: { id, edit in
            try store.update(id, edit)
        }
    }

    private func load() {
        do { try store.load(); error = nil }
        catch { self.error = "Se-listen kunne ikke læses. Intet er overskrevet." }
    }

    private func summary(_ entry: PhoneFilmLibrary.Entry) -> String {
        if let next = entry.nextEpisode(asOf: .now) { return "Næste · S\(next.season) E\(next.number)" }
        return entry.kind.title + (entry.collection.isEmpty ? "" : " · \(entry.collection)")
    }
}

@MainActor private struct FilmViewingAdd: View {
    @State var title: String
    @State var kind: PhoneFilmLibrary.Kind
    @State var year: String
    @State private var selectedPage: String?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    let pages: [CastLibraryBridge.Item]
    let add: (String, PhoneFilmLibrary.Kind, Int?, String?) throws -> UUID
    let enrich: (UUID, (inout PhoneFilmLibrary.Entry) -> Void) throws -> Void

    var body: some View {
        NavigationStack {
            Form {
                if !pages.isEmpty {
                    Picker("Gemt side", selection: $selectedPage) {
                        Text("Vælg senere").tag(Optional<String>.none)
                        ForEach(pages, id: \.pageKey) { page in
                            Text(page.shelfTitle + " · " + (page.page.host ?? "")).tag(Optional(page.pageKey))
                        }
                    }.onChange(of: selectedPage) { old, key in
                        let previous = pages.first { $0.pageKey == old }?.title ?? ""
                        if title.isEmpty || title == previous, let page = pages.first(where: { $0.pageKey == key }) {
                            title = page.title
                        }
                    }.listRowBackground(FadedContentMaterial(radius: 0, tint: palette.raised))
                }
                TextField("Titel", text: $title).listRowBackground(FadedContentMaterial(radius: 0, tint: palette.raised))
                Picker("Type", selection: $kind) { ForEach(PhoneFilmLibrary.Kind.allCases) { Text($0.title).tag($0) } }.listRowBackground(FadedContentMaterial(radius: 0, tint: palette.raised))
                TextField("År (valgfrit)", text: $year).keyboardType(.numberPad).listRowBackground(FadedContentMaterial(radius: 0, tint: palette.raised))
                if let error { FadedDetailText(error).listRowBackground(FadedContentMaterial(radius: 0, tint: palette.raised)) }
            }.scrollContentBackground(.hidden)
            .background { FadedBackground(variant: .pages) }
            .tint(palette.cyan)
            .navigationTitle("Tilføj titel")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Gem") {
                        let entered = year.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard entered.isEmpty || Int(entered) != nil else { error = "Skriv et årstal."; return }
                        let savedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        let savedKind = kind
                        let savedYear = Int(entered)
                        do {
                            let entryID = try add(savedTitle, savedKind, savedYear, selectedPage)
                            FadedHaptics.success()
                            dismiss()
                            // Berigelse kører først efter den almindelige gemning,
                            // så den aldrig kan blokere eller vælte et gem.
                            Task { await enrichAfterSave(entryID: entryID, title: savedTitle, kind: savedKind, year: savedYear) }
                        }
                        catch { self.error = "Posten kunne ikke gemmes. " + error.localizedDescription }
                    }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    /// Samme berigelse, som detaljesheetet ellers først laver manuelt:
    /// serier får TVmaze-episoder, film får spilletid fra Wikipedia.
    /// Alle fejl sluges tavst — posten er allerede gemt, som den blev skrevet.
    private func enrichAfterSave(entryID: UUID, title: String, kind: PhoneFilmLibrary.Kind, year: Int?) async {
        do {
            switch kind {
            case .series:
                let shows = try await PhoneFilmMetadata.findSeries(title)
                // Første træf er TVmazes bedste match; et kendt årstal må ikke modsiges.
                guard let show = shows.first, year == nil || show.year == nil || show.year == year else { return }
                let episodes = try await PhoneFilmMetadata.episodes(for: show.id)
                guard !episodes.isEmpty else { return }
                try enrich(entryID) {
                    $0.refreshEpisodes(episodes, show: show.id)
                    $0.reference = show.url
                }
            case .movie:
                let result = try await WikipediaFilmReference.runtime(movie: title, year: year)
                try enrich(entryID) {
                    $0.minutes = result.minutes
                    $0.reference = result.url
                }
            }
        } catch { return }
    }
}

@MainActor private struct FilmViewingDetails: View {
    let id: UUID
    @Environment(\.fadedPalette) private var palette
    @ObservedObject var store: FilmViewingShelfStore
    let parentPlay: (FilmViewingShelfStore.Action) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var found: [PhoneFilmMetadata.Show] = []
    @State private var working: Task<Void, Never>?
    @State private var error: String?
    @State private var collection = ""
    @State private var season: Int?
    @State private var askReminder = false
    @State private var pickedPoster: PhotosPickerItem?
    private var item: PhoneFilmLibrary.Entry? { store.shelf.entries.first { $0.id == id } }

    var body: some View {
        NavigationStack {
            List {
                if let item {
                    if palette.theme == .faded {
                        FilmShelfPoster(entry: item, page: store.page(for: store.destination(for: item) ?? item.titleTarget),
                                        showWholeImage: true, cinematic: true)
                            .frame(height: 248)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    Section {
                        if palette.theme != .faded {
                            FilmShelfPoster(entry: item, page: store.page(for: store.destination(for: item) ?? item.titleTarget),
                                            showWholeImage: true).frame(height: 210)
                        }
                        FilmShelfProgress(entry: item)
                        let target = item.cardTarget(asOf: .now)
                        playbackRow(target)
                        if target.episodeID != nil { playbackRow(item.titleTarget) }
                        PhotosPicker(selection: $pickedPoster, matching: .images) {
                            MuseControlLabel(title: item.posterJPEG == nil ? "Vælg plakat fra Fotos" : "Skift plakat",
                                             icon: "photo.fill")
                        }.buttonStyle(MusePress()).disabled(working != nil)
                        if item.posterJPEG != nil {
                            Button("Fjern plakat", role: .destructive) { change { $0.posterJPEG = nil } }
                                .disabled(working != nil)
                        }
                    }.listRowBackground(FadedContentMaterial(radius: 0, tint: palette.raised))
                    librarySection(item)
                    if item.kind == .movie { movieSection(item) }
                    else { seriesSection(item) }
                }
                if working != nil { ProgressView("Arbejder …").listRowBackground(FadedContentMaterial(radius: 0, tint: palette.raised)) }
                if let error { FadedDetailText(error).listRowBackground(FadedContentMaterial(radius: 0, tint: palette.raised)) }
            }.scrollContentBackground(.hidden)
            .background { FadedBackground(variant: .pages) }
            .tint(palette.cyan)
            .navigationTitle(item?.title ?? "Titel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
        }
        .onAppear {
            store.refreshPages()
            collection = item?.collection ?? ""
            if season == nil { season = item?.nextEpisode(asOf: .now)?.season }
        }
        .onChange(of: pickedPoster) { _, value in
            guard let value else { return }
            pickedPoster = nil
            perform {
                do {
                    guard let photo = try await value.loadTransferable(type: Data.self) else {
                        throw PhoneFilmLibrary.Failure.invalid
                    }
                    try Task.checkCancellation()
                    let jpeg = try await Task.detached(priority: .utility) { try FilmShelfPoster.jpeg(photo) }.value
                    try Task.checkCancellation()
                    try store.update(id) { $0.posterJPEG = jpeg }
                } catch {
                    if !Task.isCancelled { self.error = "Plakaten kunne ikke gemmes. Prøv et mindre billede." }
                }
            }
        }
        .onDisappear { working?.cancel() }
        .confirmationDialog("Opret påmindelse om næste udsendelse?", isPresented: $askReminder) {
            if let item, let episode = item.upcoming(asOf: .now) {
                Button("Opret én påmindelse") { perform { try await store.remind(item, for: episode) } }
            }
        } message: {
            Text("Telefonen giver besked ved kildens planlagte tidspunkt. Det er ikke en bekræftelse af dansk streaming.")
        }
    }

    private func playbackRow(_ target: PhoneFilmLibrary.Target) -> some View {
        let page = store.page(for: target)
        return HStack(spacing: 8) {
            Button {
                parentPlay(page == nil ? .search(target) : .open(target))
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Label((page == nil ? "Find " : "Åbn ") + target.label,
                          systemImage: page == nil ? "magnifyingglass" : "arrow.up.right.square")
                        .font(.headline)
                    if let page {
                        Text(page.page.host ?? page.title).font(.caption).foregroundStyle(.secondary)
                    } else if target.pageKey != nil {
                        Text("Siden mangler. Vælg en ny.").font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.borderless)
            if target.pageKey != nil || !store.pages.isEmpty {
                Menu {
                    pageChoices(target)
                } label: {
                    Image(systemName: "link").frame(width: 44, height: 44)
                }.accessibilityLabel("Vælg side til " + target.label)
            }
        }.disabled(working != nil)
    }

    @ViewBuilder private func pageChoices(_ target: PhoneFilmLibrary.Target) -> some View {
        if target.pageKey != nil {
            Button("Find en anden side", systemImage: "magnifyingglass") { parentPlay(.search(target)) }
            Button("Fjern forbindelsen", systemImage: "minus.circle", role: .destructive) {
                link(nil, to: target)
            }
        }
        if !store.pages.isEmpty {
            Section("Dine gemte sider") {
                ForEach(store.pages, id: \.pageKey) { page in
                    Button {
                        link(page.pageKey, to: target)
                    } label: {
                        let host = page.page.host ?? ""
                        Label(page.shelfTitle + " · " + host, systemImage: page.pageKey == target.pageKey ? "checkmark" : "link")
                    }
                }
            }
        }
    }

    private func link(_ key: String?, to target: PhoneFilmLibrary.Target) {
        do { try store.connect(key, to: target); error = nil }
        catch { self.error = "Siden eller titlen er ændret. Vælg igen." }
    }

    private func librarySection(_ item: PhoneFilmLibrary.Entry) -> some View {
        Section("Din se-liste") {
            Button(item.favorite ? "Fjern favorit" : "Tilføj favorit", systemImage: item.favorite ? "star.fill" : "star") {
                change { $0.favorite.toggle() }
            }
            TextField("Samling, fx Weekend", text: $collection)
            Button("Gem samling") {
                let name = collection.trimmingCharacters(in: .whitespacesAndNewlines)
                change { $0.collection = name }
            }.disabled(collection.utf8.count > 80 || collection == item.collection)
            if let source = item.reference {
                Link(item.showID == nil ? "Kilde: Wikipedia" : "Kilde: TVmaze", destination: source)
            }
        }.listRowBackground(FadedContentMaterial(radius: 0, tint: palette.raised))
    }

    private func movieSection(_ item: PhoneFilmLibrary.Entry) -> some View {
        Section("Film") {
            Button(item.movieWatchedAt == nil ? "Markér film som set" : "Fortryd set") {
                change { $0.movieWatchedAt = $0.movieWatchedAt == nil ? .now : nil }
            }
            if let date = item.movieWatchedAt { LabeledContent("Set", value: date.formatted(date: .abbreviated, time: .omitted)) }
            if let minutes = item.minutes { LabeledContent("Spilletid", value: "\(minutes) minutter") }
            Button("Find spilletid på Wikipedia", systemImage: "magnifyingglass") {
                perform {
                    let result = try await WikipediaFilmReference.runtime(movie: item.title, year: item.year)
                    try Task.checkCancellation()
                    try store.update(id) { $0.minutes = result.minutes; $0.reference = result.url }
                }
            }.disabled(working != nil)
        }.listRowBackground(FadedContentMaterial(radius: 0, tint: palette.raised))
    }

    @ViewBuilder private func seriesSection(_ item: PhoneFilmLibrary.Entry) -> some View {
        Section("Serie") {
            if let next = item.nextEpisode(asOf: .now) {
                let target = item.target(for: next)
                let linked = store.page(for: target) != nil
                FadedPrimaryButton("Afspil S\(next.season) E\(next.number)"
                    + (next.title.isEmpty ? "" : " · \(next.title)"), icon: "play.fill") {
                    parentPlay(linked ? .open(target) : .search(target))
                }.disabled(working != nil)
            }
            if let show = item.showID {
                Button("Opdatér episoder fra TVmaze", systemImage: "arrow.clockwise") {
                    perform { try await loadEpisodes(show, source: item.reference) }
                }.disabled(working != nil)
            } else {
                Button("Find serien på TVmaze", systemImage: "magnifyingglass") {
                    perform { found = try await PhoneFilmMetadata.findSeries(item.title) }
                }.disabled(working != nil)
                ForEach(found) { show in
                    Button(show.name + (show.year.map { " (\($0))" } ?? "")) {
                        perform {
                            try await loadEpisodes(show.id, source: show.url)
                            found = []
                        }
                    }.disabled(working != nil)
                }
                if !found.isEmpty { Text("Vælg præcis den serie, du vil følge.").font(.caption) }
            }
            if let next = item.upcoming(asOf: .now), let date = next.airsAt {
                LabeledContent("Næste udsendelse", value: date.formatted(date: .abbreviated, time: .shortened))
                if item.reminderEpisode == next.id {
                    Button("Fjern påmindelse", role: .destructive) {
                        do { try store.update(id) { $0.reminderEpisode = nil }; store.cancel(item); error = nil }
                        catch { self.error = "Påmindelsen kunne ikke fjernes. " + error.localizedDescription }
                    }
                } else {
                    Button("Mind mig om næste udsendelse", systemImage: "bell") { askReminder = true }
                        .disabled(working != nil)
                }
            }
            if !item.episodes.isEmpty {
                Text("Datoer viser kildens udsendelser, ikke nødvendigvis premiere i Danmark.").font(.caption)
            }
        }.listRowBackground(FadedContentMaterial(radius: 0, tint: palette.raised))
        if !item.episodes.isEmpty {
            let seasons = Set(item.episodes.map(\.season)).sorted()
            let chosen = season.flatMap { seasons.contains($0) ? $0 : nil }
                ?? item.nextEpisode(asOf: .now)?.season ?? seasons.first
            Section("Afsnit") {
                Picker("Sæson", selection: Binding(get: { chosen }, set: { season = $0 })) {
                    ForEach(seasons, id: \.self) { Text("Sæson \($0)").tag(Optional($0)) }
                }
                ForEach(item.episodes.filter { $0.season == chosen }) { episode in
                    episodeRow(item, episode)
                }
            }.listRowBackground(FadedContentMaterial(radius: 0, tint: palette.raised))
        }
    }

    private func episodeRow(_ item: PhoneFilmLibrary.Entry, _ episode: PhoneFilmLibrary.Episode) -> some View {
        let target = item.target(for: episode)
        let seen = item.watchedEpisodes[episode.id]
        let linked = store.page(for: target) != nil
        let released = episode.canMarkSeen(at: .now)
        return HStack(spacing: 4) {
            Button {
                parentPlay(linked ? .open(target) : .search(target))
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("E\(episode.number) · \(episode.title)").font(.subheadline.bold()).foregroundStyle(.primary)
                    if let seen {
                        Text("Set \(seen.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(.secondary)
                    } else if let date = episode.airDate, !date.isEmpty {
                        Text(date).font(.caption).foregroundStyle(.secondary)
                    }
                    if released {
                        Label(linked ? "Åbn afsnit" : "Find afsnit",
                              systemImage: linked ? "arrow.up.right.square" : "magnifyingglass").font(.caption.bold())
                    }
                }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.borderless).disabled(!released || working != nil)
            if released, target.pageKey != nil || !store.pages.isEmpty {
                Menu { pageChoices(target) } label: {
                    Image(systemName: "link").frame(width: 44, height: 44)
                }.accessibilityLabel("Vælg side til " + target.label).disabled(working != nil)
            }
            Button {
                change { $0.markEpisode(episode.id, at: .now) }
            } label: {
                Image(systemName: seen == nil ? "circle" : "checkmark.circle.fill")
                    .frame(width: 44, height: 44)
            }.buttonStyle(.borderless).disabled(!released)
                .accessibilityLabel((seen == nil ? "Markér som set, " : "Fortryd set, ") + target.label)
        }
    }

    private func loadEpisodes(_ showID: Int, source: URL?) async throws {
        let episodes = try await PhoneFilmMetadata.episodes(for: showID)
        try Task.checkCancellation()
        guard !episodes.isEmpty, let old = item, old.showID == nil || old.showID == showID else {
            throw PhoneFilmLibrary.Failure.unavailable
        }
        let previouslyScheduled = old.reminderEpisode.flatMap { id in old.episodes.first { $0.id == id } }
        let sameDate = previouslyScheduled.map { previous in
            episodes.contains { $0.id == previous.id && $0.airsAt == previous.airsAt }
        } ?? false
        try store.update(id) {
            $0.refreshEpisodes(episodes, show: showID)
            $0.reference = source
            if !sameDate { $0.reminderEpisode = nil }
        }
        if old.reminderEpisode != nil, !sameDate {
            store.cancel(old)
            error = "Udsendelsestidspunktet er ændret. Vælg tidspunktet igen for at få en ny påmindelse."
        }
    }

    private func change(_ edit: (inout PhoneFilmLibrary.Entry) -> Void) {
        do { try store.update(id, edit); error = nil }
        catch { self.error = "Ændringen kunne ikke gemmes. " + error.localizedDescription }
    }

    private func perform(_ job: @escaping @MainActor () async throws -> Void) {
        guard working == nil else { return }
        error = nil
        working = Task {
            defer { working = nil }
            do { try await job() }
            catch { if !Task.isCancelled { self.error = "Handlingen kunne ikke gennemføres. " + error.localizedDescription } }
        }
    }
}
