import SwiftUI
import WebKit

// MARK: - Library sites
//
// The libraries attached to Film (default bookmarks in CastAppModel).
// A library profile is a native front page whose content is extracted live
// from the site's own rendered front page at use time — the same hidden
// WKWebView pattern FavoritePreviewStore already uses for favorite previews.
// Nothing is hardcoded: if a site cannot be read, the profile shows an
// honest empty state instead of invented titles, posters or ratings.

struct LibrarySite: Identifiable {
    let id: String
    let name: String
    let home: URL
    let accent: Color
    /// Cinejoy gets the full treatment: strict title-route validation,
    /// provider/genre chips and detail enrichment from its own pages.
    let isCinejoy: Bool

    static let cinejoy = LibrarySite(
        id: "cinejoy.pk", name: "Cinejoy", home: URL(string: "https://cinejoy.pk/")!,
        accent: Color(red: 0.30, green: 0.76, blue: 0.94), isCinejoy: true)
    static let movy = LibrarySite(
        id: "movy.sx", name: "Movy", home: URL(string: "https://www.movy.sx/")!,
        accent: Color(red: 0.55, green: 0.42, blue: 0.96), isCinejoy: false)
    static let popcornMovies = LibrarySite(
        id: "popcornmovies.ac", name: "PopcornMovies", home: URL(string: "https://popcornmovies.ac/")!,
        accent: Color(red: 0.98, green: 0.66, blue: 0.25), isCinejoy: false)
    static let sevenMovies = LibrarySite(
        id: "7movies.ac", name: "7Movies", home: URL(string: "https://7movies.ac/")!,
        accent: Color(red: 0.96, green: 0.38, blue: 0.52), isCinejoy: false)
    static let atlantic = LibrarySite(
        id: "atlantic.st", name: "Atlantic", home: URL(string: "https://atlantic.st/")!,
        accent: Color(red: 0.25, green: 0.78, blue: 0.72), isCinejoy: false)

    static let catalogs: [LibrarySite] = [.cinejoy, .movy, .popcornMovies, .sevenMovies, .atlantic]

    /// FMHY and the P-Stream Forks anchor are link directories, not title
    /// catalogs, so they deliberately have no profile and keep their
    /// existing tile. Vidora is a player route, not a library.
    static func matching(_ urlString: String) -> LibrarySite? {
        guard let url = URL(string: urlString), let host = FilmSiteSearch.host(url) else { return nil }
        return catalogs.first { $0.id == host }
    }
}

// MARK: - Extracted content

struct LibraryTitle: Identifiable, Equatable {
    var id: String { pageURL.absoluteString }
    let title: String
    let pageURL: URL
    let posterURL: String?
    let rating: Double?
    let year: Int?
    /// "movie" or "series" when the URL itself says so (Cinejoy), else nil.
    let kind: String?

    var metaLine: String {
        var parts: [String] = []
        if let rating { parts.append("★ " + String(format: "%.1f", rating)) }
        if let year { parts.append(String(year)) }
        if let kind { parts.append(kind == "series" ? "Serie" : "Film") }
        return parts.joined(separator: " · ")
    }
}

struct LibrarySection: Identifiable, Equatable {
    var id: String { title }
    let title: String
    let titles: [LibraryTitle]
    var isTop10: Bool { title.localizedCaseInsensitiveContains("top 10") }
}

struct LibraryHero: Equatable {
    let title: LibraryTitle
    let backdropURL: String?
    /// The site's own hero label, e.g. "#2 on Cinejoy today". Never invented.
    let label: String?
}

// MARK: - Profile feed (hidden web view extraction)

@MainActor
final class LibraryProfileStore: NSObject, ObservableObject, @preconcurrency WKNavigationDelegate {
    enum LoadState: Equatable { case idle, loading, loaded, failed }

    @Published private(set) var state: LoadState = .idle
    @Published private(set) var sections: [LibrarySection] = []
    @Published private(set) var hero: LibraryHero?

    let site: LibrarySite
    private var webView: WKWebView?
    private var pollTask: Task<Void, Never>?
    private var bestRaw: RawFeed?

    init(site: LibrarySite) {
        self.site = site
        super.init()
    }

    /// First posters across hero + sections, used as the overview card collage.
    var posterPreview: [String] {
        var urls: [String] = []
        if let poster = hero?.title.posterURL { urls.append(poster) }
        for section in sections {
            for title in section.titles {
                if let poster = title.posterURL, !urls.contains(poster) { urls.append(poster) }
                if urls.count >= 4 { return urls }
            }
        }
        return urls
    }

    func loadIfNeeded() {
        guard state == .idle else { return }
        start()
    }

    func reload() {
        pollTask?.cancel()
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        bestRaw = nil
        sections = []
        hero = nil
        state = .idle
        start()
    }

    private func start() {
        state = .loading
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        view.navigationDelegate = self
        webView = view
        view.load(URLRequest(url: site.home, cachePolicy: .reloadIgnoringLocalCacheData))
        // A slow or broken site must never wedge the front page.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self, weak view] in
            guard let self, let view, self.webView === view, self.state == .loading else { return }
            self.finish()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            // Cinejoy fills its rows with JS seconds after load; poll until
            // the catalogue is populated, keeping the best result seen.
            for attempt in 0..<14 {
                try? await Task.sleep(for: .milliseconds(1100))
                guard !Task.isCancelled, self.webView === webView else { return }
                if attempt > 0 {
                    // Rows below the fold often render lazily; walk the page
                    // so the site builds them before the next extraction.
                    let fraction = Double(attempt) / 14.0
                    _ = try? await webView.evaluateJavaScript(
                        "window.scrollTo(0, document.body.scrollHeight * \(fraction))")
                    try? await Task.sleep(for: .milliseconds(450))
                    guard !Task.isCancelled, self.webView === webView else { return }
                }
                if let feed = await self.extract(from: webView) {
                    if (self.bestRaw?.cards.count ?? 0) < feed.cards.count { self.bestRaw = feed }
                    if feed.cards.count >= 8 { break }
                }
            }
            self.finish()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if webView === self.webView { finish() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === self.webView { finish() }
    }

    private func finish() {
        pollTask?.cancel()
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        guard let raw = bestRaw else { state = .failed; return }
        let built = Self.build(raw, site: site)
        sections = built.sections
        hero = built.hero
        state = built.sections.isEmpty && built.hero == nil ? .failed : .loaded
    }

    // MARK: Extraction

    private struct RawCard: Decodable {
        let href: String
        let poster: String
        let alt: String
        let lines: [String]
        let section: String
    }
    private struct RawHero: Decodable {
        let backdrop: String
        let href: String
        let label: String
    }
    private struct RawFeed: Decodable {
        let cards: [RawCard]
        let hero: RawHero?
    }

    private func extract(from webView: WKWebView) async -> RawFeed? {
        let value = try? await webView.callAsyncJavaScript(
            Self.extractScript, arguments: [:], in: nil, contentWorld: .page)
        guard let json = value as? String, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(RawFeed.self, from: data)
    }

    /// Generic, structure-based extraction: catalogue cards are anchors with
    /// a poster image; the nearest preceding heading names their section.
    /// Works on Cinejoy's rendered DOM and on the other catalogues' grids.
    private static let extractScript = #"""
    (() => {
      const clean = s => (s || '').replace(/\s+/g, ' ').trim();
      const cards = [];
      const seen = new Set();
      let section = '';
      const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_ELEMENT);
      let node;
      while ((node = walker.nextNode())) {
        if (/^H[1-3]$/.test(node.tagName)) {
          const t = clean(node.innerText);
          if (t && t.length <= 60) section = t;
          continue;
        }
        if (node.tagName !== 'A') continue;
        const href = node.href || '';
        if (!href || seen.has(href)) continue;
        const img = node.querySelector('img');
        if (!img) continue;
        const poster = img.currentSrc || img.src || '';
        if (!poster || poster.startsWith('data:')) continue;
        if ((img.naturalWidth || 0) > 0 && img.naturalWidth < 50) continue;
        const path = new URL(href).pathname;
        if (/\/(provider|genre|studio|login|signup|account|search)(\/|$)/.test(path)) continue;
        seen.add(href);
        const lines = (node.innerText || '').split('\n').map(clean).filter(Boolean);
        cards.push({ href, poster, alt: clean(img.alt), lines, section });
        if (cards.length >= 220) break;
      }
      let hero = null;
      const bodyText = document.body ? (document.body.innerText || '') : '';
      const labelMatch = bodyText.match(/#\d+\s+on\s+[^\n]{0,40}today/i);
      let best = null, bestArea = 0;
      document.querySelectorAll('img').forEach(im => {
        const r = im.getBoundingClientRect();
        const area = r.width * r.height;
        if (r.width >= 300 && area > bestArea) { bestArea = area; best = im; }
      });
      if (best) {
        const anchor = best.closest('a');
        hero = { backdrop: best.currentSrc || best.src || '',
                 href: anchor ? anchor.href : '',
                 label: labelMatch ? labelMatch[0] : '' };
      }
      return JSON.stringify({ cards, hero });
    })()
    """#

    // MARK: Building models (all validation happens here, in Swift)

    private static func build(_ raw: RawFeed, site: LibrarySite) -> (sections: [LibrarySection], hero: LibraryHero?) {
        var titles: [LibraryTitle] = []
        var seen = Set<String>()
        for card in raw.cards {
            guard let title = makeTitle(card, site: site), seen.insert(title.id).inserted else { continue }
            titles.append(title)
        }
        var hero: LibraryHero?
        if let rawHero = raw.hero, !rawHero.backdrop.isEmpty {
            let match = titles.first { $0.pageURL.absoluteString == rawHero.href }
            if let match {
                hero = LibraryHero(title: match, backdropURL: rawHero.backdrop,
                                   label: rawHero.label.isEmpty ? nil : rawHero.label)
            }
        }
        var order: [String] = []
        var grouped: [String: [LibraryTitle]] = [:]
        for card in raw.cards {
            guard let title = titles.first(where: { $0.pageURL.absoluteString == card.href }) else { continue }
            let name = card.section.isEmpty ? "Fremhævet" : card.section
            if grouped[name] == nil { order.append(name) }
            grouped[name, default: []].append(title)
        }
        var sections: [LibrarySection] = []
        for name in order {
            guard let items = grouped[name] else { continue }
            // The pre-heading zone feeds the hero; it is not a row of its own.
            if name == "Fremhævet" { continue }
            if items.count < 2 && sections.count >= 2 { continue }
            sections.append(LibrarySection(title: name, titles: Array(items.prefix(20))))
            if sections.count >= 8 { break }
        }
        return (sections, hero)
    }

    private static func makeTitle(_ card: RawCard, site: LibrarySite) -> LibraryTitle? {
        guard let page = URL(string: card.href) else { return nil }
        if site.isCinejoy {
            guard FilmSiteSearch.canLinkPage(page, on: site.home) else { return nil }
        } else {
            guard FilmSiteSearch.canUsePage(page, on: site.home),
                  page.pathComponents.dropFirst().count >= 2 else { return nil }
        }
        var rating: Double?
        var year: Int?
        var name = card.alt
        for line in card.lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if rating == nil {
                let digits = trimmed.replacingOccurrences(of: "★", with: "").trimmingCharacters(in: .whitespaces)
                if let value = Double(digits.replacingOccurrences(of: ",", with: ".")), value > 0, value <= 10,
                   digits.range(of: #"^\d{1,2}([.,]\d)?$"#, options: .regularExpression) != nil {
                    rating = value
                    continue
                }
            }
            if year == nil, let value = Int(trimmed), (1930...2099).contains(value),
               trimmed.range(of: #"^(19|20)\d{2}$"#, options: .regularExpression) != nil {
                year = value
                continue
            }
            if name.isEmpty, trimmed.count >= 2 { name = trimmed }
        }
        guard !name.isEmpty, name.count <= 200 else { return nil }
        var kind: String?
        if page.pathComponents.contains("series") { kind = "series" }
        else if page.pathComponents.contains("movie") { kind = "movie" }
        return LibraryTitle(title: name, pageURL: page,
                            posterURL: card.poster.isEmpty ? nil : card.poster,
                            rating: rating, year: year, kind: kind)
    }
}

// MARK: - Detail enrichment (Cinejoy title pages)

struct LibraryDetail: Equatable {
    var overview: String?
    var backdropURL: String?
    var posterURL: String?
    var genres: [String] = []
    var rating: Double?
    var runtimeText: String?
}

@MainActor
final class LibraryDetailStore: NSObject, ObservableObject, @preconcurrency WKNavigationDelegate {
    @Published private(set) var detail: LibraryDetail?
    @Published private(set) var done = false
    private var webView: WKWebView?
    private var pollTask: Task<Void, Never>?

    func load(_ page: URL) {
        guard webView == nil, !done else { return }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        view.navigationDelegate = self
        webView = view
        view.load(URLRequest(url: page, cachePolicy: .reloadIgnoringLocalCacheData))
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self, weak view] in
            guard let self, let view, self.webView === view, !self.done else { return }
            self.finish()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        pollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for _ in 0..<8 {
                if let found = await self.extract(from: webView) {
                    self.detail = found
                    if found.overview != nil || !found.genres.isEmpty { break }
                }
                try? await Task.sleep(for: .milliseconds(900))
            }
            self.finish()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if webView === self.webView { finish() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === self.webView { finish() }
    }

    private func finish() {
        pollTask?.cancel()
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        done = true
    }

    private struct RawDetail: Decodable {
        let image: String
        let description: String
        let genres: [String]
        let rating: String
        let runtime: String
    }

    private func extract(from webView: WKWebView) async -> LibraryDetail? {
        let value = try? await webView.callAsyncJavaScript(
            Self.detailScript, arguments: [:], in: nil, contentWorld: .page)
        guard let json = value as? String, let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode(RawDetail.self, from: data) else { return nil }
        var detail = LibraryDetail()
        detail.overview = raw.description.isEmpty ? nil : raw.description
        detail.backdropURL = raw.image.isEmpty ? nil : raw.image
        detail.posterURL = raw.image.isEmpty ? nil : raw.image
        detail.genres = raw.genres
        detail.rating = Double(raw.rating.replacingOccurrences(of: ",", with: "."))
        detail.runtimeText = raw.runtime.isEmpty ? nil : raw.runtime + " min"
        return detail
    }

    /// og-meta carries poster/backdrop and description on Cinejoy title
    /// pages; genres are the page's own genre links. Text patterns are
    /// best-effort and simply stay empty when the page does not offer them.
    private static let detailScript = #"""
    (() => {
      const meta = p => {
        const el = document.querySelector('meta[property="' + p + '"]');
        return el ? (el.getAttribute('content') || '') : '';
      };
      const genres = [...new Set([...document.querySelectorAll('a[href*="genre="]')]
        .map(a => (a.innerText || '').trim()).filter(Boolean))].slice(0, 6);
      const bodyText = document.body ? (document.body.innerText || '') : '';
      const ratingMatch = bodyText.match(/★\s*(\d+(?:[.,]\d+)?)/);
      const runtimeMatch = bodyText.match(/(\d+)\s*(?:min|minutes)\b/i);
      return JSON.stringify({
        image: meta('og:image'),
        description: meta('og:description'),
        genres,
        rating: ratingMatch ? ratingMatch[1] : '',
        runtime: runtimeMatch ? runtimeMatch[1] : ''
      });
    })()
    """#
}

// MARK: - Profile content (shared by the front page and profile sheets)

struct LibraryProfileContent: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @ObservedObject var store: LibraryProfileStore
    @ObservedObject var model: CastAppModel
    let site: LibrarySite
    @State private var selected: LibraryTitle?

    var body: some View {
        Group {
            switch store.state {
            case .idle, .loading:
                ProgressView {
                    Text("Henter " + site.name + ".").font(Style.body).foregroundStyle(Style.muted)
                }
                .accessibilityElement(children: .combine)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, Style.small)
            case .failed:
                VStack(alignment: .leading, spacing: Style.small) {
                    Text(site.name + " kunne ikke hentes").font(Style.title)
                    Text("Forsiden kræver JavaScript og forbindelse. Du kan åbne sitet direkte i browseren i stedet.")
                        .font(Style.body).foregroundStyle(Style.muted)
                    let actions = textSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: Style.small))
                        : AnyLayout(HStackLayout(spacing: Style.small))
                    actions {
                        Button("Prøv igen") { store.reload() }
                            .buttonStyle(.bordered)
                        Button("Åbn i browser") { model.open(BrowserLink(title: site.name, url: site.home.absoluteString)) }
                            .buttonStyle(.borderedProminent)
                    }.controlSize(.large)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Style.space).filmSurface(radius: Style.radius)
            case .loaded:
                VStack(alignment: .leading, spacing: Style.space) {
                    if let hero = store.hero {
                        LibraryHeroView(hero: hero, site: site) { selected = hero.title }
                    }
                    if site.isCinejoy {
                        providerChips
                        genreChips
                    }
                    ForEach(store.sections) { section in
                        LibraryRow(section: section) { selected = $0 }
                    }
                }
            }
        }
        .sheet(item: $selected) { title in
            LibraryDetailView(title: title, site: site, model: model).filmPresentation()
        }
        .task { store.loadIfNeeded() }
    }

    private var providerChips: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Udbydere på Cinejoy").font(Style.title).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(Self.providers, id: \.id) { provider in
                        Button(provider.name) {
                            model.open(BrowserLink(title: provider.name,
                                                   url: "https://cinejoy.pk/provider/" + String(provider.id)))
                        }
                        .buttonStyle(.bordered).controlSize(.large)
                    }
                }.padding(.horizontal, Style.space)
            }.padding(.horizontal, -Style.space)
        }
    }

    private var genreChips: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Genrer på Cinejoy").font(Style.title).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(Self.genres, id: \.slug) { genre in
                        Button(genre.name) {
                            model.open(BrowserLink(title: genre.name,
                                                   url: "https://cinejoy.pk/movies?genre=" + genre.slug))
                        }
                        .buttonStyle(.bordered).controlSize(.large)
                    }
                }.padding(.horizontal, Style.space)
            }.padding(.horizontal, -Style.space)
        }
    }

    // Provider IDs are TMDB watch-provider IDs, verified on the live site.
    private static let providers: [(name: String, id: Int)] = [
        ("Netflix", 8), ("Prime Video", 9), ("Apple TV+", 350), ("Hulu", 15),
        ("HBO Max", 1899), ("Paramount+", 2303), ("Peacock", 386), ("Starz", 43),
        ("MGM+", 34), ("Pluto TV", 300)
    ]
    // Genre tabs verified on the live site; slugs follow its ?genre= pattern.
    private static let genres: [(name: String, slug: String)] = [
        ("Action", "action"), ("Comedy", "comedy"), ("Horror", "horror"),
        ("Thriller", "thriller"), ("Drama", "drama")
    ]
}

struct LibraryHeroView: View {
    let hero: LibraryHero
    let site: LibrarySite
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            ZStack(alignment: .bottomLeading) {
                Group {
                    if let backdrop = hero.backdropURL ?? hero.title.posterURL, let url = URL(string: backdrop) {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image { image.resizable().scaledToFill() }
                        }
                    }
                }
                .frame(maxWidth: .infinity).frame(height: 240).clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.82)],
                               startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 5) {
                    if let label = hero.label {
                        Text(label)
                            .font(.caption.weight(.bold)).foregroundStyle(.black)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color(red: 0.30, green: 0.76, blue: 0.94), in: Capsule())
                    }
                    Text(hero.title.title)
                        .font(.system(.title2, design: .default, weight: .bold))
                        .foregroundStyle(.white).lineLimit(2)
                    if !hero.title.metaLine.isEmpty {
                        Text(hero.title.metaLine).font(.subheadline).foregroundStyle(.white.opacity(0.85))
                    }
                    Label("Se mere", systemImage: "play.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                }
                .padding(Style.space)
            }
            .clipShape(RoundedRectangle(cornerRadius: Style.radius))
            .overlay { RoundedRectangle(cornerRadius: Style.radius).strokeBorder(.white.opacity(0.15)) }
            .shadow(color: .black.opacity(0.28), radius: 10, y: 5)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hero.title.title)
    }
}

struct LibraryRow: View {
    let section: LibrarySection
    let open: (LibraryTitle) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(section.title).font(Style.title).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    if section.isTop10 {
                        ForEach(Array(section.titles.enumerated()), id: \.element.id) { index, title in
                            HStack(alignment: .bottom, spacing: 2) {
                                Text(String(index + 1))
                                    .font(.system(size: 56, weight: .black, design: .default))
                                    .foregroundStyle(Style.accent)
                                LibraryPosterCard(title: title) { open(title) }
                            }
                        }
                    } else {
                        ForEach(section.titles) { title in
                            LibraryPosterCard(title: title) { open(title) }
                        }
                    }
                }.padding(.horizontal, Style.space)
            }.padding(.horizontal, -Style.space)
        }
    }
}

struct LibraryPosterCard: View {
    let title: LibraryTitle
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 5) {
                MediaArtwork(poster: title.posterURL)
                    .frame(width: 104, height: 156)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
                Text(title.title)
                    .font(Style.meta.weight(.semibold)).foregroundStyle(Style.ink)
                    .lineLimit(2).frame(width: 104, alignment: .leading)
                if !title.metaLine.isEmpty {
                    Text(title.metaLine)
                        .font(Style.meta).foregroundStyle(Style.muted).lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title.title + (title.metaLine.isEmpty ? "" : ", " + title.metaLine))
    }
}

// MARK: - Profile sheet (one per library)

struct LibraryProfileView: View {
    let site: LibrarySite
    @ObservedObject var model: CastAppModel
    @StateObject private var store: LibraryProfileStore
    @Environment(\.dismiss) private var dismiss

    init(site: LibrarySite, model: CastAppModel) {
        self.site = site
        self.model = model
        _store = StateObject(wrappedValue: LibraryProfileStore(site: site))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LibraryProfileContent(store: store, model: model, site: site)
                    .padding(Style.space)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
            }
            .navigationTitle(site.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Luk") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Åbn i browser", systemImage: "safari") {
                        model.open(BrowserLink(title: site.name, url: site.home.absoluteString))
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Title detail

struct LibraryDetailView: View {
    let title: LibraryTitle
    let site: LibrarySite
    @ObservedObject var model: CastAppModel
    @StateObject private var detailStore = LibraryDetailStore()
    @Environment(\.dismiss) private var dismiss

    private var detail: LibraryDetail? { detailStore.detail }
    private var rating: Double? { detail?.rating ?? title.rating }
    private var metaLine: String {
        var parts: [String] = []
        if let rating { parts.append("★ " + String(format: "%.1f", rating)) }
        if let year = title.year { parts.append(String(year)) }
        if let runtime = detail?.runtimeText { parts.append(runtime) }
        if let kind = title.kind { parts.append(kind == "series" ? "Serie" : "Film") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Style.space) {
                ZStack(alignment: .bottomLeading) {
                    Group {
                        if let backdrop = detail?.backdropURL ?? title.posterURL, let url = URL(string: backdrop) {
                            AsyncImage(url: url) { phase in
                                if let image = phase.image { image.resizable().scaledToFill() }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity).frame(height: 250).clipped()
                    LinearGradient(colors: [.clear, .black.opacity(0.85)],
                                   startPoint: .center, endPoint: .bottom)
                    Text(title.title)
                        .font(.system(.title2, design: .default, weight: .bold))
                        .foregroundStyle(.white).lineLimit(3)
                        .padding(Style.space)
                }
                .clipShape(RoundedRectangle(cornerRadius: Style.radius))

                if !metaLine.isEmpty {
                    Text(metaLine).font(Style.body.weight(.semibold)).foregroundStyle(Style.ink)
                }
                if let genres = detail?.genres, !genres.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 8) {
                            ForEach(genres, id: \.self) { genre in
                                Text(genre).font(Style.meta)
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .filmSurface(radius: 20)
                            }
                        }
                    }
                }
                if let overview = detail?.overview {
                    Text(overview).font(Style.body).foregroundStyle(Style.ink)
                } else if site.isCinejoy, !detailStore.done {
                    HStack(spacing: Style.small) {
                        ProgressView()
                        Text("Henter detaljer fra " + site.name + "…")
                            .font(Style.body).foregroundStyle(Style.muted)
                    }
                }
                Button {
                    model.open(BrowserLink(title: title.title, url: title.pageURL.absoluteString))
                    dismiss()
                } label: {
                    Label("Afspil på " + site.name, systemImage: "play.fill")
                        .frame(maxWidth: .infinity).padding(.vertical, Style.small)
                }.buttonStyle(.borderedProminent).controlSize(.large)
                Text("Åbner titlen hos " + site.name + " i Film-browseren, hvor videoen findes og kan castes som i dag.")
                    .font(Style.meta).foregroundStyle(Style.muted)
            }
            .padding(Style.space)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .task { if site.isCinejoy { detailStore.load(title.pageURL) } }
    }
}

// MARK: - Overview brand card (replaces the site-screenshot tile)

struct LibraryBrandCard: View {
    let link: BrowserLink
    let site: LibrarySite
    /// Live posters from the site's own front page, when already loaded.
    let posters: [String]
    let openProfile: () -> Void
    let open: () -> Void
    let remove: () -> Void

    var body: some View {
        Button(action: openProfile) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    LinearGradient(colors: [site.accent, site.accent.opacity(0.45)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    if posters.isEmpty {
                        Text(String(site.name.prefix(1)))
                            .font(.system(size: 44, weight: .black, design: .default))
                            .foregroundStyle(.white.opacity(0.92))
                    } else {
                        HStack(spacing: 3) {
                            ForEach(Array(posters.prefix(4).enumerated()), id: \.offset) { _, poster in
                                AsyncImage(url: URL(string: poster)) { phase in
                                    if let image = phase.image { image.resizable().scaledToFill() }
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
                .frame(height: 112)
                .frame(maxWidth: .infinity)
                .clipped()
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Style.small) {
                    Text(link.title).font(Style.body.weight(.semibold)).lineLimit(1)
                    Text(site.name + " · Se kataloget")
                        .font(Style.meta).foregroundStyle(Style.muted).lineLimit(1)
                }
                .padding(.horizontal, Style.small)
                .padding(.vertical, Style.small)
            }
            .filmSurface(radius: Style.radius)
            .clipShape(RoundedRectangle(cornerRadius: Style.radius))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(link.title + ", bibliotek")
        .accessibilityHint("Åbner bibliotekets forside")
        .contextMenu {
            Button("Åbn i browser", systemImage: "safari") { open() }
            Button("Fjern favoritside", systemImage: "trash", role: .destructive) { remove() }
        }
    }
}

// MARK: - FMHY register profile
//
// FMHY (fmhy.net/video) is not a title catalogue — it is a categorized
// register of streaming sites, each listed with FMHY's own feature marks
// (resolution, dual audio, external subs, ad-toggle, popup-free). It
// therefore gets its own profile form instead of a poster profile: the
// register's categories as calm glass sections, one row per site, marks
// as chips. Content is extracted live from the rendered page at open
// time, with the same hidden WKWebView pattern as the catalogue profiles
// and FavoritePreviewStore. Marks are parsed in Swift from each entry's
// own text and limited to a known vocabulary — a mark is only shown when
// FMHY itself lists it. The user's own libraries, when the register lists
// them, are highlighted on top and open their own profiles; every other
// site opens in the Browser tab. If the register cannot be read, the
// profile says so and offers the browser instead. Nothing is hardcoded,
// and nothing is stored — the register is read, never downloaded.

enum FMHYRegister {
    static let home = URL(string: "https://fmhy.net/video")!

    /// The FMHY Video bookmark (and its P-Stream Forks anchor on the same
    /// page) opens the register profile instead of a screenshot tile.
    static func isRegisterLink(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString), let host = FilmSiteSearch.host(url) else { return false }
        return host == "fmhy.net"
    }
}

struct FMHYEntry: Identifiable, Equatable {
    var id: String { url.absoluteString }
    let name: String
    let url: URL
    /// Danish display labels for FMHY's own marks, e.g. "4K", "Dual Audio",
    /// "Undertekster". Empty only when FMHY lists no known mark.
    let marks: [String]
    var host: String { FilmSiteSearch.host(url) ?? "" }
}

struct FMHYCategory: Identifiable, Equatable {
    var id: String { title }
    let title: String
    let entries: [FMHYEntry]
}

struct FMHYFavorite: Identifiable {
    var id: String { site.id }
    let site: LibrarySite
    let entry: FMHYEntry
}

@MainActor
final class FMHYRegisterStore: NSObject, ObservableObject, @preconcurrency WKNavigationDelegate {
    enum LoadState: Equatable { case idle, loading, loaded, failed }

    @Published private(set) var state: LoadState = .idle
    @Published private(set) var categories: [FMHYCategory] = []

    private var webView: WKWebView?
    private var pollTask: Task<Void, Never>?
    private var bestRaw: [RawCategory] = []

    /// The user's own libraries that also appear in the register, matched
    /// by the register's own site names — never by guessing domains (FMHY
    /// lists some of them under mirror domains). Returned in the user's
    /// own library order.
    var favorites: [FMHYFavorite] {
        var bySite: [String: FMHYEntry] = [:]
        for category in categories {
            for entry in category.entries {
                if let site = LibrarySite.catalogs.first(where: { $0.name.lowercased() == entry.name.lowercased() }),
                   bySite[site.id] == nil {
                    bySite[site.id] = entry
                }
            }
        }
        return LibrarySite.catalogs.compactMap { site in
            bySite[site.id].map { FMHYFavorite(site: site, entry: $0) }
        }
    }

    func loadIfNeeded() {
        guard state == .idle else { return }
        start()
    }

    func reload() {
        pollTask?.cancel()
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        bestRaw = []
        categories = []
        state = .idle
        start()
    }

    private func start() {
        state = .loading
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        view.navigationDelegate = self
        webView = view
        view.load(URLRequest(url: FMHYRegister.home, cachePolicy: .reloadIgnoringLocalCacheData))
        // A slow or broken page must never wedge the profile.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self, weak view] in
            guard let self, let view, self.webView === view, self.state == .loading else { return }
            self.finish()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            // FMHY is server-rendered, but hydration can lag the first
            // paint; poll briefly and keep the fullest register seen.
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(1000))
                guard !Task.isCancelled, self.webView === webView else { return }
                if let raw = await self.extract(from: webView) {
                    let count = raw.reduce(0) { $0 + $1.sites.count }
                    let best = self.bestRaw.reduce(0) { $0 + $1.sites.count }
                    if count > best { self.bestRaw = raw }
                    if count >= 60 { break }
                }
            }
            self.finish()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if webView === self.webView { finish() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === self.webView { finish() }
    }

    private func finish() {
        pollTask?.cancel()
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        let built = Self.build(bestRaw)
        categories = built
        state = built.isEmpty ? .failed : .loaded
    }

    // MARK: Extraction

    private struct RawSite: Decodable {
        let name: String
        let url: String
        let text: String
    }
    private struct RawCategory: Decodable {
        let title: String
        let sites: [RawSite]
    }

    private func extract(from webView: WKWebView) async -> [RawCategory]? {
        let value = try? await webView.callAsyncJavaScript(
            Self.extractScript, arguments: [:], in: nil, contentWorld: .page)
        guard let json = value as? String, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode([RawCategory].self, from: data)
    }

    /// Structure-based extraction of the register: headings name the
    /// categories; each top-level list item is one register entry whose
    /// first links are the site itself (plus any named mirrors) and whose
    /// text carries FMHY's marks. Links to community/status pages end the
    /// site's own links in an entry, and numbered mirror links are skipped.
    /// All validation and mark parsing happens in Swift, below.
    private static let extractScript = #"""
    (() => {
      const clean = s => (s || '').replace(/\s+/g, ' ').trim();
      const main = document.querySelector('.vp-doc') || document.querySelector('main') || document.body;
      const extraHosts = ['discord.gg', 'discord.com', 't.me', 'telegram.me',
                          'reddit.com', 'github.com', 'rentry.co', 'rar.to'];
      const skipNames = new Set(['mirrors', 'status', 'clones']);
      const categories = [];
      const seen = new Set();
      let current = null;
      const walker = document.createTreeWalker(main, NodeFilter.SHOW_ELEMENT);
      let node;
      while ((node = walker.nextNode())) {
        if (node.tagName === 'H2' || node.tagName === 'H3') {
          const t = clean(node.innerText).replace(/\s*#\s*$/, '');
          if (t) { current = { title: t, sites: [] }; categories.push(current); }
          continue;
        }
        if (node.tagName !== 'LI' || !current) continue;
        if (node.parentElement && node.parentElement.closest('li')) continue;
        const text = clean(node.innerText);
        for (const a of node.querySelectorAll('a')) {
          const href = a.href || '';
          if (!href.startsWith('http')) continue;
          let host = '';
          try { host = new URL(href).hostname; } catch (e) { continue; }
          if (host === 'fmhy.net' || host.endsWith('.fmhy.net')) continue;
          if (extraHosts.includes(host)) break;
          const name = clean(a.innerText || a.textContent);
          if (!name || name.length > 60) continue;
          if (/^\d+$/.test(name)) continue;
          if (skipNames.has(name.toLowerCase())) continue;
          if (seen.has(href)) continue;
          seen.add(href);
          current.sites.push({ name, url: href, text });
          if (current.sites.length >= 80) break;
        }
      }
      return JSON.stringify(categories.filter(c => c.sites.length > 0));
    })()
    """#

    // MARK: Building models (all validation happens here, in Swift)

    private static func build(_ raw: [RawCategory]) -> [FMHYCategory] {
        var result: [FMHYCategory] = []
        var seen = Set<String>()
        for rawCategory in raw {
            var entries: [FMHYEntry] = []
            for rawSite in rawCategory.sites {
                guard let url = URL(string: rawSite.url),
                      let host = FilmSiteSearch.host(url), host != "fmhy.net",
                      seen.insert(url.absoluteString).inserted else { continue }
                let name = rawSite.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard name.count >= 2, name.count <= 60 else { continue }
                // An entry only counts as a register site when FMHY lists
                // at least one known mark for it — prose links elsewhere on
                // the page never become sites, and no mark is invented.
                let marks = marks(in: rawSite.text)
                guard !marks.isEmpty else { continue }
                entries.append(FMHYEntry(name: name, url: url, marks: marks))
                if entries.count >= 60 { break }
            }
            let title = rawCategory.title.trimmingCharacters(in: .whitespaces)
            if !entries.isEmpty, !title.isEmpty {
                result.append(FMHYCategory(title: title, entries: entries))
            }
            if result.count >= 14 { break }
        }
        return result
    }

    /// FMHY writes an entry's marks after the first " - " separator, as a
    /// " / "-separated list. Only this known vocabulary is recognised, and
    /// the labels are FMHY's own terms in Danish dress.
    private static func marks(in text: String) -> [String] {
        guard let separator = text.range(of: " - ") else { return [] }
        let tail = String(text[separator.upperBound...]).lowercased()
        var found: [String] = []
        for quality in ["4k", "1080p", "720p", "480p"] {
            if tail.contains(quality) {
                found.append(quality == "4k" ? "4K" : quality)
                break
            }
        }
        if tail.contains("dual audio") { found.append("Dual Audio") }
        if tail.contains("external subs") { found.append("Undertekster") }
        if tail.contains("ad-toggle") { found.append("Reklame til/fra") }
        if tail.contains("popup + redirect free") || tail.contains("pop up + redirect free") {
            found.append("Ingen popups")
        }
        return found
    }
}

// MARK: - Register sheet

struct FMHYRegisterView: View {
    @ObservedObject var model: CastAppModel
    @StateObject private var store = FMHYRegisterStore()
    @State private var profileSite: LibrarySite?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Style.space) {
                    Text("FMHY's register over streaming-sites, hentet levende fra fmhy.net/video. Mærkerne er FMHY's egne: opløsning, lyd, undertekster og reklamer.")
                        .font(Style.body).foregroundStyle(Style.muted)
                    switch store.state {
                    case .idle, .loading:
                        HStack(spacing: Style.small) {
                            ProgressView()
                            Text("Henter FMHY…").font(Style.body).foregroundStyle(Style.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, Style.small)
                    case .failed:
                        VStack(alignment: .leading, spacing: Style.small) {
                            Text("Registeret kunne ikke hentes").font(Style.title)
                            Text("FMHY kræver JavaScript og forbindelse. Du kan åbne siden direkte i browseren i stedet.")
                                .font(Style.body).foregroundStyle(Style.muted)
                            HStack(spacing: Style.small) {
                                Button("Prøv igen") { store.reload() }
                                    .buttonStyle(.bordered)
                                Button("Åbn i browser") {
                                    model.open(BrowserLink(title: "FMHY Video", url: FMHYRegister.home.absoluteString))
                                    dismiss()
                                }
                                .buttonStyle(.borderedProminent)
                            }.controlSize(.large)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Style.space).filmSurface(radius: Style.radius)
                    case .loaded:
                        if !store.favorites.isEmpty {
                            favoritesSection
                        }
                        ForEach(store.categories) { category in
                            categorySection(category)
                        }
                    }
                }
                .padding(Style.space)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("FMHY Video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Luk") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Åbn i browser", systemImage: "safari") {
                        model.open(BrowserLink(title: "FMHY Video", url: FMHYRegister.home.absoluteString))
                        dismiss()
                    }
                }
            }
        }
        .sheet(item: $profileSite) { site in
            LibraryProfileView(site: site, model: model).filmPresentation()
        }
        .task { store.loadIfNeeded() }
    }

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Dine biblioteker").font(Style.title).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(Array(store.favorites.enumerated()), id: \.element.id) { index, favorite in
                    if index > 0 { Divider() }
                    Button { profileSite = favorite.site } label: {
                        FMHYEntryRow(entry: favorite.entry, isFavorite: true)
                    }.buttonStyle(.plain)
                }
            }
            .filmSurface(radius: Style.radius)
        }
    }

    private func categorySection(_ category: FMHYCategory) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(category.title).font(Style.title).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(Array(category.entries.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { Divider() }
                    Button { open(entry) } label: {
                        FMHYEntryRow(entry: entry,
                                     isFavorite: store.favorites.contains { $0.entry.id == entry.id })
                    }.buttonStyle(.plain)
                }
            }
            .filmSurface(radius: Style.radius)
        }
    }

    /// The user's own libraries open their own profile wherever they are
    /// tapped; every other register site opens in the Browser tab.
    private func open(_ entry: FMHYEntry) {
        if let favorite = store.favorites.first(where: { $0.entry.id == entry.id }) {
            profileSite = favorite.site
        } else {
            model.open(BrowserLink(title: entry.name, url: entry.url.absoluteString))
            dismiss()
        }
    }
}

struct FMHYEntryRow: View {
    let entry: FMHYEntry
    var isFavorite = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if isFavorite {
                    Image(systemName: "star.fill").font(.caption).foregroundStyle(Style.accent)
                }
                Text(entry.name).font(Style.body.weight(.semibold)).foregroundStyle(Style.ink).lineLimit(1)
                Spacer()
                Text(entry.host).font(Style.meta).foregroundStyle(Style.muted).lineLimit(1)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Style.muted)
            }
            if !entry.marks.isEmpty {
                HStack(spacing: 5) {
                    ForEach(entry.marks, id: \.self) { mark in
                        Text(mark).font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Style.accent.opacity(0.16), in: Capsule())
                            .foregroundStyle(Style.ink)
                    }
                }
            }
        }
        .padding(.horizontal, Style.space)
        .padding(.vertical, Style.small)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(entry.name + (entry.marks.isEmpty ? "" : ", " + entry.marks.joined(separator: ", ")))
    }
}

// MARK: - Overview register card (replaces the site-screenshot tile)

struct FMHYRegisterCard: View {
    let link: BrowserLink
    let openProfile: () -> Void
    let open: () -> Void
    let remove: () -> Void

    var body: some View {
        Button(action: openProfile) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.55, green: 0.30, blue: 0.95),
                                            Color(red: 0.55, green: 0.30, blue: 0.95).opacity(0.45)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text("F")
                        .font(.system(size: 44, weight: .black, design: .default))
                        .foregroundStyle(.white.opacity(0.92))
                }
                .frame(height: 112)
                .frame(maxWidth: .infinity)
                .clipped()
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Style.small) {
                    Text(link.title).font(Style.body.weight(.semibold)).lineLimit(1)
                    Text("FMHY · Se registeret")
                        .font(Style.meta).foregroundStyle(Style.muted).lineLimit(1)
                }
                .padding(.horizontal, Style.small)
                .padding(.vertical, Style.small)
            }
            .filmSurface(radius: Style.radius)
            .clipShape(RoundedRectangle(cornerRadius: Style.radius))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(link.title + ", register")
        .accessibilityHint("Åbner FMHY's register over streaming-sites")
        .contextMenu {
            Button("Åbn i browser", systemImage: "safari") { open() }
            Button("Fjern favoritside", systemImage: "trash", role: .destructive) { remove() }
        }
    }
}
