import SwiftUI
import UIKit
import GoogleCast
import WebKit

// Presentation only: media discovery, authentication and HLS proxying stay in CastAppModel.
struct HomeScreen: View {
    @ObservedObject var model: CastAppModel
    var openFilmAdvisor: (() -> Void)? = nil
    var openFilmLibrary: (() -> Void)? = nil
    var filmShelf: (@MainActor () -> AnyView)? = nil
    var look = FilmLook()
    @State private var showAddFavorite = false
    @State private var showVidora = false
    @State private var filmQuery = ""
    @FocusState private var filmSearchFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("castbrowser.filmSearchSite") private var searchSite = "https://cinejoy.pk/"
    @AppStorage("castbrowser.recentFilmSearches") private var recentSearchesData = ""
    @StateObject private var cinejoyStore = LibraryProfileStore(site: .cinejoy)
    @State private var profileSite: LibrarySite?
    @State private var showFMHYRegister = false
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 250 : 146), spacing: Style.space)]
    }

    var body: some View {
        Group {
            ScrollView {
                VStack(alignment: .leading, spacing: Style.space) {
                    playback
                    filmSearch
                    if let openFilmLibrary {
                        VStack(alignment: .leading, spacing: 0) {
                            Button(action: openFilmLibrary) {
                                HStack {
                                    Text("Min liste").font(Style.title)
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.footnote)
                                }
                                .frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityLabel("Min se-liste")
                            if let filmShelf {
                                filmShelf().transformEnvironment(\.filmPosterVisible) { visible in
                                    visible = visible && !showAddFavorite && !showVidora &&
                                        profileSite == nil && !showFMHYRegister
                                }
                            }
                        }
                    }
                    history
                    LibraryProfileContent(store: cinejoyStore, model: model, site: .cinejoy)
                    filmShortcuts
                    ConnectionCard(model: model, compact: true)

                    HStack {
                        Text("Favoritsider").font(Style.title).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button { showAddFavorite = true } label: {
                            Image(systemName: "plus").frame(width: 44, height: 44).filmSurface(radius: 22)
                        }.accessibilityLabel("Tilføj favoritside")
                    }
                    if model.bookmarks.isEmpty {
                        EmptyCard(icon: "star", title: "Dine favoritter starter her",
                                  message: "Tryk på plus for at gemme en hjemmeside.")
                    } else {
                        LazyVGrid(columns: columns, spacing: Style.space) {
                            ForEach(model.bookmarks) { link in
                                if FMHYRegister.isRegisterLink(link.url) {
                                    FMHYRegisterCard(link: link,
                                                     openProfile: { showFMHYRegister = true },
                                                     open: { model.open(link) },
                                                     remove: { model.removeBookmark(link) })
                                } else if let site = LibrarySite.matching(link.url) {
                                    LibraryBrandCard(link: link, site: site,
                                                     posters: site.id == LibrarySite.cinejoy.id ? cinejoyStore.posterPreview : [],
                                                     openProfile: { profileSite = site },
                                                     open: { model.open(link) },
                                                     remove: { model.removeBookmark(link) })
                                } else {
                                    FavoriteTile(link: link, open: { model.open(link) },
                                                 remove: { model.removeBookmark(link) })
                                }
                            }
                        }
                    }

                    Button { model.selectedTab = .browser } label: {
                        Label("Åbn browser", systemImage: "safari")
                            .frame(maxWidth: .infinity).padding(.vertical, Style.small)
                    }.buttonStyle(.borderedProminent).controlSize(.large)

                }
                .padding(Style.space)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .sheet(isPresented: $showAddFavorite) { AddFavoriteSheet(model: model).filmPresentation() }
            .sheet(isPresented: $showVidora) {
                VidoraOpenSheet { model.open(BrowserLink(title: "Afspiller", url: $0.absoluteString)) }
                    .filmPresentation()
            }
            .sheet(item: $profileSite) { site in
                LibraryProfileView(site: site, model: model).filmPresentation()
            }
            .sheet(isPresented: $showFMHYRegister) {
                FMHYRegisterView(model: model).filmPresentation()
            }
        }
    }

    private var resumeItem: (item: RecentCast, position: Double)? {
        guard !model.hasActiveMedia, !model.canRetryCast, !model.needsStatusCheck, model.castFeedback == nil else { return nil }
        return model.lastResumableCast
    }

    @ViewBuilder private var history: some View {
        let active = model.activeFilm
        let featured = resumeItem?.item.id
        let remaining = model.recentCasts.filter { $0.id != featured && $0.video != active }
        let resumable = remaining.filter { model.savedCastPosition(for: $0.video) != nil }
        if model.recentCasts.isEmpty {
            // Tom historik får samme EmptyCard-mønster som favoritterne
            // nedenfor i stedet for et tavst tomrum mellem hylderne.
            EmptyCard(icon: "clock.arrow.circlepath", title: "Din historik starter her",
                      message: "Film, du ser eller caster, vises her, så du kan fortsætte, hvor du slap.")
        }
        historyShelf("Se videre", items: resumable)
        historyShelf("Senest på TV", items: remaining.filter { model.savedCastPosition(for: $0.video) == nil })
    }

    @ViewBuilder private func historyShelf(_ title: String, items: [RecentCast]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(Style.title).accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 8) {
                        ForEach(items) { item in
                            let position = model.savedCastPosition(for: item.video)
                            let receiver = model.resumeReceiver
                            RecentCastTile(item: item, position: position, connected: receiver != nil,
                                           startOver: position == nil ? nil : { model.clearResume(for: item.video) }) {
                                model.castRecent(item, position: position, receiver: receiver)
                            }
                            .disabled(model.castFeedback != nil || model.canRetryCast || model.needsStatusCheck)
                        }
                    }
                    .padding(.horizontal, Style.space)
                }.padding(.horizontal, -Style.space)
            }
        }
    }

    @ViewBuilder private var playback: some View {
        if model.hasActiveMedia {
            if let video = model.activeFilm {
                let receiver = model.resumeReceiver
                let playing = model.isPlaying
                FilmPlaybackSpotlight(video: video, position: model.playbackPosition,
                                      duration: model.playbackDuration,
                                      caption: model.isPlaying ? "Spiller på TV" : "Fortsæt på TV",
                                      symbol: model.isPlaying ? "pause.fill" : "play.fill",
                                      actionTitle: model.isPlaying ? "Pause på TV" : "Fortsæt på TV",
                                      openRemote: { model.selectedTab = .remote },
                                      openLibrary: openFilmLibrary,
                                      action: {
                                          guard let receiver, model.resumeReceiver == receiver,
                                                model.activeFilm == video, model.isPlaying == playing else { return }
                                          model.togglePlayback()
                                      })
            } else {
                Button { model.selectedTab = .remote } label: {
                    HStack {
                        Image(systemName: "tv").accessibilityHidden(true)
                        VStack(alignment: .leading) {
                            Text("Åbn fjernbetjening").font(.headline)
                            Text(model.playbackMessage).font(.subheadline).foregroundStyle(Style.muted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }
                    .padding(Style.space).filmSurface()
                }.buttonStyle(.plain)
            }
        } else if let last = resumeItem {
            let receiver = model.resumeReceiver
            let destination = receiver == nil ? "Sidst set" : (model.deviceName ?? "TV")
            FilmPlaybackSpotlight(video: last.item.video, position: last.position,
                                  duration: last.item.video.duration, caption: destination + " · " + last.position.clockString,
                                  symbol: receiver == nil ? "tv" : "play.fill",
                                  actionTitle: receiver == nil ? "Vælg TV" : "Fortsæt på TV",
                                  openRemote: nil, openLibrary: openFilmLibrary) {
                model.castRecent(last.item, position: last.position, receiver: receiver)
            }
        } else if look.normal && !model.canRetryCast && model.castFeedback == nil {
            FilmEvening()
        }
    }

    private var filmShortcuts: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                if let openFilmAdvisor {
                    FilmShortcut(title: "Film-AI", icon: "sparkle", action: openFilmAdvisor)
                    Divider().frame(height: 27)
                }
                FilmShortcut(title: "Åbn filmlink", icon: "play.circle") { showVidora = true }
            }
            VStack(spacing: 2) {
                if let openFilmAdvisor {
                    FilmShortcut(title: "Film-AI", icon: "sparkle", compact: false, action: openFilmAdvisor)
                    Divider()
                }
                FilmShortcut(title: "Åbn filmlink", icon: "play.circle", compact: false) { showVidora = true }
            }
        }
    }

    private var filmSearch: some View {
        VStack(alignment: .leading, spacing: 4) {
            filmSearchField
            // Plan 11 (Film #7): seneste søgninger som chips under feltet;
            // et tryk søger med det samme igen.
            if !recentFilmSearches.isEmpty, filmSearchFocused || filmQuery.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        ForEach(recentFilmSearches, id: \.self) { term in
                            Button(term) { filmQuery = term; runFilmSearch(term) }
                                .buttonStyle(.bordered).controlSize(.large)
                        }
                    }.padding(.horizontal, Style.space)
                }.padding(.horizontal, -Style.space)
                .accessibilityLabel("Seneste søgninger")
            }
            if let site = selectedSearchSite {
                if filmSearchFocused || !filmQuery.isEmpty {
                    Menu {
                        ForEach(model.filmLaunch.availableSites) { link in
                            Button { searchSite = link.url } label: {
                                Label(link.title, systemImage: link.url == site.url ? "checkmark" : "globe")
                            }
                        }
                    } label: {
                        Label("Søg hos " + site.title, systemImage: "globe")
                            .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                    }
                    .accessibilityLabel("Vælg søgeside")
                    .accessibilityValue(site.title)
                }
            } else {
                Button("Tilføj en søgeside", systemImage: "plus.circle") { showAddFavorite = true }
                    .foregroundStyle(Style.accent).frame(minHeight: 44)
            }
        }
    }

    private var filmSearchField: some View {
        let empty = filmQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let shape = RoundedRectangle(cornerRadius: 25, style: .continuous)
        return HStack(spacing: 4) {
            if !typeSize.isAccessibilitySize && filmQuery.isEmpty {
                Image(systemName: "magnifyingglass").foregroundStyle(Style.muted)
                    .accessibilityHidden(true).padding(.trailing, 4)
            }
            TextField("Find en film eller serie", text: $filmQuery,
                      prompt: Text("Find en film eller serie").foregroundStyle(Style.muted))
                .textFieldStyle(.plain).foregroundStyle(Style.ink)
                .focused($filmSearchFocused)
                .submitLabel(.search).onSubmit(searchFilm)
            if !filmQuery.isEmpty {
                Button {
                    filmQuery = ""
                    filmSearchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Style.muted)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("Ryd filmsøgning")
            }
            if !empty {
                Button(action: searchFilm) {
                    Image(systemName: "arrow.right").font(.headline.weight(.bold))
                        .frame(width: 44, height: 44).foregroundStyle(Style.ink).contentShape(Circle())
                }.accessibilityLabel("Søg efter film eller serie")
            }
        }
        .buttonStyle(.plain)
        .padding(.leading, 18).padding(.trailing, 6).padding(.vertical, 2)
        .frame(minHeight: 46)
        .filmSurface(radius: 25)
        .overlay {
            shape.strokeBorder(Style.accent.opacity(filmSearchFocused ? 1 : 0.35), lineWidth: filmSearchFocused ? 2 : 1)
                .allowsHitTesting(false)
        }
    }

    private func searchFilm() { runFilmSearch(filmQuery) }

    private func runFilmSearch(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        filmSearchFocused = false
        if let reference = VidoraReference(input: text) {
            model.open(BrowserLink(title: "Afspiller", url: reference.playerURL.absoluteString))
        } else if selectedSearchSite == nil {
            showAddFavorite = true
        } else {
            rememberFilmSearch(text)
            model.filmLaunch.begin(.init(title: text))
        }
    }

    /// Plan 11 (Film #7): de seneste søgninger, gemt lokalt som JSON —
    /// nyeste først, højst otte, uden dubletter.
    private var recentFilmSearches: [String] {
        (try? JSONDecoder().decode([String].self, from: Data(recentSearchesData.utf8))) ?? []
    }

    private func rememberFilmSearch(_ text: String) {
        var values = recentFilmSearches.filter { $0.caseInsensitiveCompare(text) != .orderedSame }
        values.insert(text, at: 0)
        if let data = try? JSONEncoder().encode(Array(values.prefix(8))) {
            recentSearchesData = String(decoding: data, as: UTF8.self)
        }
    }

    private var selectedSearchSite: BrowserLink? {
        let sites = model.filmLaunch.availableSites
        let selected = FilmSiteSearch.preferredSite(in: sites.map(\.url), saved: searchSite)
        return sites.first { $0.url == selected }
    }
}

private extension CastAppModel {
    // LOAD requests can still point at an earlier film. Only the receiver can
    // confirm which candidate, if any, belongs to the current session.
    var activeFilm: VideoCandidate? {
        guard canControlConfirmedPlayback,
              let media = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient?.mediaStatus,
              media.adBreakStatus == nil,
              let tags = media.mediaInformation?.customData as? [String: String],
              let token = tags["fadedaiAttempt"], let id = UUID(uuidString: token),
              let video = videoConfirmed(by: id),
              video.title == media.mediaInformation?.metadata?.string(forKey: kGCKMetadataKeyTitle)
        else { return nil }
        return video
    }
}

extension VideoCandidate {
    var verifiedPosterURL: URL? {
        guard let raw = poster, let url = URL(string: raw),
              url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              let host = url.host?.lowercased(), !host.isEmpty,
              [pageURL, self.url].contains(where: { source in
                  guard let origin = URL(string: source) else { return false }
                  return origin.scheme?.lowercased() == "https"
                      && origin.host?.lowercased() == host && (origin.port ?? 443) == (url.port ?? 443)
              }) else { return nil }
        return url
    }
}

/// Local illustration for the empty stage. Verified posters take precedence.
private struct FilmEvening: View {
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque

    // The host's scene sheet is optional when CastBrowser runs independently.
    private static let cinema: UIImage? = {
        guard let url = Bundle.main.url(forResource: "muse-scenes", withExtension: "png", subdirectory: "Mascots"),
              let source = UIImage(contentsOfFile: url.path)?.cgImage,
              source.width == 1536, source.height == 1024,
              let tile = source.cropping(to: CGRect(x: 1027, y: 3, width: 506, height: 250)) else { return nil }
        return UIImage(cgImage: tile, scale: 2, orientation: .up)
    }()

    var body: some View {
        HStack(spacing: 0) {
            Text("Så er det\nhygge.")
                .font(.system(.title, design: .rounded, weight: .heavy))
                .foregroundStyle(Color(red: 1, green: 0.94, blue: 0.83))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(18)
            Spacer(minLength: 0)
            if !type.isAccessibilitySize {
                Color.clear.frame(width: 92, height: 150)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 135)
        .background {
            Style.midnight
            if contrast == .standard && !opaque && !type.isAccessibilitySize, let cinema = Self.cinema {
                GeometryReader { geo in
                    Image(uiImage: cinema).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .trailing)
                        .clipped()
                        .overlay {
                            LinearGradient(stops: [
                                .init(color: Style.midnight.opacity(0.94), location: 0),
                                .init(color: Style.midnight.opacity(0.71), location: 0.43),
                                .init(color: .clear, location: 0.78)
                            ], startPoint: .leading, endPoint: .trailing)
                        }
                }
                .accessibilityHidden(true)
            } else if !type.isAccessibilitySize {
                Image(systemName: "film").font(.largeTitle).foregroundStyle(Style.sunset)
                    .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 22)
                    .accessibilityHidden(true)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// Keep the layout compact for missing or untrusted artwork. Use only a
/// poster from the existing film origin, never an external discovery service.
private struct FilmPlaybackSpotlight: View {
    let video: VideoCandidate
    let position: Double
    let duration: Double
    let caption: String
    let symbol: String
    let actionTitle: String
    let openRemote: (() -> Void)?
    let openLibrary: (() -> Void)?
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    private var hasPosition: Bool { position.isFinite && position >= 0 && position < 1_000_000_000 }
    private var hasDuration: Bool { hasPosition && duration.isFinite && duration > position && duration < 1_000_000_000 }

    var body: some View {
        if let url = video.verifiedPosterURL, !typeSize.isAccessibilitySize, contrast == .standard {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    controls
                        .foregroundStyle(.white)
                        .padding(.horizontal, Style.space + 4)
                        .padding(.bottom, 12)
                        .frame(maxWidth: .infinity, minHeight: 292, alignment: .bottomLeading)
                        .background {
                            GeometryReader { proxy in
                                image.resizable().scaledToFill()
                                    .frame(width: proxy.size.width, height: proxy.size.height)
                                    .clipped()
                                    .overlay {
                                        LinearGradient(colors: [.clear, .black.opacity(0.06), .black.opacity(0.82), .black.opacity(0.86)],
                                                       startPoint: .top, endPoint: .bottom)
                                    }
                                    .mask {
                                        LinearGradient(stops: [.init(color: .black, location: 0),
                                                               .init(color: .black, location: 0.96),
                                                               .init(color: .clear, location: 1)],
                                                       startPoint: .top, endPoint: .bottom)
                                    }
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, -Style.space)
                        .padding(.top, -Style.space)
                } else { compactControls }
            }
        } else { compactControls }
    }

    private var compactControls: some View {
        controls.padding(Style.space).filmSurface()
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: openRemote ?? action) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(video.title).font(.system(.largeTitle, design: .default, weight: .medium))
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    Text(metadata).font(.subheadline).monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityHint(openRemote == nil ? actionTitle : "Åbn fjernbetjening")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 22) { actions }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 4) { actions }
            }
        }
        .buttonStyle(.plain)
    }

    private var metadata: String {
        if hasDuration { return "\(caption) · \(Int(ceil((duration - position) / 60))) min. tilbage" }
        if openRemote != nil && hasPosition && position > 0 { return caption + " · " + position.clockString }
        return caption
    }

    @ViewBuilder private var actions: some View {
        Button(action: action) {
            Label(actionTitle, systemImage: symbol).padding(.horizontal, 18)
                .frame(minWidth: 140, minHeight: 44)
        }.buttonStyle(FilmPrimaryButton())
        if let openLibrary {
            Button(action: openLibrary) {
                Label("Min liste", systemImage: "list.bullet").frame(minHeight: 44)
            }
        }
    }
}

private struct FilmPrimaryButton: ButtonStyle {
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let tone = Style.accent.color(in: scheme)
        let end = scheme == .dark ? Color(red: 0.30, green: 0.76, blue: 0.94) : tone
        configuration.label.font(.headline)
            .foregroundStyle(Style.actionInk)
            .background(LinearGradient(colors: [tone, end], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 11))
            .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.35)) }
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}

struct FavoriteTile: View {
    let link: BrowserLink
    let open: () -> Void
    let remove: () -> Void
    @ObservedObject private var previews = FavoritePreviewStore.shared

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if let preview = previews.images[link.url] {
                        Image(uiImage: preview)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ZStack {
                            Rectangle().fill(Style.canvas)
                            Image(systemName: "globe")
                                .font(.system(size: 30))
                                .foregroundStyle(Style.accent)
                        }
                    }
                }
                .frame(height: 112)
                .frame(maxWidth: .infinity)
                .clipped()
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Style.small) {
                    Text(link.title).font(Style.body.weight(.semibold)).lineLimit(1)
                    Text(URL(string: link.url)?.host ?? "Hjemmeside")
                        .font(Style.meta).foregroundStyle(Style.muted).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Style.space)
            }
            .filmSurface(radius: Style.radius)
            .clipShape(RoundedRectangle(cornerRadius: Style.radius))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Åbn " + link.title)
        .onAppear { previews.request(link.url) }
        .contextMenu {
            Button(action: open) { Label("Åbn", systemImage: "safari") }
            Button(role: .destructive, action: remove) { Label("Fjern favorit", systemImage: "star.slash") }
        }
    }
}

private struct RecentCastTile: View {
    let item: RecentCast
    let position: Double?
    let connected: Bool
    /// Plan 11 (Film #21): "Start forfra" pr. titel — kun sat, når der
    /// findes en gemt position at nulstille.
    var startOver: (() -> Void)? = nil
    let castAgain: () -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        Button(action: castAgain) {
            VStack(alignment: .leading, spacing: 5) {
                ZStack(alignment: .bottomLeading) {
                    FilmSurface(radius: 12)
                        .overlay {
                            Image(systemName: "play.tv").font(.title2).foregroundStyle(Style.muted)
                            if let url = item.video.verifiedPosterURL {
                                AsyncImage(url: url) { phase in
                                    if let image = phase.image { image.resizable().scaledToFill() }
                                }
                            }
                        }
                    if let position, item.video.duration.isFinite, item.video.duration > position {
                        ProgressView(value: position, total: item.video.duration)
                            .padding(6).background(.black.opacity(0.55)).tint(.cyan)
                    }
                }
                .frame(height: 94)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .shadow(color: .black.opacity(0.22), radius: 7, y: 3)
                .accessibilityHidden(true)
                Text(item.video.title).font(.subheadline.weight(.semibold))
                    .lineLimit(size.isAccessibilitySize ? nil : 2)
                Text(position?.clockString ?? item.castAt.formatted(date: .abbreviated, time: .shortened))
                    .font(Style.meta).foregroundStyle(Style.muted)
            }
            .frame(width: size.isAccessibilitySize ? 245 : 170)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(item.video.title))
        .accessibilityValue(Text(position?.clockString ?? item.castAt.formatted(date: .abbreviated, time: .shortened)))
        .accessibilityHint(!connected ? "Vælg TV" : (position == nil ? "Afspil på TV" : "Fortsæt på TV"))
        .contextMenu {
            if let startOver {
                Button("Start forfra", systemImage: "arrow.counterclockwise", action: startOver)
            }
        }
    }
}

struct ConnectionCard: View {
    @ObservedObject var model: CastAppModel
    var compact = false

    var body: some View {
        Button {
            let context = GCKCastContext.sharedInstance()
            context.discoveryManager.startDiscovery()
            context.presentCastDialog()
        } label: {
            HStack(spacing: Style.space) {
                Image(systemName: model.hasActiveMedia ? "play.tv.fill" : (model.hasSession ? "tv.fill" : "tv"))
                    .font(.system(size: compact ? 20 : 24))
                    .frame(width: compact ? 36 : 48, height: compact ? 36 : 48)
                    .foregroundStyle(model.hasSession ? Style.accent : Style.muted)
                    .background(Style.accent.opacity(model.hasSession ? 0.12 : 0.04), in: RoundedRectangle(cornerRadius: 16))
                VStack(alignment: .leading, spacing: Style.small) {
                    Text(model.connectionTitle).font(Style.body.weight(.semibold))
                    if !compact || model.hasSession {
                        Text(model.deviceName ?? "Tryk for at vælge din Chromecast")
                            .font(Style.meta).foregroundStyle(Style.muted).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Style.muted)
            }
            .padding(.horizontal, Style.space).padding(.vertical, compact ? Style.small : Style.space)
            .filmSurface(radius: compact ? 26 : Style.radius)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.connectionTitle + ". " + (model.deviceName ?? "Vælg enhed"))
    }
}

struct CastDeliveryChoice: View {
    @ObservedObject var model: CastAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: Style.small) {
            Label("Næste afspilning", systemImage: "tv").font(Style.body.weight(.semibold))
            Picker("Afspilning på Chromecast", selection: $model.castDelivery) {
                Text("Auto").tag(CastDelivery.automatic)
                Text("Direkte").tag(CastDelivery.direct)
                Text("Via iPhone").tag(CastDelivery.phone)
            }.pickerStyle(.segmented)
            Text(model.castDelivery.explanation).font(Style.meta).foregroundStyle(Style.muted)
        }
        .padding(Style.space).filmSurface(radius: Style.radius)
    }
}

struct CastLockCard: View {
    @ObservedObject var model: CastAppModel
    @AppStorage("faded.bg.film") private var enabled = true
    var body: some View {
        VStack(alignment: .leading, spacing: Style.small) {
            Label("Baggrund på TV", systemImage: "moon.fill").font(.headline)
            Divider()
            Label(model.screenOffMessage, systemImage: model.directCastConfirmed ? "checkmark.circle.fill" : "info.circle")
                .font(.subheadline.weight(.medium))
                .padding(.vertical, 4)
            if let receipt = model.relayReceipt {
                Label(receipt, systemImage: "clock.arrow.circlepath").font(Style.meta).foregroundStyle(Style.muted)
            }
            if model.hasActiveMedia || model.canRetryCast {
                Button { model.refreshRemote() } label: {
                    Label("Tjek afspilning", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(FilmPrimaryButton())
            }
            Toggle("Tillad ekstra tid via iPhone", isOn: $enabled)
                .font(.subheadline).disabled(model.transferID != nil)
            if model.isCurrentPhoneRelay, enabled || model.transferID != nil {
                if let percent = model.transferPercent {
                    ProgressView(value: Double(percent), total: 100) {
                        Text("Sendt til TV · \(percent) %").font(Style.meta)
                    }
                }
                if let id = model.transferID {
                    Button("Stop baggrundstilstand", systemImage: "stop.circle") {
                        FadedBackgroundWork.finish(.film, id: id, success: false)
                    }.buttonStyle(.bordered)
                } else if let percent = model.transferPercent, percent < 100,
                          FadedBackgroundWork.restriction(for: .film) == nil {
                    Button("Start baggrundstilstand", systemImage: "lock.iphone") { model.startRelayBackground() }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(!model.isPlaying || !model.canControlConfirmedPlayback)
                    Text("Start mens filmen spiller. iOS kan afbryde overførslen, især ved en lang pause.")
                        .font(Style.meta).foregroundStyle(Style.muted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Style.space).filmSurface(radius: Style.radius)
    }
}

struct VideosScreen: View {
    @ObservedObject var model: CastAppModel

    @ViewBuilder private var queueSection: some View {
        if !model.queue.isEmpty {
            VStack(alignment: .leading, spacing: Style.small) {
                Text("Kø").font(Style.title)
                ForEach(Array(model.queue.enumerated()), id: \.element.id) { index, video in
                    HStack(spacing: Style.small) {
                        Text(video.title).font(Style.body).lineLimit(1)
                        Spacer(minLength: 0)
                        Button { model.removeFromQueue(at: IndexSet(integer: index)) } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Style.muted)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel("Fjern " + video.title + " fra køen")
                    }
                }
                Button { model.castNextQueued() } label: {
                    Label("Spil næste fra køen", systemImage: "play.fill")
                        .frame(maxWidth: .infinity).padding(.vertical, Style.small)
                }.buttonStyle(.borderedProminent).controlSize(.large)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Style.space).filmSurface(radius: Style.radius)
        }
    }

    var body: some View {
        Group {
            ScrollView {
                VStack(alignment: .leading, spacing: Style.space) {
                    Text("Klar til dit TV").font(Style.title)
                    CastDeliveryChoice(model: model)
                    Text("Kun videoer med registreret lyd. Dubletter er samlet.")
                        .font(Style.body).foregroundStyle(Style.muted)
                    queueSection
                    if model.displayVideos.isEmpty {
                        EmptyCard(icon: "play.rectangle", title: "Start videoen i browseren",
                                  message: "Når video og lyd er fundet, vises filmen her.")
                        Button { model.selectedTab = .browser } label: {
                            Label("Åbn browser", systemImage: "safari")
                                .frame(maxWidth: .infinity).padding(.vertical, Style.small)
                        }.buttonStyle(.borderedProminent).controlSize(.large)
                    } else {
                        ForEach(model.displayVideos) { video in VideoCard(video: video, model: model) }
                    }
                }.padding(Style.space)
            }
        }
    }
}

struct VideoCard: View {
    let video: VideoCandidate
    @ObservedObject var model: CastAppModel

    private var active: Bool { model.hasActiveMedia && model.nowPlayingTitle == video.title }

    var body: some View {
        VStack(spacing: 0) {
            MediaArtwork(poster: video.poster)
                .frame(height: 176).clipped()
                .overlay(alignment: .topLeading) {
                    if active {
                        Label("På dit TV", systemImage: "play.tv.fill")
                            .font(Style.meta.weight(.semibold)).padding(Style.small)
                            .background(.regularMaterial, in: Capsule()).padding(Style.space)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if video.duration > 0 {
                        Text(video.duration.clockString).font(Style.meta.monospacedDigit())
                            .padding(Style.small).background(.black.opacity(0.75), in: Capsule())
                            .foregroundStyle(.white).padding(Style.space)
                    }
                }
            VStack(alignment: .leading, spacing: Style.space) {
                Text(video.title).font(Style.title).lineLimit(2)
                HStack(spacing: Style.small) {
                    Label("Med lyd", systemImage: "speaker.wave.2")
                    Spacer()
                    Text(URL(string: video.pageURL)?.host ?? video.pageTitle).lineLimit(1)
                }.font(Style.meta).foregroundStyle(Style.muted)
                Button {
                    if active { model.selectedTab = .remote } else { model.cast(video) }
                } label: {
                    Label(active ? "Åbn fjernbetjening" : "Cast til TV",
                          systemImage: active ? "slider.horizontal.3" : "tv")
                        .font(Style.body.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, Style.small)
                }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!video.isDirect)
            }.padding(Style.space)
        }
        .filmSurface(radius: Style.radius)
        .clipShape(RoundedRectangle(cornerRadius: Style.radius))
        .overlay(RoundedRectangle(cornerRadius: Style.radius).strokeBorder(Style.accent.opacity(active ? 1 : 0.10), lineWidth: active ? 2 : 1))
        .contextMenu {
            Button { model.addToQueue(video) } label: {
                Label("Tilføj til kø", systemImage: "text.badge.plus")
            }
        }
    }
}

struct RemoteScreen: View {
    @ObservedObject var model: CastAppModel
    @State private var filmPrompt: CastFilmCompanionPrompt?
    @State private var isLocked = false
    @State private var showUnlockHint = false

    var body: some View {
        Group {
            ScrollView {
                VStack(spacing: Style.space) {
                    if model.hasActiveMedia {
                        RemoteArtworkCard(model: model)
                        RemoteTransport(model: model)
                            .disabled(isLocked)
                            .opacity(isLocked ? 0.55 : 1)
                    } else {
                        ConnectionCard(model: model)
                    }
                    HStack {
                        Spacer(minLength: 0)
                        if isLocked {
                            Button { showUnlockHint = true } label: {
                                Label("Låst", systemImage: "lock.fill").frame(minHeight: 44)
                            }
                            .buttonStyle(.bordered)
                            .onLongPressGesture { isLocked = false }
                            .accessibilityLabel("Betjening låst")
                            .accessibilityHint("Hold knappen nede for at låse op")
                        } else {
                            Button { isLocked = true } label: {
                                Label("Lås betjening", systemImage: "lock.open.fill").frame(minHeight: 44)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("Lås betjening")
                        }
                    }
                    if model.castFeedback != nil || model.canRetryCast {
                        VStack(alignment: .leading, spacing: Style.small) {
                            HStack(spacing: Style.space) {
                                if model.castFeedback != nil { ProgressView() }
                                Text(model.playbackMessage).font(Style.body)
                            }
                            if model.canRetryCast {
                                Button(model.retryPlaybackTitle, systemImage: model.needsStatusCheck ? "arrow.clockwise" : "play.circle") { model.retryCast() }
                                    .buttonStyle(.borderedProminent).controlSize(.large)
                                if let video = model.retryTarget?.video, let url = URL(string: video.pageURL),
                                   CastMediaRoute.referringPage(url) != nil {
                                    Button("Åbn filmsiden igen", systemImage: "safari") {
                                        model.open(.init(title: video.title, url: video.pageURL))
                                    }.buttonStyle(.bordered).frame(minHeight: 44)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(Style.space)
                        .filmSurface(radius: Style.radius)
                    }
                    CastLockCard(model: model)
                    if model.hasSession {
                        HStack(spacing: Style.space) {
                            Button { model.stopPlayback() } label: { Label("Stop casting", systemImage: "stop.fill") }
                            Spacer(minLength: 0)
                            Button("Afbryd TV", role: .destructive) { model.endSession() }
                        }.frame(minHeight: 44)
                    }
                    if !model.hasActiveMedia, !model.canRetryCast, !model.needsStatusCheck, model.castFeedback == nil,
                       let last = model.lastResumableCast {
                        VStack(alignment: .leading, spacing: Style.small) {
                            Text(last.item.video.title).font(Style.body.weight(.semibold))
                            let receiver = model.resumeReceiver
                            Text("Gemt ved " + last.position.clockString).font(.subheadline.monospacedDigit())
                            Button(receiver == nil ? "Vælg TV" : "Fortsæt på TV", systemImage: receiver == nil ? "tv" : "play.circle") {
                                model.castRecent(last.item, position: last.position, receiver: receiver)
                            }.buttonStyle(.borderedProminent).controlSize(.large).disabled(isLocked)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(Style.space)
                        .filmSurface(radius: Style.radius)
                    }
                    CastDeliveryChoice(model: model)
                    filmCompanionActions
                    RemoteVolume(model: model)
                        .disabled(isLocked)
                        .opacity(isLocked ? 0.55 : 1)
                    if model.pcSwitchTarget != nil {
                        Button { Task { await model.switchPlaybackToPC() } } label: {
                            Label(model.pcSwitchID == nil ? "Skift til PC ved samme tidspunkt" : "Tjekker filmen på PC…", systemImage: "desktopcomputer")
                        }.buttonStyle(.bordered).controlSize(.large).disabled(model.pcSwitchID != nil)
                        if model.pcSwitchFailedForCurrentFilm {
                            Text("PC’en kunne ikke klargøre filmen. Du kan fortsætte via iPhone og prøve igen.")
                                .font(Style.meta).foregroundStyle(Style.muted)
                        }
                    }
                    if !model.availableTextTracks.isEmpty || !model.availableAudioTracks.isEmpty {
                        Menu {
                            if !model.availableTextTracks.isEmpty {
                                Section("Undertekster") {
                                    Button { model.selectTextTrack(id: nil) } label: {
                                        if model.activeTextTrackID == nil {
                                            Label("Fra", systemImage: "checkmark")
                                        } else {
                                            Text("Fra")
                                        }
                                    }
                                    ForEach(model.availableTextTracks, id: \.identifier) { track in
                                        Button { model.selectTextTrack(id: track.identifier) } label: {
                                            if model.activeTextTrackID == track.identifier {
                                                Label(model.trackLabel(track), systemImage: "checkmark")
                                            } else {
                                                Text(model.trackLabel(track))
                                            }
                                        }
                                    }
                                }
                            }
                            if !model.availableAudioTracks.isEmpty {
                                Section("Lyd") {
                                    ForEach(model.availableAudioTracks, id: \.identifier) { track in
                                        Button { model.selectAudioTrack(id: track.identifier) } label: {
                                            if model.activeAudioTrackID == track.identifier {
                                                Label(model.trackLabel(track), systemImage: "checkmark")
                                            } else {
                                                Text(model.trackLabel(track))
                                            }
                                        }
                                    }
                                }
                            }
                        } label: {
                            Label("Lyd og undertekster", systemImage: "captions.bubble")
                                .frame(maxWidth: .infinity).padding(.vertical, Style.small)
                        }.buttonStyle(.bordered).controlSize(.large)
                    } else if model.hasSubtitleTracks {
                        Button { model.toggleSubtitles() } label: {
                            Label("Slå undertekster til / fra", systemImage: "captions.bubble")
                                .frame(maxWidth: .infinity).padding(.vertical, Style.small)
                        }.buttonStyle(.bordered).controlSize(.large)
                    }
                    if !model.hasSession {
                        Text("Din iPhone og Chromecast skal være på samme Wi-Fi.")
                            .font(Style.meta).foregroundStyle(Style.muted).multilineTextAlignment(.center)
                    }
                }.padding(Style.space).frame(maxWidth: 720).frame(maxWidth: .infinity)
            }
            .sheet(item: $filmPrompt) { prompt in
                if let help = model.phoneFilmPrompt, prompt == .cast || prompt == .actor ||
                    (prompt == .scene && model.filmAnalysis == nil) {
                    help(prompt).filmPresentation()
                } else {
                    FilmCompanionView(model: model, initialPrompt: prompt).filmPresentation()
                }
            }
            .alert("Betjening låst", isPresented: $showUnlockHint) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("Hold knappen nede for at låse op")
            }
        }
    }

    private var filmCompanionActions: some View {
        VStack(alignment: .leading, spacing: Style.small) {
            if model.hasActiveMedia {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Style.small) { filmQuickPrompts }
                    VStack(alignment: .leading, spacing: Style.small) { filmQuickPrompts }
                }
            }
            Button { filmPrompt = .question } label: {
                Label(CastFilmCompanionPrompt.question.title, systemImage: CastFilmCompanionPrompt.question.icon)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
            }.buttonStyle(.bordered).controlSize(.regular)
        }
    }

    @ViewBuilder private var filmQuickPrompts: some View {
        let prompts: [CastFilmCompanionPrompt] = model.phoneFilmPrompt == nil ? [.scene] : [.cast, .actor, .scene]
        ForEach(prompts) { prompt in
            Button { filmPrompt = prompt } label: {
                Label(prompt.title, systemImage: prompt.icon)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityHint(prompt == .actor ? "Vælg en person fra rollelisten, eller skriv et navn." : "")
        }
    }
}

struct RemoteArtworkCard: View {
    @ObservedObject var model: CastAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let url = model.activeFilm?.verifiedPosterURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        Color.clear.aspectRatio(1.95, contentMode: .fit)
                            .overlay { image.resizable().scaledToFill() }
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Style.muted.opacity(0.35)) }
                            .padding(.horizontal, -7)
                            .padding(.bottom, 6)
                            .accessibilityHidden(true)
                    }
                }
            }
            Text(model.nowPlayingTitle).font(.title.bold()).lineLimit(3)
            Button {
                let context = GCKCastContext.sharedInstance()
                context.discoveryManager.startDiscovery()
                context.presentCastDialog()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "tv")
                    Text(model.deviceName ?? "Chromecast")
                    if let route = model.playbackRouteTitle { Text("· " + route) }
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Style.accent)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Vælg Chromecast")
        }
    }
}

struct RemoteTransport: View {
    @ObservedObject var model: CastAppModel
    @State private var scrubbing = false
    @State private var draftPosition: Double = 0

    private var effectivePosition: Double { scrubbing ? draftPosition : model.playbackPosition }
    private var remaining: Double { max(0, model.playbackDuration - effectivePosition) }
    private var endTimeText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.dateFormat = "HH:mm"
        return "Slutter kl. " + formatter.string(from: Date().addingTimeInterval(remaining))
    }

    var body: some View {
        VStack(spacing: 4) {
            VStack(spacing: 0) {
                Slider(value: Binding(
                    get: { scrubbing ? draftPosition : min(model.playbackPosition, max(model.playbackDuration, 1)) },
                    set: {
                        draftPosition = $0
                        if !scrubbing { model.seek(to: $0) }
                    }
                ), in: 0...max(model.playbackDuration, 1), onEditingChanged: { editing in
                    if editing { draftPosition = model.playbackPosition; scrubbing = true }
                    else { scrubbing = false; model.seek(to: draftPosition) }
                })
                .disabled(!model.canControlConfirmedPlayback || model.playbackDuration <= 0)
                .accessibilityLabel("Afspilningsposition")
                HStack {
                    Text((scrubbing ? draftPosition : model.playbackPosition).clockString)
                    Spacer()
                    Text(model.playbackDuration.clockString)
                }.font(Style.meta.monospacedDigit()).foregroundStyle(Style.muted)
                if model.playbackDuration > 0 {
                    HStack {
                        Text("-" + remaining.clockString)
                        Spacer()
                        Text(endTimeText)
                    }.font(Style.meta.monospacedDigit()).foregroundStyle(Style.muted)
                }
            }
            HStack(spacing: Style.space) {
                Button { model.seek(to: max(0, model.playbackPosition - 10)) } label: {
                    Image(systemName: "gobackward.10").font(.system(size: 28)).frame(width: 56, height: 56)
                }.accessibilityLabel("10 sekunder tilbage")
                Button { model.togglePlayback() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 26)).frame(width: 62, height: 62)
                        .filmSurface(radius: 31, glass: true)
                }.accessibilityLabel(model.isPlaying ? "Pause" : "Afspil")
                Button {
                    let next = model.playbackPosition + 10
                    model.seek(to: model.playbackDuration > 0 ? min(next, model.playbackDuration) : next)
                } label: {
                    Image(systemName: "goforward.10").font(.system(size: 28)).frame(width: 56, height: 56)
                }.accessibilityLabel("10 sekunder frem")
            }.buttonStyle(.plain).disabled(!model.canControlConfirmedPlayback).foregroundStyle(Color.primary)
        }
    }
}

struct RemoteVolume: View {
    @ObservedObject var model: CastAppModel
    var body: some View {
        VStack(alignment: .leading, spacing: Style.small) {
            HStack {
                Text("TV-lyd").font(Style.body.weight(.semibold))
                Spacer()
                Text(model.receiverMuted ? "Lydløs" : "\(Int(model.receiverVolume * 100)) %")
                    .font(Style.meta.monospacedDigit()).foregroundStyle(Style.muted)
            }
            HStack(spacing: Style.small) {
                Button { model.toggleMute() } label: {
                    Image(systemName: model.receiverMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(model.receiverMuted ? "Slå TV-lyd til" : "Slå TV-lyd fra")
                Slider(value: Binding(get: { model.receiverVolume }, set: { model.setVolume($0) }), in: 0...1)
                    .accessibilityLabel("TV-lydstyrke")
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(Style.muted).accessibilityHidden(true)
            }.disabled(!model.hasSession)
        }
        .padding(Style.space)
        .filmSurface(radius: Style.radius)
    }
}

struct MediaArtwork: View {
    let poster: String?
    var body: some View {
        ZStack {
            Rectangle().fill(Style.accent.opacity(0.10))
            Image(systemName: "play.rectangle")
                .font(.system(size: 40, weight: .light)).foregroundStyle(Style.accent)
            if let poster, let url = URL(string: poster) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                }
            }
        }
    }
}

struct EmptyCard: View {
    let icon: String
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: Style.space) {
            Image(systemName: icon).font(.system(size: 32)).foregroundStyle(Style.accent)
            Text(title).font(Style.title)
            Text(message).font(Style.body).foregroundStyle(Style.muted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(Style.space)
        .filmSurface(radius: Style.radius)
    }
}

struct LinkListSheet: View {
    let title: String
    let links: [BrowserLink]
    let onOpen: (BrowserLink) -> Void
    let onDelete: (BrowserLink) -> Void
    var allowsDelete = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if links.isEmpty { Text("Her er endnu ingen gemte sider.").foregroundStyle(Style.muted) }
                ForEach(links) { link in
                    Button { onOpen(link); dismiss() } label: {
                        VStack(alignment: .leading, spacing: Style.small) {
                            Text(link.title).font(Style.body.weight(.semibold))
                            Text(URL(string: link.url)?.host ?? link.url)
                                .font(Style.meta).foregroundStyle(Style.muted).lineLimit(1)
                        }.padding(.vertical, Style.small)
                    }
                    .listRowBackground(Rectangle().fill(Style.card))
                    .swipeActions {
                        if allowsDelete {
                            Button(role: .destructive) { onDelete(link) } label: { Label("Fjern", systemImage: "trash") }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Færdig") { dismiss() } } }
        }.presentationDetents([.medium, .large])
    }
}

struct AddFavoriteSheet: View {
    @ObservedObject var model: CastAppModel
    @State private var title = ""
    @State private var address = ""
    @State private var invalidAddress = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Favoritside") {
                    TextField("Navn", text: $title)
                    TextField("Webadresse", text: $address)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                }.listRowBackground(Rectangle().fill(Style.card))
                if invalidAddress { Text("Indtast en gyldig webadresse, fx example.com.").foregroundStyle(Style.accent) }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Ny favorit").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Annuller") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Gem") {
                        if model.saveFavorite(title: title, address: address) { dismiss() }
                        else { invalidAddress = true }
                    }.disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }.presentationDetents([.medium, .large])
    }
}
