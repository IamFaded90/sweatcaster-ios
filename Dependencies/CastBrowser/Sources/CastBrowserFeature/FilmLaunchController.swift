import Foundation
import Combine
import WebKit

@MainActor final class FilmLaunchController: ObservableObject {
    enum Phase { case destination, searching, results, media, connecting, playing, needsHelp }
    @Published private(set) var request: FilmPlaybackRequest?
    @Published private(set) var destination: FilmPlaybackRequest.Destination?
    @Published private(set) var phase = Phase.destination
    @Published private(set) var status = ""
    @Published private(set) var results: [FilmSearchResult] = []
    @Published private(set) var candidates: [VideoCandidate] = []
    @Published private(set) var selection: FilmSearchResult?
    @Published private(set) var activeSite: URL?
    weak var model: CastAppModel?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var selectedPage: URL?
    private var selectedVideo: String?
    private var previousCastAttempt: UUID?
    private var awaitingResumeChoice = false
    private var mediaSince: Date?
    private var launchedAutomatically = false
    private var onSavePage: (@MainActor (String) -> Void)?
    private(set) var requiresExplicitVideo = false
    var canSavePage: Bool { onSavePage != nil }
    var hasSelectedPage: Bool { selectedPage != nil }
    var canRetry: Bool { phase == .needsHelp && selectedVideo != nil && selectedPage != nil }

    func retry() {
        if let candidate = candidates.first(where: { $0.url == selectedVideo }) { play(candidate) }
        else if selectedPage != nil { phase = .media; refresh() }
    }
    var availableSites: [BrowserLink] {
        let selected = UserDefaults.standard.string(forKey: "castbrowser.filmSearchSite")
        var seen = Set<String>()
        return model?.bookmarks.filter { link in
            guard seen.insert(link.url).inserted, let url = URL(string: link.url), FilmSiteSearch.host(url) != nil else { return false }
            // A saved episode cannot silently take over as the user's search site.
            return link.url == selected || !FilmSiteSearch.canLinkPage(url, on: url)
        } ?? []
    }

    var siteName: String? {
        guard let activeSite else { return nil }
        return availableSites.first(where: { $0.url == activeSite.absoluteString })?.title ?? activeSite.host
    }

    private var site: URL? {
        let stored = UserDefaults.standard.string(forKey: "castbrowser.filmSearchSite") ?? ""
        return FilmSiteSearch.preferredSite(in: availableSites.map(\.url), saved: stored).flatMap { URL(string: $0) }
    }

    func begin(_ value: FilmPlaybackRequest, onSavePage: (@MainActor (String) -> Void)? = nil) {
        cancel()
        guard !value.searchQuery.title.isEmpty else { return }
        request = value; destination = value.destination
        self.onSavePage = onSavePage
        requiresExplicitVideo = onSavePage != nil
        search()
    }

    func choose(_ value: FilmPlaybackRequest.Destination) {
        guard request != nil, selectedPage != nil else { return }
        destination = value
        phase = .media
        status = "Åbner afspilleren. Tryk Play på siden, hvis den kræver det."
        refresh()
    }

    func changeSite(_ url: String) {
        guard availableSites.contains(where: { $0.url == url }) else { return }
        UserDefaults.standard.set(url, forKey: "castbrowser.filmSearchSite")
        search()
    }

    func search() {
        guard let request, let model else { return }
        task?.cancel(); generation = UUID(); let token = generation
        model.browser.siteSearchTask?.cancel()
        results = []; candidates = []; selection = nil; selectedPage = nil; selectedVideo = nil; launchedAutomatically = false
        activeSite = site
        guard let source = activeSite else {
            phase = .needsHelp; status = "Tilføj en favoritside i Film for at søge efter titlen."
            return
        }
        let query = request.searchQuery
        phase = .searching; status = "Finder “\(request.title)” på \(source.host ?? "filmsiden")…"
        model.selectedTab = .browser
        model.browser.searchFilm(query.title, on: source)
        task = Task { [weak self] in
            guard let self else { return }
            guard let scriptURL = Bundle.module.url(forResource: "FilmSearchResults", withExtension: "js"),
                  let script = try? String(contentsOf: scriptURL, encoding: .utf8) else {
                self.phase = .needsHelp; self.status = "Vælg filmen på hjemmesiden, og tryk “Brug denne filmside”."; return
            }
            for _ in 0..<30 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard self.generation == token, !Task.isCancelled else { return }
                guard !model.browser.isLoading, let current = model.browser.webView.url,
                      FilmSiteSearch.sameSite(current, as: source),
                      current.scheme?.lowercased() == source.scheme?.lowercased() else { continue }
                let raw = try? await model.browser.webView.callAsyncJavaScript(script,
                    arguments: ["query": query.title, "expectedHost": FilmSiteSearch.host(source) ?? ""], in: nil, contentWorld: .defaultClient)
                guard self.generation == token, !Task.isCancelled else { return }
                guard let json = raw as? String, let data = json.data(using: .utf8), data.count <= 100_000,
                      let values = try? JSONDecoder().decode([FilmSearchResult].self, from: data) else { continue }
                let matches = FilmSearchResult.validated(values, query: request.title, site: source)
                guard !matches.isEmpty else { continue }
                self.results = matches; self.phase = .results
                if let year = query.year, !matches.contains(where: { $0.year == year || FilmPlaybackRequest.normalized($0.title) == query.literalTitle }) {
                    self.status = "Vælg filmen. Tjek årstallet på siden, før du afspiller."
                } else {
                    self.status = "Vælg den rigtige udgave."
                }
                // Explicit selection avoids confusing remakes, trailers or similarly named films.
                return
            }
            self.phase = .needsHelp
            self.status = query.year == nil
                ? "Åbn filmen i sidens søgeresultater, og vælg derefter “Brug denne filmside”."
                : "Årstallet kunne ikke bekræftes her. Find den ønskede udgave på siden, og vælg “Brug denne filmside”."
        }
    }

    private func saveSelection(_ url: URL, title: String, poster: String? = nil) -> Bool {
        let item = CastLibraryBridge.Item(id: url.absoluteString, title: title, page: url, seconds: 0, isSource: true)
        guard let model, let callback = onSavePage, let activeSite,
              availableSites.contains(where: { $0.url == activeSite.absoluteString }),
              item.canLinkPage, FilmSiteSearch.canLinkPage(url, on: activeSite) else {
            status = "Kun en direkte film- eller afsnitsside fra den valgte favoritside kan gemmes."
            return false
        }
        let existing = model.bookmarks.filter { $0.url == item.id }
        guard existing.allSatisfy({ $0.title == title }) else {
            status = "Siden er gemt under en anden titel. Tjek bogmærket, før du knytter det til din se-liste."
            return false
        }
        // Append rather than displacing the user's first search site.
        let original = model.bookmarks
        if existing.isEmpty { model.bookmarks.append(BrowserLink(title: title, url: item.id)) }
        guard CastLibraryBridge.hasSavedBookmark(item) else {
            if existing.isEmpty { model.bookmarks = original }
            status = "Bogmærket kunne ikke gemmes. Din se-liste er uændret."
            return false
        }
        CastLibraryBridge.rememberPoster(poster, for: item)
        onSavePage = nil
        callback(item.pageKey)
        return true
    }

    func select(_ result: FilmSearchResult, savePage: Bool = false) {
        guard phase == .results, results.contains(result), let url = URL(string: result.url), let model, let activeSite,
              FilmSiteSearch.canUsePage(url, on: activeSite) else { return }
        if savePage && !saveSelection(url, title: result.label, poster: result.poster) { return }
        preparePage(url, result: result)
        model.open(.init(title: result.label, url: result.url))
    }

    struct ManualChoice: Identifiable {
        let id: UUID
        let page: URL
        let title: String
        let target: String
    }

    func manualChoice() -> ManualChoice? {
        guard let request, canSavePage, let browser = model?.browser, let activeSite,
              !browser.isLoading, !browser.webView.isLoading,
              let page = browser.webView.url, FilmSiteSearch.canLinkPage(page, on: activeSite),
              let title = browser.webView.title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty, title.count <= 270, !title.contains("://") else {
            status = "Åbn først selve filmen eller afsnittet. Søgesider og private links kan ikke gemmes."
            return nil
        }
        return ManualChoice(id: request.id, page: page, title: title, target: request.title)
    }

    func useCurrentPage(saving choice: ManualChoice? = nil) {
        guard let browser = model?.browser, let activeSite, !browser.isLoading,
              let url = browser.webView.url, FilmSiteSearch.canUsePage(url, on: activeSite) else {
            status = "Åbn først selve filmen på den valgte favoritside."
            return
        }
        if let choice {
            guard let current = manualChoice(), current.id == choice.id, current.title == choice.title,
                  current.page.absoluteString == choice.page.absoluteString else {
                status = "Siden er ændret. Tjek den igen, før du gemmer."
                return
            }
            guard saveSelection(url, title: choice.title) else { return }
        }
        preparePage(url)
        refresh()
    }

    func showResults() {
        guard !results.isEmpty, phase == .destination || phase == .media else { return }
        selection = nil; selectedPage = nil; selectedVideo = nil; candidates = []
        phase = .results; status = "Vælg den rigtige udgave."
    }

    func openSite() {
        guard let activeSite, let model else { return }
        let name = siteName ?? "Favoritside"
        task?.cancel(); generation = UUID()
        selection = nil; selectedPage = nil; selectedVideo = nil; candidates = []
        model.open(.init(title: name, url: activeSite.absoluteString))
        phase = .needsHelp
        status = "Søg på hjemmesiden. Åbn filmen, og vælg “Brug denne filmside”."
    }

    func reopenSelectedPage() {
        guard let model, let selectedPage else { return }
        preparePage(selectedPage, result: selection)
        model.open(.init(title: selection?.label ?? request?.title ?? "Film", url: selectedPage.absoluteString))
    }

    private func preparePage(_ url: URL, result: FilmSearchResult? = nil) {
        task?.cancel(); generation = UUID(); selectedPage = url; selectedVideo = nil
        selection = result
        previousCastAttempt = nil; awaitingResumeChoice = false
        candidates = []; mediaSince = Date(); launchedAutomatically = false
        phase = destination == nil ? .destination : .media
        status = destination == nil ? "Hvor vil du se filmen?" : "Åbner afspilleren. Tryk Play på siden, hvis den kræver det."
    }

    private var isOnSelectedPage: Bool {
        guard let browser = model?.browser, !browser.isLoading, let current = browser.webView.url,
              let selectedPage else { return false }
        if requiresExplicitVideo { return current.absoluteString == selectedPage.absoluteString }
        return FilmSiteSearch.samePage(current, as: selectedPage)
    }

    func refresh() {
        guard request != nil, let model else { return }
        if phase == .connecting, destination == .television {
            if awaitingResumeChoice, model.resumePromptVideo == nil, model.attemptID == previousCastAttempt {
                awaitingResumeChoice = false; phase = .media; status = "Afspilningen blev ikke startet. Vælg videoen for at prøve igen."
            } else if let selectedVideo, model.retryTarget?.video.url == selectedVideo,
                      model.attemptID != previousCastAttempt, model.resumePromptVideo == nil,
                      model.pendingAutoCast == nil, model.currentAttemptIsPlaying {
                phase = .playing; status = "Filmen spiller på \(model.deviceName ?? "Chromecast")."
            } else if model.resumePromptVideo == nil, model.attemptID != previousCastAttempt,
                      model.retryTarget?.video.url != selectedVideo {
                phase = .needsHelp
                status = "Denne film er ikke længere valgt på TV’et."
            } else if model.needsStatusCheck {
                status = model.playbackMessage
            } else if model.canRetryCast, model.attemptID != previousCastAttempt {
                phase = .needsHelp
                status = model.playbackMessage
            } else {
                status = model.resumePromptVideo != nil ? "Vælg om filmen skal fortsætte eller starte forfra." :
                    model.pendingAutoCast != nil ? "Vælg din Chromecast i enhedslisten." : model.castFeedback ?? "Venter på bekræftelse fra TV’et…"
            }
            return
        }
        guard phase == .media, selectedPage != nil else { return }
        guard isOnSelectedPage else {
            if !candidates.isEmpty { candidates = [] }
            if !model.browser.isLoading, let since = mediaSince, Date().timeIntervalSince(since) > 4 {
                phase = .needsHelp
                status = "Gå tilbage til den valgte film, eller vælg den nye filmside."
            }
            return
        }
        // The browser clears candidates on navigation; embedded players can have another origin.
        let found = model.displayVideos
        if candidates != found { candidates = found }
        // Never cast a short advert or guess between several media candidates.
        if !requiresExplicitVideo, !launchedAutomatically, selectedReleaseMatchesRequest, candidates.count == 1, let video = candidates.first,
           video.duration >= 300, let query = selection.map({ FilmTitleQuery($0.title) }) ?? request?.searchQuery,
           query.rank(title: video.title, year: selection?.year) == 0 {
            launchedAutomatically = true; play(video); return
        }
        if !candidates.isEmpty { status = "Afspilleren er fundet. Vælg videoen for at starte på \(destination?.title ?? "din enhed")." }
        else if let since = mediaSince, Date().timeIntervalSince(since) > 15 {
            status = "Tryk Play i sidens afspiller. Når en kompatibel video er klar, kan den sendes videre herfra."
        }
    }

    private var selectedReleaseMatchesRequest: Bool {
        guard let query = request?.searchQuery, let selection else { return false }
        return query.rank(title: selection.title, year: selection.year) == 0
    }

    func play(_ video: VideoCandidate) {
        guard isOnSelectedPage, candidates.contains(video), let model, model.displayVideos.contains(video) else { return }
        if destination == .television && !video.isDirect {
            phase = .needsHelp; status = "Denne video kan ikke sendes direkte til Chromecast. Åbn afspilleren på iPhone."; return
        }
        selectedVideo = video.url
        if destination == .television {
            previousCastAttempt = model.attemptID
            phase = .connecting; status = "Forbinder til Chromecast…"
            model.cast(video)
            awaitingResumeChoice = model.resumePromptVideo?.url == video.url
        } else {
            startOnPhone(video.url)
        }
    }

    func startOnPhone(_ source: String? = nil) {
        guard let model else { return }
        if requiresExplicitVideo && source == nil {
            choose(.phone)
            return
        }
        guard isOnSelectedPage else {
            status = "Vent til den valgte filmside er åbnet, eller åbn siden igen."
            return
        }
        if let selectedVideo, model.retryTarget?.video.url == selectedVideo, phase == .connecting {
            model.cancelCastRecovery()
        }
        if let selectedVideo, model.resumePromptVideo?.url == selectedVideo { model.cancelResumePrompt() }
        model.selectedTab = .browser
        destination = .phone; phase = .connecting; status = "Starter på iPhone…"
        task?.cancel(); let token = generation
        task = Task { [weak self] in
            let playing = await model.browser.playFilmOnPhone(source: source)
            guard let self, !Task.isCancelled, generation == token else { return }
            phase = playing ? .playing : .media
            status = playing ? "Filmen spiller på iPhone." : "Tryk Play i sidens afspiller. Siden kræver dit tryk for at starte."
        }
    }

    func cancel() {
        task?.cancel(); task = nil; generation = UUID()
        if phase == .connecting, let model, let selectedVideo, model.retryTarget?.video.url == selectedVideo {
            model.cancelCastRecovery()
        }
        if let selectedVideo, model?.resumePromptVideo?.url == selectedVideo { model?.cancelResumePrompt() }
        model?.browser.siteSearchTask?.cancel()
        request = nil; activeSite = nil; selection = nil; onSavePage = nil; requiresExplicitVideo = false
        selectedPage = nil; selectedVideo = nil; results = []; candidates = []
        previousCastAttempt = nil; awaitingResumeChoice = false
    }
}
