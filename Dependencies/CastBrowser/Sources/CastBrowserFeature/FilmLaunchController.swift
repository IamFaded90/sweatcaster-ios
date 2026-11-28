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
    weak var model: CastAppModel?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var selectedPage: URL?
    private var selectedVideo: String?
    private var previousCastAttempt: UUID?
    private var awaitingResumeChoice = false
    private var mediaSince: Date?
    private var launchedAutomatically = false
    var hasSelectedPage: Bool { selectedPage != nil }
    var canRetry: Bool { phase == .needsHelp && selectedVideo != nil && selectedPage != nil }

    func retry() {
        if let candidate = candidates.first(where: { $0.url == selectedVideo }) { play(candidate) }
        else if selectedPage != nil { phase = .media; refresh() }
    }
    var site: URL {
        let stored = UserDefaults.standard.string(forKey: "castbrowser.filmSearchSite") ?? ""
        if let raw = model?.bookmarks.first(where: { $0.url == stored })?.url,
           let url = URL(string: raw), FilmSiteSearch.host(url) != nil { return url }
        return URL(string: "https://cinejoy.pk/")!
    }

    func begin(_ value: FilmPlaybackRequest) {
        cancel()
        request = value; destination = value.destination; results = []; candidates = []
        phase = .destination; status = "Hvor vil du se “\(value.title)”?"
        if let target = value.destination { choose(target) }
    }

    func choose(_ value: FilmPlaybackRequest.Destination) {
        destination = value
        search()
    }

    func changeSite(_ url: String) {
        guard let page = URL(string: url), FilmSiteSearch.host(page) != nil else { return }
        UserDefaults.standard.set(url, forKey: "castbrowser.filmSearchSite")
        if destination != nil { search() }
    }

    func search() {
        guard let request, let model, destination != nil else { return }
        task?.cancel(); generation = UUID(); let token = generation; let source = site
        results = []; candidates = []; selectedPage = nil; selectedVideo = nil; launchedAutomatically = false
        phase = .searching; status = "Finder “\(request.title)” på \(source.host ?? "filmsiden")…"
        model.selectedTab = .browser
        model.browser.searchFilm(request.title, on: source)
        task = Task { [weak self] in
            guard let self else { return }
            guard let scriptURL = Bundle.module.url(forResource: "FilmSearchResults", withExtension: "js"),
                  let script = try? String(contentsOf: scriptURL, encoding: .utf8) else {
                self.phase = .needsHelp; self.status = "Vælg filmen på hjemmesiden, og tryk “Brug denne filmside”."; return
            }
            for _ in 0..<30 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard self.generation == token, !Task.isCancelled else { return }
                if model.browser.isLoading { continue }
                let raw = try? await model.browser.webView.callAsyncJavaScript(script,
                    arguments: ["query": request.title, "expectedHost": FilmSiteSearch.host(source) ?? ""], in: nil, contentWorld: .page)
                guard self.generation == token, !Task.isCancelled else { return }
                guard let json = raw as? String, let data = json.data(using: .utf8), data.count <= 100_000,
                      let values = try? JSONDecoder().decode([FilmSearchResult].self, from: data) else { continue }
                let matches = FilmSearchResult.validated(values, query: request.title, site: source)
                guard !matches.isEmpty else { continue }
                self.results = matches; self.phase = .results; self.status = "Vælg den rigtige film."
                // Explicit selection avoids confusing remakes, trailers or similarly named films.
                return
            }
            self.phase = .needsHelp
            self.status = "Vælg filmen i sidens søgeresultater nedenfor. Tryk derefter “Brug denne filmside”."
        }
    }

    func select(_ result: FilmSearchResult) {
        guard results.contains(result), let url = URL(string: result.url), let model else { return }
        preparePage(url)
        model.open(.init(title: result.title, url: result.url))
    }

    func useCurrentPage() {
        guard let url = model?.browser.webView.url, FilmSiteSearch.host(url) != nil else { return }
        preparePage(url)
        refresh()
    }

    private func preparePage(_ url: URL) {
        task?.cancel(); generation = UUID(); selectedPage = url; selectedVideo = nil
        previousCastAttempt = nil; awaitingResumeChoice = false
        candidates = []; phase = .media; mediaSince = Date(); launchedAutomatically = false
        status = "Åbner afspilleren. Tryk på sidens Play-knap, hvis filmen ikke starter."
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
            } else if model.canRetryCast, model.attemptID != previousCastAttempt {
                phase = .needsHelp; status = "TV’et kunne ikke starte filmen. Prøv igen eller vælg iPhone."
            } else {
                status = model.resumePromptVideo != nil ? "Vælg om filmen skal fortsætte eller starte forfra." :
                    model.pendingAutoCast != nil ? "Vælg din Chromecast i enhedslisten." : model.castFeedback ?? "Venter på bekræftelse fra TV’et…"
            }
            return
        }
        guard phase == .media, let selectedPage,
              let page = model.browser.webView.url, FilmSiteSearch.host(page) == FilmSiteSearch.host(selectedPage) else { return }
        // The browser clears candidates on navigation; embedded players can have another origin.
        candidates = model.displayVideos
        // Never cast a short advert or guess between several media candidates.
        if !launchedAutomatically, candidates.count == 1, let video = candidates.first,
           video.duration >= 300, let request,
           FilmPlaybackRequest.normalized(video.title).contains(FilmPlaybackRequest.normalized(request.title)) {
            launchedAutomatically = true; play(video); return
        }
        if !candidates.isEmpty { status = "Afspilleren er fundet. Vælg videoen for at starte på \(destination?.title ?? "din enhed")." }
        else if let since = mediaSince, Date().timeIntervalSince(since) > 15 {
            status = "Tryk Play i sidens afspiller. Når en kompatibel video er klar, kan den sendes videre herfra."
        }
    }

    func play(_ video: VideoCandidate) {
        guard candidates.contains(where: { $0.url == video.url }), let model else { return }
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
        guard let model, selectedPage != nil else { return }
        if let selectedVideo, model.retryTarget?.video.url == selectedVideo, phase == .connecting {
            model.cancelCastRecovery()
        }
        if model.resumePromptVideo?.url == selectedVideo { model.cancelResumePrompt() }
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
        request = nil; selectedPage = nil; selectedVideo = nil; results = []; candidates = []
        previousCastAttempt = nil; awaitingResumeChoice = false
    }
}
