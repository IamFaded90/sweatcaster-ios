import SwiftUI
import Kingfisher
import CastBrowserFeature

@MainActor struct MusicView: View {
    private enum Section: String, CaseIterable {
        case home = "Oversigt", search = "Søg", library = "Mit bibliotek"
    }

    let onBack: () -> Void
    let api: LiveAPI?
    init(onBack: @escaping () -> Void, api: LiveAPI? = nil) { self.onBack = onBack; self.api = api }
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    // Only the playback controls and notice observe the frequently changing
    // playhead. The search field and shelves read the player only on a tap.
    private var player: MusicPlayer { .shared }
    @ObservedObject private var library = MusicLibrary.shared
    @State private var query = ""
    @State private var results: [MusicTrack] = []
    @State private var searched = false
    @State private var searching = false
    @State private var search: Task<Void, Never>?
    @State private var notice: String?
    @State private var section = Section.home
    @FocusState private var searchFocused: Bool
    @ScaledMetric(relativeTo: .body) private var coverWidth: CGFloat = 144
    @State private var shelfViewport: CGFloat = 390
    @State private var overviewControlsVisible = true
    @State private var showAllRecent = false
    @State private var showPlayer = false
    @State private var showMix = false
    @State private var showSongs = false
    @State private var showPlaylistName = false
    @State private var playlistName = ""
    @State private var deletingPlaylist: MusicLibrary.Playlist?
    @State private var deletingTrack: MusicTrack?

    var body: some View {
        NavigationStack {
            musicPages
                .foregroundStyle(palette.text)
                .background { MusicBackdrop() }
                .navigationTitle("Musik")
                .navigationBarTitleDisplayMode(.inline)
                .navigationBarBackButtonHidden(true)
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Tilbage", systemImage: "chevron.left", action: onBack)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu("Musikvalg", systemImage: "ellipsis") {
                            Button("Skab en sang", systemImage: "waveform") { showSongs = true }
                            Button("Dit mix · lokal AI", systemImage: "music.note.list") { showMix = true }
                            MusicDismissAction()
                            Button("Ny playliste", systemImage: "text.badge.plus") { showPlaylistName = true }
                            Menu("Sovetimer", systemImage: "moon.zzz") {
                                ForEach([15, 30, 45, 60], id: \.self) { minutes in
                                    Button("\(minutes) minutter") { player.setSleep(minutes: minutes) }
                                }
                                Button("Slå fra") { player.setSleep(minutes: nil) }
                            }
                        }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if section != .home { MusicPlaybackBar { showPlayer = true } }
                    else if !overviewControlsVisible { MusicPlaybackBar { showPlayer = true } }
                }
                .alert("Ny playliste", isPresented: $showPlaylistName) {
                    TextField("Navn", text: $playlistName)
                    Button("Opret") { library.createPlaylist(playlistName); playlistName = ""; section = .library }
                        .disabled(!(1...100).contains(playlistName.trimmingCharacters(in: .whitespacesAndNewlines).count))
                    Button("Annuller", role: .cancel) {}
                } message: { Text("Giv listen et navn på højst 100 tegn.") }
                .confirmationDialog("Slet playliste?", isPresented: Binding(
                    get: { deletingPlaylist != nil }, set: { if !$0 { deletingPlaylist = nil } }),
                    titleVisibility: .visible, presenting: deletingPlaylist) { list in
                    Button("Slet playliste", role: .destructive) { library.deletePlaylist(list.id) }
                } message: { list in
                    Text("»\(list.name)« fjernes fra biblioteket. Sangene og dine hentede filer bevares.")
                }
                .confirmationDialog("Slet fra iPhone?", isPresented: Binding(
                    get: { deletingTrack != nil }, set: { if !$0 { deletingTrack = nil } }),
                    titleVisibility: .visible, presenting: deletingTrack) { track in
                    Button("Slet fra iPhone", role: .destructive) { confirmTrackRemoval(track) }
                } message: { track in
                    Text(track.id.hasPrefix("faded-song-")
                         ? "»\(track.title)« slettes med lydfil, omslag, lokal remixreference og eventuelt lokalt sangforsøg. Sangen fjernes fra kø, seneste, favoritter og playlister. Andre versioner, PC-filer og eksporter bevares."
                         : "Kun offlinekopien af »\(track.title)« fjernes. Sangen bliver i favoritter og playlister, og kan hentes igen, hvis kilden stadig findes.")
                }
                .sheet(isPresented: $showPlayer) { MusicPlayingView() }
                .sheet(isPresented: $showMix) { MusicMixView() }
                .sheet(isPresented: $showSongs) { SongStudioView(api: api) }
                .onDisappear { search?.cancel(); searching = false }
        }.tint(MusicEdition.accent(palette))
            .navigationBarBackButtonHidden(true)
    }

    private var musicPages: some View {
        VStack(spacing: 0) {
            FadedMediaPicker("Vis i Musik", selection: $section, values: Section.allCases) { $0.rawValue }
                .frame(maxWidth: 720)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if section == .search { searchField }
                    switch section {
                    case .home: overview
                    case .search: searchContent
                    case .library: libraryContent
                    }
                    if let notice = library.notice { Text(notice).foregroundStyle(palette.secondary) }
                    MusicPlaybackNotice()
                }
                .padding(.horizontal, FadedSpacing.edge).padding(.top, 14).padding(.bottom, 20)
                .frame(maxWidth: 720)
                .onGeometryChange(for: CGFloat.self) { geometry in
                    geometry.size.width
                } action: { width in
                    shelfViewport = width
                }
                .frame(maxWidth: .infinity)
            }
            .id(section)
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 18) {
            MusicOverviewPlayer(width: shelfViewport - 2 * FadedSpacing.edge,
                                controlsVisible: $overviewControlsVisible) { showPlayer = true }
            MusicMixShelf(width: shelfWidth) { showMix = true }
            if !library.recent.isEmpty { recentTracks }
            musicAction("Sangstudie", icon: "music.note") { showSongs = true }
                .accessibilityHint("Skab en sang eller et remix")
            if !library.saved.favorites.isEmpty { trackShelf("Favoritter", tracks: library.saved.favorites) }
            if !library.saved.downloads.isEmpty { trackShelf("Hentet til offline", tracks: library.saved.downloads) }
            exploreShelf
        }
    }

    private var recentTracks: some View {
        let tracks = library.recent
        return VStack(alignment: .leading, spacing: 0) {
            shelfTitle("Spillet for nylig").padding(.bottom, 4)
            ForEach(Array(tracks.prefix(showAllRecent ? tracks.count : 3).enumerated()), id: \.element.id) { index, track in
                if index > 0 { Divider() }
                trackRow(track, compact: true) { player.play(tracks, at: index) }
            }
            if tracks.count > 3 {
                Button(showAllRecent ? "Vis færre" : "Vis alle \(tracks.count) sange") {
                    showAllRecent.toggle()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.cyan)
                .frame(minHeight: 44)
            }
        }
    }

    private func musicAction(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: icon).font(.body).accessibilityHidden(true)
                }
                Text(title).font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.secondary).accessibilityHidden(true)
            }
            .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 46)
            .fadedGlassSurface(radius: 23, interactive: true)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityElement(children: .combine)
    }

    private var searchField: some View {
        HStack(spacing: 4) {
            if query.isEmpty && !typeSize.isAccessibilitySize {
                Image(systemName: "magnifyingglass").accessibilityHidden(true).padding(.trailing, 6)
            }
            TextField("Søg i musik", text: Binding(get: { query }, set: editSearch),
                      prompt: Text("Søg i musik").foregroundStyle(palette.secondary))
                .submitLabel(.search)
                .textFieldStyle(.plain).foregroundStyle(palette.text)
                .frame(minHeight: 44)
                .focused($searchFocused)
                .onSubmit { performSearch() }
                .onAppear { if section == .search && query.isEmpty { searchFocused = true } }
            if !query.isEmpty {
                Button {
                    editSearch("")
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(palette.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("Ryd søgning")
                let empty = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button(action: performSearch) {
                    Image(systemName: "arrow.right").font(.headline.weight(.bold))
                        .frame(width: 44, height: 44)
                        .foregroundStyle(palette.onIris).background(palette.iris, in: Circle())
                }.accessibilityLabel("Søg i musik").disabled(empty).opacity(empty ? 0.6 : 1)
            }
        }
        .buttonStyle(.plain)
        .padding(.leading, 18).padding(.trailing, 3).padding(.vertical, 2)
        .fadedGlassSurface(radius: 24, tint: MusicEdition.surface(palette),
                           border: searchFocused ? MusicEdition.accent(palette) : palette.border)
    }

    private var searchContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            if searching {
                ProgressView("Finder musik…").frame(maxWidth: .infinity, minHeight: 52)
            } else if let notice {
                FadedDetailText(notice)
            }
            if !searched { exploreShelf }
            ForEach(results) { track in
                trackRow(track) { player.play(results, at: results.firstIndex(of: track) ?? 0) }
            }
        }
    }

    private func editSearch(_ text: String) {
        guard text != query else { return }
        query = text
        // Never leave a stale result or an older, slower lookup under a new query.
        guard searching || searched else { return }
        search?.cancel()
        search = nil
        results = []
        searched = false
        searching = false
        notice = nil
    }

    private func trackShelf(_ title: String, tracks: [MusicTrack]) -> some View {
        shelf(title) {
            ForEach(Array(tracks.prefix(16).enumerated()), id: \.element.id) { index, track in
                Button { player.play(tracks, at: index) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        artwork(track, size: shelfWidth)
                        Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(track.artist).font(.caption).foregroundStyle(palette.secondary).lineLimit(1)
                    }.frame(width: shelfWidth, alignment: .leading)
                }.buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Afspiller sangen")
            }
        }
    }

    private var exploreShelf: some View {
        VStack(alignment: .leading, spacing: 12) {
            shelfTitle("Gå på opdagelse")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                     count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 10) {
                genre("Dansk musik", icon: "sparkles", color: MusicEdition.mint)
                genre("Hip-hop", icon: "mic.fill", color: MusicEdition.lilac)
                genre("Pop", icon: "bolt.fill", color: MusicEdition.apricot)
                genre("House", icon: "waveform", color: MusicEdition.sky)
            }
        }
    }

    private func genre(_ title: String, icon: String, color: Color) -> some View {
        Button {
            query = title
            performSearch()
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: icon).font(.title2)
                    .foregroundStyle(palette.isDark ? color : palette.iris)
                    .accessibilityHidden(true)
                Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .foregroundStyle(palette.text)
            .background(LinearGradient(colors: [color.opacity(0.22), color.opacity(0.02)],
                                       startPoint: .topTrailing, endPoint: .bottomLeading),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .fadedGlassSurface(radius: 18, interactive: true)
        }.buttonStyle(.plain)
            .accessibilityHint("Søger efter musik i kataloget")
    }

    private var shelfWidth: CGFloat {
        guard typeSize <= .xLarge else { return min(220, coverWidth) }
        let available = shelfViewport - 2 * FadedSpacing.edge
        let columns: CGFloat = available >= 520 ? 4 : (available >= 320 ? 3 : 2)
        return max(84, (available - 12 * (columns - 1)) / columns)
    }

    private func shelf<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            shelfTitle(title)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12, content: content)
                    .scrollTargetLayout()
            }.scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
        }
    }

    private func shelfTitle(_ title: String) -> some View {
        Text(title).font(.title3.bold())
            .accessibilityAddTraits(.isHeader)
    }

}

@MainActor private struct MusicDismissAction: View {
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        if player.showsMiniPlayer {
            Button("Stop og luk afspilleren", systemImage: "xmark") { player.dismissMiniPlayer() }
        }
    }
}

/// Keep artwork tied to its source. A failed link collapses to the label.
struct MusicLinkedCover: View {
    let url: URL?
    let side: CGFloat
    @State private var failed: URL?
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        if let url, url != failed {
            KFImage(url)
                .onFailure { _ in Task { @MainActor in failed = url } }
                .resizable().scaledToFill()
                .frame(width: side, height: side)
                .background(palette.card)
                .clipShape(.rect(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(palette.border) }
                .accessibilityHidden(true)
        }
    }
}

@MainActor private struct MusicMixShelf: View {
    let width: CGFloat
    let edit: () -> Void
    @ObservedObject private var library = MusicLibrary.shared
    @ObservedObject private var radio = MusicRadioSession.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        let saved = library.saved
        let draft = radio.draft.tracks
        let hasMusic = !draft.isEmpty || !saved.playlists.isEmpty || !saved.favorites.isEmpty
            || !saved.downloads.isEmpty || !library.recent.isEmpty
        VStack(alignment: .leading, spacing: 6) {
            if hasMusic {
                Button(action: edit) {
                    HStack(spacing: 7) {
                        Text("Dit mix").font(.title3.bold())
                        Image(systemName: "chevron.right").font(.footnote.bold())
                            .foregroundStyle(palette.secondary)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHint("Lav eller justér dit mix på iPhone")
                .padding(.top, -10)
                .padding(.bottom, -6)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 8) {
                        if !draft.isEmpty {
                            tile("Mixforslag", tracks: draft, action: edit)
                                .accessibilityHint("Åbn forslaget i Dit mix")
                        }
                        ForEach(saved.playlists) { list in
                            tile(list.name, tracks: list.tracks) {
                                MusicPlayer.shared.play(list.tracks, playlistID: list.id)
                            }.disabled(list.tracks.isEmpty)
                        }
                        if !saved.favorites.isEmpty {
                            tile("Favoritter", tracks: saved.favorites) { MusicPlayer.shared.play(saved.favorites) }
                        }
                        if !library.recent.isEmpty {
                            tile("Seneste sange", tracks: library.recent) { MusicPlayer.shared.play(library.recent) }
                        }
                        if !saved.downloads.isEmpty {
                            tile("Hentet", tracks: saved.downloads) { MusicPlayer.shared.play(saved.downloads) }
                        }
                    }.scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
                .padding(.horizontal, -FadedSpacing.edge)
                .contentMargins(.horizontal, FadedSpacing.edge, for: .scrollContent)
            } else {
                Button("Dit mix", systemImage: "waveform", action: edit)
                    .frame(minHeight: 44)
                    .accessibilityHint("Lav eller justér dit mix på iPhone")
            }
        }
    }

    private func tile(_ title: String, tracks: [MusicTrack], action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                MusicLinkedCover(url: tracks.first(where: { $0.artwork != nil })?.artwork, side: width)
                Text(title).font(.footnote.weight(.medium))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    .multilineTextAlignment(.leading)
            }
            .frame(width: width, alignment: .leading)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(tracks.count == 1 ? "1 sang" : "\(tracks.count) sange")
    }
}

@MainActor private struct MusicOverviewPlayer: View {
    let width: CGFloat
    @Binding var controlsVisible: Bool
    let open: () -> Void
    @State private var missingCover: URL?
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if player.showsMiniPlayer, let track = player.current {
            let stacked = typeSize > .xLarge || width < 310
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 18))
            let side = max(80, min(260, width * (stacked ? 0.62 : 0.55)))
            layout {
                if let artwork = track.artwork, artwork != missingCover {
                    Button(action: open) {
                        KFImage(artwork)
                            .onFailure { _ in
                                Task { @MainActor in
                                    if player.current?.artwork == artwork { missingCover = artwork }
                                }
                            }
                            .resizable().scaledToFill()
                            .frame(width: side, height: side)
                            .background(palette.card)
                            .clipShape(.rect(cornerRadius: 8))
                            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(palette.border) }
                            .shadow(color: .black.opacity(0.28), radius: 12, y: 7)
                    }
                    .accessibilityLabel("Åbn afspiller og kø for " + track.title)
                    .contextMenu { MusicDismissAction() }
                }
                VStack(alignment: .leading, spacing: 12) {
                    Button(action: open) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(track.title).font(.title.bold())
                                .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                            Text(track.artist).font(.subheadline)
                                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            if player.loading {
                                Text(player.loadingStatus).font(.caption).foregroundStyle(palette.secondary)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .multilineTextAlignment(.leading)
                        .contentShape(Rectangle())
                    }
                    .accessibilityValue(playbackStatus)
                    .accessibilityHint("Åbner afspilleren og køen")
                    controls
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.text)
            .background {
                if let url = track.artwork, url != missingCover, !reduceTransparency,
                   contrast == .standard, palette.theme == .faded {
                    GeometryReader { proxy in
                        KFImage(url).resizable().scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped().blur(radius: 34).opacity(0.32)
                    }.allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .onChange(of: track.artwork) { _, _ in missingCover = nil }
        }
    }

    private var playbackStatus: String {
        if player.loading { return player.loadingStatus }
        let state = player.playing ? "Spiller nu" : (player.canPause ? "Venter på lyd" : "På pause")
        guard player.duration.isFinite, player.duration > 0 else { return state }
        return state + ", " + MusicEdition.time(player.position) + " af " + MusicEdition.time(player.duration)
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button { player.toggle() } label: {
                Image(systemName: player.canPause ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(FadedBrand.actionText)
                    .frame(width: 48, height: 48)
                    .background(LinearGradient(colors: [Color(red: 0.77, green: 1, blue: 1),
                                                        Color(red: 0.29, green: 0.83, blue: 0.98)],
                                               startPoint: .top, endPoint: .bottom), in: Circle())
            }
            .accessibilityLabel(player.canPause ? "Pause" : "Afspil")
            .disabled(player.loading && !player.canPause)
            Menu {
                Button("Åbn afspiller og kø", systemImage: "music.note.list", action: open)
                Button("Forrige sang", systemImage: "backward.end.fill") { player.previous() }
                Button("Næste sang", systemImage: "forward.end.fill") { player.next() }
                MusicDismissAction()
            } label: {
                Image(systemName: "ellipsis").font(.body.bold())
                    .frame(width: 44, height: 44)
                    .fadedGlassSurface(radius: 22, interactive: true)
            }.accessibilityLabel("Afspilningsvalg")
        }
        .onScrollVisibilityChange(threshold: 0.01) { visible in controlsVisible = visible }
    }
}

@MainActor private struct MusicPlaybackNotice: View {
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        if let notice = player.notice { Text(notice).foregroundStyle(palette.secondary) }
    }
}

@MainActor private struct MusicPlaybackBar: View {
    let open: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if player.showsMiniPlayer, let track = player.current {
            HStack(spacing: 4) {
                Button(action: open) {
                    HStack {
                        if !typeSize.isAccessibilitySize {
                            MusicLinkedCover(url: track.artwork, side: 42)
                        }
                        VStack(alignment: .leading) {
                            Text(track.title).lineLimit(1).font(.subheadline.bold())
                            Text(player.loading ? player.loadingStatus : track.artist)
                                .lineLimit(1).font(.caption).foregroundStyle(palette.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(minHeight: 44)
                }.buttonStyle(.plain).accessibilityLabel("Åbn musikafspilleren · " + track.title)
                Button { player.toggle() } label: {
                    Image(systemName: player.canPause ? "pause.fill" : "play.fill")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(player.canPause ? "Pause" : "Afspil")
                .disabled(player.loading && !player.canPause)
                Button { player.next() } label: {
                    Image(systemName: "forward.end.fill")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("Næste sang")
            }.buttonStyle(.plain)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .foregroundStyle(palette.text)
                .fadedGlassSurface(radius: 18, tint: MusicEdition.surface(palette))
                .overlay(alignment: .bottom) {
                    if player.duration.isFinite, player.duration > 0, player.position.isFinite {
                        ProgressView(value: max(0, min(player.position, player.duration)), total: player.duration)
                            .tint(palette.cyan)
                            .padding(.horizontal, 14).padding(.bottom, 3)
                            .accessibilityHidden(true)
                            .allowsHitTesting(false)
                    }
                }
                .modifier(MusicMiniPlayerDismissal { player.dismissMiniPlayer() })
                .padding(.horizontal, 12).padding(.bottom, 6)
        }
    }
}

extension MusicView {
    private var libraryContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            if library.saved.favorites.isEmpty && library.saved.downloads.isEmpty && library.saved.playlists.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Dit bibliotek er tomt endnu").font(.headline)
                    Text("Find musik under Søg, eller opret din første playliste. Sange, du gemmer som favorit eller henter til offline, vises her.")
                        .font(.footnote).foregroundStyle(palette.secondary)
                    Button("Søg i musik", systemImage: "magnifyingglass") { section = .search }
                        .frame(minHeight: 44)
                    Button("Opret playliste", systemImage: "text.badge.plus") { showPlaylistName = true }
                        .frame(minHeight: 44)
                }.padding(14).fadedGlassSurface(radius: 16, tint: MusicEdition.surface(palette))
            }
            DisclosureGroup("Favoritter · \(library.saved.favorites.count)") {
                ForEach(library.saved.favorites) { track in
                    trackRow(track) { player.play(library.saved.favorites, at: library.saved.favorites.firstIndex(of: track) ?? 0) }
                }
                if library.saved.favorites.isEmpty {
                    Text("Vælg Gem favorit i en sangs menu for at finde den her.").font(.footnote)
                }
            }.padding(14).fadedGlassSurface(radius: 16, tint: MusicEdition.surface(palette))
            DisclosureGroup("Hentet · \(library.saved.downloads.count)") {
                ForEach(library.saved.downloads) { track in
                    trackRow(track) { player.play(library.saved.downloads, at: library.saved.downloads.firstIndex(of: track) ?? 0) }
                }
                if library.saved.downloads.isEmpty { Text("Hent en sang fra dens menu for at lytte offline.").font(.footnote) }
            }.padding(14).fadedGlassSurface(radius: 16, tint: MusicEdition.surface(palette))
            ForEach(library.saved.playlists) { playlist in
                DisclosureGroup(playlist.name + " · \(playlist.tracks.count)") {
                    Button("Afspil playliste", systemImage: "play.fill") { player.play(playlist.tracks, playlistID: playlist.id) }
                        .disabled(playlist.tracks.isEmpty).frame(minHeight: 44)
                    ForEach(playlist.tracks) { track in
                        HStack {
                            trackRow(track) { player.play(playlist.tracks, at: playlist.tracks.firstIndex(of: track) ?? 0, playlistID: playlist.id) }
                            Button("Fjern fra playliste", systemImage: "minus.circle") { library.remove(track, from: playlist.id) }
                                .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                        }
                    }
                    Button("Slet playliste", systemImage: "trash", role: .destructive) { deletingPlaylist = playlist }.frame(minHeight: 44)
                }.padding(14).fadedGlassSurface(radius: 16, tint: MusicEdition.surface(palette))
            }
            Button("Opret playliste", systemImage: "text.badge.plus") { showPlaylistName = true }.frame(minHeight: 44)
        }
    }

    private func trackRow(_ track: MusicTrack, compact: Bool = false, play: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Button(action: play) {
                HStack(spacing: 10) {
                    artwork(track, size: compact ? 40 : 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title).font(.subheadline.weight(.semibold))
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        Text(track.artist).font(.caption).foregroundStyle(palette.secondary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        if !compact && !track.durationLabel.isEmpty { Text(track.durationLabel).font(.caption.monospacedDigit()) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .multilineTextAlignment(.leading)
                .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("Afspiller sangen")
            if library.downloading.contains(track.id) { ProgressView() }
            Menu {
                Button("Afspil", systemImage: "play.fill", action: play)
                Button("Føj til kø", systemImage: "text.line.last.and.arrowtriangle.forward") { player.enqueue(track) }
                Button(library.saved.favorites.contains(where: { $0.id == track.id }) ? "Fjern favorit" : "Gem favorit",
                       systemImage: "heart") { library.toggleFavorite(track) }
                Menu("Føj til playliste", systemImage: "text.badge.plus") {
                    ForEach(library.saved.playlists) { list in Button(list.name) { library.add(track, to: list.id) } }
                    if library.saved.playlists.isEmpty { Button("Opret først en playliste") { showPlaylistName = true } }
                }
                if library.downloading.contains(track.id) {
                    Button("Stop hentning", systemImage: "stop.circle", role: .destructive) { library.cancelDownload(track) }
                } else if library.localURL(track) != nil {
                    Button(track.id.hasPrefix("faded-song-") ? "Slet sang fra iPhone" : "Slet offlinekopi",
                           systemImage: "trash", role: .destructive) { deletingTrack = track }
                } else {
                    Button("Hent til offline", systemImage: "arrow.down.circle") { library.startDownload(track) }
                }
            } label: {
                Image(systemName: "ellipsis").font(.body.bold())
                    .foregroundStyle(palette.text).frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }.accessibilityLabel("Sangvalg for " + track.title)
        }
        .padding(compact ? 0 : 10)
        .background {
            if !compact { Color.clear.fadedGlassSurface(radius: 14, tint: MusicEdition.surface(palette)) }
        }
    }

    private func confirmTrackRemoval(_ track: MusicTrack) {
        guard !library.downloading.contains(track.id) else { return }
        if track.id.hasPrefix("faded-song-") {
            let phone = PhoneSongStudio.shared
            guard !phone.busy, !phone.referenceBusy, !SongStudioSession.shared.busy else {
                library.notice = "Sangstudiet arbejder stadig. Vent eller stop opgaven, før du sletter sangen."
                return
            }
            if let job = phone.songs.first(where: { SongLibrary.trackID($0.id) == track.id }) {
                if !phone.remove(job) { library.notice = "Kunne ikke slette hele sangen. Prøv igen i Sangstudie." }
                return
            }
        }
        library.deleteDownload(track)
    }

    private func artwork(_ track: MusicTrack, size: CGFloat = 44) -> some View {
        MusicLinkedCover(url: track.artwork, side: size)
    }

    private func performSearch() {
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        search?.cancel()
        searchFocused = false
        searching = true
        searched = true
        results = []
        notice = nil
        section = .search
        search = Task {
            defer { if !Task.isCancelled { searching = false } }
            do {
                let tracks = try await MusicCatalog.search(input)
                try Task.checkCancellation()
                results = tracks
                if tracks.isEmpty { notice = "Ingen sange fundet. Prøv kunstnerens navn eller en anden titel." }
            } catch is CancellationError { return }
            catch { if !Task.isCancelled { notice = error.localizedDescription } }
        }
    }
}

struct MusicCover: View {
    let url: URL?
    var symbol = "music.note"

    var body: some View {
        GeometryReader { geometry in
            KFImage(url)
                .placeholder { placeholder }
                .resizable().scaledToFill()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .background { placeholder }
                .clipped()
        }
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(.secondary)
    }
}

enum MusicEdition {
    static func time(_ value: Double) -> String {
        guard value.isFinite, value >= 0, value < Double(Int.max) else { return "0:00" }
        return "\(Int(value) / 60):" + String(format: "%02d", Int(value) % 60)
    }

    static let ink = Color(red: 24 / 255, green: 41 / 255, blue: 48 / 255)
    static let apricot = Color(red: 248 / 255, green: 177 / 255, blue: 132 / 255)
    static let mint = Color(red: 158 / 255, green: 228 / 255, blue: 201 / 255)
    static let lilac = Color(red: 201 / 255, green: 186 / 255, blue: 245 / 255)
    static let sky = Color(red: 162 / 255, green: 210 / 255, blue: 243 / 255)

    static func accent(_ palette: FadedPalette) -> Color {
        palette.iris
    }

    static func surface(_ palette: FadedPalette) -> Color {
        palette.card
    }

    static func paper(_ palette: FadedPalette) -> Color {
        switch palette.theme {
        case .day: Color(red: 246 / 255, green: 239 / 255, blue: 224 / 255)
        case .faded: FadedBrand.canvas
        case .oled: .black
        }
    }
}

struct MusicBackdrop: View {
    @Environment(\.fadedPalette) private var palette
    @Environment(\.fadedLookPreset) private var lookPreset
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            MusicEdition.paper(palette)
            if palette.theme == .faded, let lookPreset {
                lookPreset.background(in: palette)
            }
            if palette.theme != .oled && contrast == .standard {
                FadedBlueWallpaper()
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}
