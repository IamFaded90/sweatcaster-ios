import CastBrowserFeature
import SwiftUI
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
                        filmShelf: { AnyView(FilmViewingStrip(store: viewingStore).modifier(FilmShelfTheme())) }, content: content)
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
    @Published private(set) var shelf = PhoneFilmLibrary.Shelf()
    @Published private(set) var ready = false
    private let root = URL.applicationSupportDirectory.appending(path: "FadedAI", directoryHint: .isDirectory)
    private var path: URL { root.appending(path: "film-viewing-shelf.json") }
    private var files: LocalFileStore { .init(root: root, maximumBytes: 16_000_000) }

    func load() throws {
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

@MainActor private struct FilmViewingStrip: View {
    @ObservedObject var store: FilmViewingShelfStore
    @State private var detail: PhoneFilmLibrary.Entry?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if store.ready && !store.shelf.entries.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 8) {
                        ForEach(store.shelf.entries) { entry in
                            Button { detail = entry } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    Image(systemName: entry.favorite ? "star.fill" : (entry.kind == .movie ? "film" : "tv"))
                                        .foregroundStyle(.tint)
                                        .accessibilityLabel(entry.favorite ? "Favorit" : entry.kind.title)
                                    Text(entry.title).font(.headline)
                                        .lineLimit(typeSize.isAccessibilitySize ? 6 : 3, reservesSpace: true)
                                    Text(entry.kind.title + (entry.year.map { " · \($0)" } ?? ""))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(12)
                                .frame(width: typeSize.isAccessibilitySize ? 238 : 132, alignment: .leading)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.tint.opacity(0.26)) }
                            }.buttonStyle(.plain)
                        }
                    }
                }
            } else { Color.clear.frame(height: 0) }
        }
        .task { if !store.ready { try? store.load() } }
        .sheet(item: $detail) { item in FilmViewingDetails(id: item.id, store: store) }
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
    @ObservedObject var store: FilmViewingShelfStore
    @State private var draft: NewTitle?
    @State private var detail: PhoneFilmLibrary.Entry?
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
                if let error { FadedDetailText(error) }
                if store.ready {
                    Section {
                        Toggle("Kun favoritter", isOn: $favorites)
                        Picker("Samling", selection: $collection) {
                            Text("Alle").tag(Optional<String>.none)
                            ForEach(collections, id: \.self) { Text($0).tag(Optional($0)) }
                        }
                    }
                    Section("På din se-liste") {
                        let visible = store.shelf.filtered(favorites: favorites, collection: collection)
                        if visible.isEmpty { Text("Ingen titler i denne visning.").foregroundStyle(.secondary) }
                        ForEach(visible) { entry in
                            Button { detail = entry } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Label(entry.title, systemImage: entry.favorite ? "star.fill" : "film")
                                    Text(summary(entry)).font(.caption).foregroundStyle(.secondary)
                                }
                            }.swipeActions { Button("Fjern", role: .destructive) { removing = entry } }
                        }
                    }
                } else {
                    Button("Indlæs igen", action: load)
                }
            }.musePageSurface()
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
            .task { if !store.ready { load() } }
            .sheet(item: $draft, onDismiss: { draft = nil }) { item in
                addSheet(item)
            }
            .sheet(item: $detail) { item in
                FilmViewingDetails(id: item.id, store: store)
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

    private func addSheet(_ initial: NewTitle) -> some View {
        FilmViewingAdd(title: initial.title, kind: initial.kind, year: initial.year) { title, kind, year in
            try store.commit { try $0.add(.init(title: title, kind: kind, year: year)) }
            collection = nil
            favorites = false
        }
    }

    private func load() {
        do { try store.load(); error = nil }
        catch { self.error = "Se-listen kunne ikke læses. Intet er overskrevet." }
    }

    private func summary(_ entry: PhoneFilmLibrary.Entry) -> String {
        if entry.kind == .movie, entry.movieWatchedAt != nil { return "Film · set" }
        if let next = entry.nextEpisode(asOf: .now) { return "Næste · S\(next.season) E\(next.number)" }
        return entry.kind.title + (entry.collection.isEmpty ? "" : " · \(entry.collection)")
    }
}

@MainActor private struct FilmViewingAdd: View {
    @State var title: String
    @State var kind: PhoneFilmLibrary.Kind
    @State var year: String
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    let add: (String, PhoneFilmLibrary.Kind, Int?) throws -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("Titel", text: $title)
                Picker("Type", selection: $kind) { ForEach(PhoneFilmLibrary.Kind.allCases) { Text($0.title).tag($0) } }
                TextField("År (valgfrit)", text: $year).keyboardType(.numberPad)
                if let error { FadedDetailText(error) }
            }.musePageSurface()
            .navigationTitle("Tilføj titel")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Gem") {
                        let entered = year.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard entered.isEmpty || Int(entered) != nil else { error = "Skriv et årstal."; return }
                        do { try add(title, kind, Int(entered)); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

@MainActor private struct FilmViewingDetails: View {
    let id: UUID
    @ObservedObject var store: FilmViewingShelfStore
    @Environment(\.dismiss) private var dismiss
    @State private var found: [PhoneFilmMetadata.Show] = []
    @State private var working: Task<Void, Never>?
    @State private var error: String?
    @State private var collection = ""
    @State private var season: Int?
    @State private var askReminder = false
    private var item: PhoneFilmLibrary.Entry? { store.shelf.entries.first { $0.id == id } }

    var body: some View {
        NavigationStack {
            List {
                if let item {
                    librarySection(item)
                    if item.kind == .movie { movieSection(item) }
                    else { seriesSection(item) }
                }
                if working != nil { ProgressView("Arbejder …") }
                if let error { FadedDetailText(error) }
            }.musePageSurface()
            .navigationTitle(item?.title ?? "Titel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
        }
        .onAppear { collection = item?.collection ?? "" }
        .onDisappear { working?.cancel() }
        .confirmationDialog("Opret påmindelse om næste udsendelse?", isPresented: $askReminder) {
            if let item, let episode = item.upcoming(asOf: .now) {
                Button("Opret én påmindelse") { perform { try await store.remind(item, for: episode) } }
            }
        } message: {
            Text("Telefonen giver besked ved kildens planlagte tidspunkt. Det er ikke en bekræftelse af dansk streaming.")
        }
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
        }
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
        }
    }

    @ViewBuilder private func seriesSection(_ item: PhoneFilmLibrary.Entry) -> some View {
        Section("Serie") {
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
            if let next = item.nextEpisode(asOf: .now) {
                LabeledContent("Næste usete", value: "S\(next.season) E\(next.number) · \(next.title)")
            }
            if let next = item.upcoming(asOf: .now), let date = next.airsAt {
                LabeledContent("Næste udsendelse", value: date.formatted(date: .abbreviated, time: .shortened))
                if item.reminderEpisode == next.id {
                    Button("Fjern påmindelse", role: .destructive) {
                        do { try store.update(id) { $0.reminderEpisode = nil }; store.cancel(item); error = nil }
                        catch { self.error = error.localizedDescription }
                    }
                } else {
                    Button("Mind mig om næste udsendelse", systemImage: "bell") { askReminder = true }
                        .disabled(working != nil)
                }
            }
            if !item.episodes.isEmpty {
                Text("Datoer viser kildens udsendelser, ikke nødvendigvis premiere i Danmark.").font(.caption)
            }
        }
        if !item.episodes.isEmpty {
            let seasons = Set(item.episodes.map(\.season)).sorted()
            let chosen = season.flatMap { seasons.contains($0) ? $0 : nil } ?? seasons.first
            Section("Episodehistorik") {
                Picker("Sæson", selection: Binding(get: { chosen }, set: { season = $0 })) {
                    ForEach(seasons, id: \.self) { Text("Sæson \($0)").tag(Optional($0)) }
                }
                ForEach(item.episodes.filter { $0.season == chosen }) { episode in
                    Button {
                        change { $0.markEpisode(episode.id, at: .now) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text("E\(episode.number) · \(episode.title)")
                                if let seen = item.watchedEpisodes[episode.id] {
                                    Text("Set \(seen.formatted(date: .abbreviated, time: .omitted))").font(.caption)
                                } else if let date = episode.airDate, !date.isEmpty { Text(date).font(.caption) }
                            }
                            Spacer()
                            Image(systemName: item.watchedEpisodes[episode.id] == nil ? "circle" : "checkmark.circle.fill")
                        }
                    }
                    .disabled(!episode.canMarkSeen(at: .now))
                    .accessibilityHint(item.watchedEpisodes[episode.id] == nil ? "Markér som set" : "Fortryd set")
                }
            }
        }
    }

    private func loadEpisodes(_ showID: Int, source: URL?) async throws {
        let episodes = try await PhoneFilmMetadata.episodes(for: showID)
        try Task.checkCancellation()
        guard !episodes.isEmpty, let old = item else { throw PhoneFilmLibrary.Failure.unavailable }
        let previouslyScheduled = old.reminderEpisode.flatMap { id in old.episodes.first { $0.id == id } }
        let sameDate = previouslyScheduled.map { previous in
            episodes.contains { $0.id == previous.id && $0.airsAt == previous.airsAt }
        } ?? false
        try store.update(id) {
            $0.showID = showID
            $0.reference = source
            $0.episodes = episodes
            if !sameDate { $0.reminderEpisode = nil }
        }
        if old.reminderEpisode != nil, !sameDate {
            store.cancel(old)
            error = "Udsendelsestidspunktet er ændret. Vælg tidspunktet igen for at få en ny påmindelse."
        }
    }

    private func change(_ edit: (inout PhoneFilmLibrary.Entry) -> Void) {
        do { try store.update(id, edit); error = nil }
        catch { self.error = error.localizedDescription }
    }

    private func perform(_ job: @escaping @MainActor () async throws -> Void) {
        guard working == nil else { return }
        error = nil
        working = Task {
            defer { working = nil }
            do { try await job() }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}
