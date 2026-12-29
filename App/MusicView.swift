import SwiftUI
import UniformTypeIdentifiers
import Kingfisher
import CastBrowserFeature

@MainActor struct MusicView: View {
    @State private var playlistExport: URL?
    @AppStorage("faded.music.fade.seconds") private var fadeSeconds = 0
    @State private var importMusic = false
    @State private var unknownAudio: URL?
    private enum Section: String, CaseIterable {
        case home = "Oversigt", search = "Søg", library = "Mit bibliotek"
    }

    let onBack: () -> Void
    let api: LiveAPI?
    init(onBack: @escaping () -> Void, api: LiveAPI? = nil, startInLibrary: Bool = false) {
        self.onBack = onBack; self.api = api
        _section = State(initialValue: startInLibrary ? .library : .home)
        self.startInLibrary = startInLibrary
    }
    private let startInLibrary: Bool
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
    @State private var previousSections: [Section] = []
    private func openSection(_ destination: Section) {
        guard destination != section else { return }
        if previousSections.count >= 30 { previousSections.removeFirst() }
        previousSections.append(section)
        section = destination
    }
    @FocusState private var searchFocused: Bool
    @ScaledMetric(relativeTo: .body) private var coverWidth: CGFloat = 144
    @State private var shelfViewport: CGFloat = 390
    @State private var overviewControlsVisible = true
    @State private var showAllRecent = false
    @Namespace private var albumZoom
    @Namespace private var playerZoom
    @State private var playerSource: URL?
    @State private var showPlayer = false
    @State private var showMix = false
    @State private var showSongs = false
    // Widgettens "Ny sang" sætter denne nøgle via spacesShortcut-casen i Home.
    @AppStorage("fadedai.songStudio.request") private var songStudioRequest = ""
    @State private var showStems = false
    @ScaledMetric(relativeTo: .caption) private var shortcutMinimum: CGFloat = 112
    @State private var showPlaylistName = false
    @State private var playlistName = ""
    @State private var deletingPlaylist: MusicLibrary.Playlist?
    @State private var deletingTrack: MusicTrack?
    // Plan 11 (K1): kunstner- og albumsider som navigation fra Musik.
    @State private var artistRoute: MusicArtistRoute?
    @State private var albumRoute: MusicAlbumRoute?
    // Plan 11 (M12): treff i eget bibliotek ved siden af katalogresultater.
    @State private var localResults: [MusicTrack] = []

    var body: some View {
        NavigationStack {
            musicPages
                .navigationDestination(item: $artistRoute) { route in
                    MusicArtistPage(route: route)
                }
                .navigationDestination(item: $albumRoute) { route in
                    MusicAlbumPage(route: route)
                        .modifier(MediaCardZoom(source: route.tileID, namespace: albumZoom))
                }
                .foregroundStyle(palette.text)
                .background { MusicBackdrop() }
                .navigationTitle("Musik")
                .navigationBarTitleDisplayMode(palette.theme == .faded ? .large : .inline)
                .navigationBarBackButtonHidden(true)
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Tilbage", systemImage: "chevron.left") {
                            searchFocused = false
                            if let previous = previousSections.popLast() { section = previous }
                            else if section != .home && !startInLibrary { section = .home }
                            else { onBack() }
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu("Musikvalg", systemImage: palette.theme == .faded ? "gearshape" : "ellipsis") {
                            Button("Skab en sang", systemImage: "waveform") { showSongs = true }
                            Button("Dit mix · lokal AI", systemImage: "music.note.list") { showMix = true }
                            MusicDismissAction()
                            Button("Ny playliste", systemImage: "text.badge.plus") { showPlaylistName = true }
                            Picker("Krydsfade · lokale sange", selection: $fadeSeconds) {
                                Text("Fra").tag(0)
                                ForEach([3, 6, 12], id: \.self) { seconds in Text("\(seconds) sek.").tag(seconds) }
                            }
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
                    // Plan 11 (M3): Musik-siden bruger nu den SAMME
                    // mini-afspiller som docken (MusicMiniPlayer) i stedet
                    // for sin egen MusicPlaybackBar-implementation.
                    if section != .home { MusicMiniPlayer { showPlayer = true } }
                    else if !overviewControlsVisible { MusicMiniPlayer { showPlayer = true } }
                }
                .alert("Ny playliste", isPresented: $showPlaylistName) {
                    TextField("Navn", text: $playlistName)
                    Button("Opret") { library.createPlaylist(playlistName); playlistName = ""; openSection(.library) }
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
                         : "Offlinekopien af »\(track.title)« slettes, og sangen fjernes fra kø, seneste, favoritter og playlister. Den kan hentes igen, hvis kilden stadig findes.")
                }
                .sheet(isPresented: $showPlayer, onDismiss: { playerSource = nil }) {
                    MusicPlayingView()
                        .modifier(MediaCardZoom(source: playerSource, namespace: playerZoom))
                }
                .sheet(isPresented: $showMix) { MusicMixView() }
                .sheet(isPresented: $showSongs) { SongStudioView(api: api) }
                .onChange(of: songStudioRequest) { _, value in
                    guard !value.isEmpty else { return }
                    songStudioRequest = ""
                    showSongs = true
                }
                .sheet(isPresented: $showStems) { MusicWorkbenchView(onPhone: SongStudioSession.shared.onPhone) }
                .onDisappear { search?.cancel(); searching = false }
        }.tint(MusicEdition.accent(palette))
            .navigationBarBackButtonHidden(true)
    }

    private var musicPages: some View {
        VStack(spacing: 0) {
            if palette.theme == .faded && section == .home {
                HStack {
                    Text("Bibliotek og dit eget mix").font(.subheadline).foregroundStyle(palette.secondary)
                    Spacer()
                    Button("Søg", systemImage: "magnifyingglass") { openSection(.search) }
                        .font(.subheadline.bold()).frame(minHeight: 44)
                }.padding(.horizontal, FadedSpacing.edge).frame(maxWidth: 720)
            } else {
                FadedMediaPicker("Vis i Musik", selection: Binding(get: { section }, set: openSection), values: Section.allCases) { $0.rawValue }
                    .frame(maxWidth: 720)
            }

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
                .padding(.horizontal, FadedSpacing.edge)
                .padding(.top, palette.theme == .faded && section == .home ? 2 : 14).padding(.bottom, 20)
                .frame(maxWidth: 720)
                .onGeometryChange(for: CGFloat.self) { geometry in
                    geometry.size.width
                } action: { width in
                    shelfViewport = width
                }
                .frame(maxWidth: .infinity)
            }
            .id(section)
            .environment(\.mediaCardLoadingVisible, !showPlayer && !showMix && !showSongs && !showStems &&
                         albumRoute == nil && artistRoute == nil && !importMusic && playlistExport == nil)
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: palette.theme == .faded ? 10 : 18) {
            MusicOverviewPlayer(width: shelfViewport - 2 * FadedSpacing.edge,
                                controlsVisible: $overviewControlsVisible, playerZoom: playerZoom,
                                playerSource: $playerSource, search: { openSection(.search) }) { showPlayer = true }
            musicShortcuts
            if !library.recent.isEmpty { recentTracks }
            if palette.theme == .faded { stemsShortcut }
            MusicMixShelf(width: shelfWidth) { showMix = true }
            if !library.saved.favorites.isEmpty { trackShelf("Favoritter", tracks: library.saved.favorites) }
            if !library.saved.downloads.isEmpty { trackShelf("Hentet til offline", tracks: library.saved.downloads) }
            exploreShelf
        }
    }

    private var recentTracks: some View {
        let tracks = library.recent
        return VStack(alignment: .leading, spacing: 0) {
            shelfTitle(palette.theme == .faded ? "Senest spillet" : "Spillet for nylig").padding(.bottom, 4)
            let illustrated = palette.theme == .faded && !typeSize.isAccessibilitySize
            // Plan 11 (L6): Dark viser 6 seneste som kompakte kort, som
            // boardets skærm 11 — ikke kun 2.
            let limit = illustrated ? 6 : 3
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: illustrated ? 2 : 1), spacing: 8) {
                ForEach(Array(tracks.prefix(showAllRecent ? tracks.count : limit).enumerated()), id: \.element.id) { index, track in
                    trackRow(track, compact: true) { player.play(tracks, at: index) }
                }
            }
            if tracks.count > limit {
                Button(showAllRecent ? "Vis færre" : "Vis alle \(tracks.count) sange") {
                    showAllRecent.toggle()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MusicEdition.accent(palette))
                .frame(minHeight: 44)
            }
        }
    }

    private var stemsShortcut: some View {
        Button { showStems = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "waveform").font(.title2).foregroundStyle(MusicEdition.accent(palette))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Adskil lyd").font(.headline)
                    Text("Del en sang i vokal og instrumenter").font(.caption).foregroundStyle(palette.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(MusicEdition.accent(palette))
            }
            .multilineTextAlignment(.leading).padding(.horizontal, 14).padding(.vertical, 9)
            .contentShape(Rectangle())
            .fadedGlassSurface(radius: 13, tint: palette.card, interactive: true)
        }.buttonStyle(MusePress()).accessibilityHint("Åbner lydværkstedet")
    }

    private func shortcut(_ title: String, art: MuseTool, symbol: String, action: @escaping () -> Void) -> some View {
        let available = shelfViewport - 2 * FadedSpacing.edge
        let cardWidth = typeSize.isAccessibilitySize || available < 2 * shortcutMinimum + 10 ? available : (available - 10) / 2
        let height = min(170, max(106, cardWidth * 0.72))
        return MusicPictureButton(title: title, art: art, symbol: symbol,
                                  height: palette.theme == .faded ? height : 110, action: action)
    }

    private var musicShortcuts: some View {
        let dark = palette.theme == .faded
        let single = typeSize.isAccessibilitySize || (shelfViewport > 0 && shelfViewport - 2 * FadedSpacing.edge < 2 * shortcutMinimum + 10)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                        count: single ? 1 : 2), spacing: 10) {
            shortcut("Bibliotek", art: .vinyl, symbol: "music.note.list") {
                openSection(.library)
            }
            shortcut("Dit mix", art: .radio, symbol: "antenna.radiowaves.left.and.right") {
                showMix = true
            }.accessibilityHint("Lav et mix med din egen musik")
            shortcut("Lav sang", art: .mic, symbol: "sparkles") {
                showSongs = true
            }
            .overlay {
                if dark {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(palette.cyan, lineWidth: 2)
                        .shadow(color: palette.cyan.opacity(0.35), radius: 5)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityHint("Åbn din kladde i Sangstudiet")
            shortcut("Remix", art: .turntable, symbol: "slider.horizontal.3") {
                let session = SongStudioSession.shared
                let phone = PhoneSongStudio.shared
                // Keep the existing lyrics, input files and draft identity.
                if !session.busy, !phone.busy, !phone.referenceBusy, session.pendingPCSubmission == nil {
                    if session.draft.mode != .remix && !session.draft.lyrics.isEmpty {
                        session.draft.lyricsChoice = .new
                    }
                    session.draft.mode = .remix
                }
                showSongs = true
            }
        }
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
                        .foregroundStyle(palette.onIris).background(MusicEdition.accent(palette), in: Circle())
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
            // Plan 11 (M12): eget bibliotek søges med og vises først —
            // favoritter, downloads, playlister og seneste er brugerens
            // egne sange og skal ikke kræve en katalogsøgning at finde.
            if searched, !localResults.isEmpty {
                shelfTitle("I dit bibliotek")
                ForEach(localResults) { track in
                    trackRow(track) { player.play(localResults, at: localResults.firstIndex(of: track) ?? 0) }
                }
                if !results.isEmpty { shelfTitle("Fra kataloget") }
            }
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
        localResults = []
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
                genre("Dansk musik", icon: "sparkles", art: .vinyl, color: palette.green)
                genre("Hip-hop", icon: "mic.fill", art: .mic, color: palette.purple)
                genre("Pop", icon: "bolt.fill", art: .pop, color: palette.coralText)
                genre("House", icon: "waveform", art: .headphones, color: MusicEdition.accent(palette))
            }
        }
    }

    private func genre(_ title: String, icon: String, art: MuseTool, color: Color) -> some View {
        Button {
            query = title
            performSearch()
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: icon).font(.title2)
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
                Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .foregroundStyle(palette.text)
            // Plan 11 (L1): illustration fra MuseTool-arket som fyld i
            // stedet for et generisk SF-symbol alene, som resten af siden.
            // Mangler arket på enheden, faldes der tilbage til farvevasken.
            .background {
                if let image = art.artwork {
                    image.resizable().scaledToFill()
                        .overlay(LinearGradient(colors: [color.opacity(0.35), palette.card.opacity(0.72)],
                                                startPoint: .topTrailing, endPoint: .bottomLeading))
                } else {
                    LinearGradient(colors: [color.opacity(palette.isDark ? 0.22 : 0.08), .clear],
                                   startPoint: .topTrailing, endPoint: .bottomLeading)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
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

struct MusicPictureButton: View {
    let title: String
    let art: MuseTool
    let symbol: String
    var height: CGFloat = 110
    let action: () -> Void
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        Button(action: action) {
            Text(title).font(.headline).foregroundStyle(.white)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .padding(11).frame(maxWidth: .infinity, minHeight: height, alignment: .bottomLeading)
                .background {
                    palette.card.overlay {
                        if let image = art.artwork {
                            image.resizable().scaledToFill()
                        } else {
                            Image(systemName: symbol).font(.largeTitle).padding(.bottom, 22)
                        }
                    }.overlay {
                        LinearGradient(colors: [.black.opacity(0.06), .black.opacity(0.34), .black.opacity(0.88)],
                                       startPoint: .top, endPoint: .bottom)
                    }.accessibilityHidden(true)
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(palette.border) }
                .contentShape(Rectangle())
        }.buttonStyle(MusePress())
    }
}

/// A missing cover keeps its place with a neutral record instead of another song's artwork.
struct MusicLinkedCover: View {
    let url: URL?
    let side: CGFloat
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        MusicCover(url: url, vinylPlaceholder: true)
            .id(url)
            .frame(width: side, height: side)
            .background(palette.card)
            .clipShape(.rect(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(palette.border) }
            .accessibilityHidden(true)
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

/// Static sleeve art. No waveform or playback state is inferred from this drawing.
struct MusicVinylArt: View {
    @Environment(\.fadedPalette) private var palette
    var body: some View {
        let label = palette.isDark ? palette.iris : palette.sunset
        Canvas { context, size in
            let side = min(size.width, size.height)
            let scale = side / 120
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: scale)
            func ring(_ r: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
            }
            let ink = Color(red: 0.035, green: 0.054, blue: 0.10)
            let sheen = Color(red: 0.23, green: 0.30, blue: 0.42)
            let finish = Gradient(colors: [ink, ink, sheen, ink, ink, ink, sheen, ink, ink])
            context.fill(ring(56), with: .conicGradient(finish, center: .zero, angle: .degrees(-26)))
            context.stroke(ring(56), with: .color(.white.opacity(0.52)), lineWidth: 0.8)
            for i in 0..<21 {
                context.stroke(ring(53 - CGFloat(i) * 1.48),
                               with: .color(.white.opacity(i.isMultiple(of: 5) ? 0.3 : 0.11)), lineWidth: 0.5)
            }
            context.fill(ring(21), with: .color(ink))
            context.fill(ring(19), with: .color(label))
            context.stroke(ring(16), with: .color(ink.opacity(0.6)), lineWidth: 0.4)
            context.fill(ring(3.2), with: .color(ink))
            context.fill(ring(1.7), with: .color(.white))
            context.rotate(by: .degrees(-17))
            for i in 0..<5 {
                let height = CGFloat([2, 4, 6, 4, 2][i])
                let bar = CGRect(x: CGFloat(i) * 2.8 - 6.4, y: -9 - height / 2, width: 1.6, height: height)
                context.fill(Path(roundedRect: bar, cornerRadius: 0.8), with: .color(ink))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .shadow(color: .black.opacity(0.32), radius: 5, y: 6)
        .accessibilityHidden(true)
    }
}

@MainActor private struct MusicOverviewPlayer: View {
    let width: CGFloat
    @Binding var controlsVisible: Bool
    let playerZoom: Namespace.ID
    @Binding var playerSource: URL?
    @State private var readyCover: URL?
    @State private var partialCover: URL?
    let search: () -> Void
    let open: () -> Void
    @State private var missingCover: URL?
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if player.showsMiniPlayer, let track = player.current {
            let dark = palette.theme == .faded
            let stacked = typeSize > .xLarge || width < (dark ? 320 : 310)
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: dark ? 12 : 18))
            // Reserve five 44 pt hit areas, the 12 pt gap and 20 pt of card padding.
            let side = dark && !stacked ? min(width * 0.39, max(82, width - 252), 184) : max(80, min(220, width * (stacked ? 0.55 : 0.36)))
            layout {
                if let artwork = track.artwork, artwork != missingCover {
                    Button {
                        playerSource = readyCover == artwork ? artwork : nil
                        open()
                    } label: {
                        KFImage(artwork)
                            .placeholder {
                                MusicVinylArt().overlay {
                                    if partialCover == artwork && readyCover != artwork { MediaCardGlint() }
                                }
                            }
                            .onProgress { received, total in
                                Task { @MainActor in
                                    guard player.current?.artwork == artwork, readyCover != artwork else { return }
                                    partialCover = received > 0 && received < total ? artwork : nil
                                }
                            }
                            .onSuccess { _ in
                                Task { @MainActor in
                                    guard player.current?.artwork == artwork else { return }
                                    partialCover = nil
                                    readyCover = artwork
                                }
                            }
                            .onFailure { _ in
                                Task { @MainActor in
                                    if player.current?.artwork == artwork {
                                        partialCover = nil
                                        readyCover = nil
                                        missingCover = artwork
                                    }
                                }
                            }
                            .resizable().scaledToFill()
                            .frame(width: side, height: side)
                            .background(palette.card)
                            .clipShape(RoundedRectangle(cornerRadius: dark ? 15 : 8, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: dark ? 15 : 8, style: .continuous).strokeBorder(palette.border) }
                            .shadow(color: MusicEdition.coverShadow(palette), radius: 12, y: 7)
                            .matchedTransitionSource(id: artwork, in: playerZoom)
                    }
                    .accessibilityLabel("Åbn afspiller og kø for " + track.title)
                    .contextMenu { MusicDismissAction() }
                } else {
                    Button(action: open) {
                        MusicVinylArt().frame(width: side, height: side)
                    }
                    .accessibilityLabel("Åbn afspiller og kø for " + track.title)
                    .contextMenu { MusicDismissAction() }
                }
                VStack(alignment: .leading, spacing: dark ? 6 : 12) {
                    Button(action: open) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(track.title).font(dark ? .title3.weight(.semibold) : .title2.bold())
                                .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                            Text(track.artist).font(.subheadline)
                                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            if player.loading {
                                Text(player.loadingStatus).font(.caption)
                                    .foregroundStyle(palette.isNormal ? FadedBrand.secondary : palette.secondary)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .multilineTextAlignment(.leading)
                        .contentShape(Rectangle())
                    }
                    .accessibilityValue(playbackStatus)
                    .accessibilityHint("Åbner afspilleren og køen")
                    if player.duration.isFinite, player.duration > 0, player.position.isFinite {
                        MusicPositionControl(trackID: track.id).id(track.id)
                        if dark {
                            HStack {
                                Text(MusicEdition.time(player.position))
                                Spacer()
                                Text(MusicEdition.time(player.duration))
                            }.font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                        }
                    }
                    if dark {
                        MusicDarkTransport(track: track)
                            .onScrollVisibilityChange(threshold: 0.01) { visible in controlsVisible = visible }
                    } else {
                        controls(track)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .padding(dark ? 10 : 14)
            .foregroundStyle(palette.isNormal ? palette.card : palette.text)
            .background {
                if let url = track.artwork, url != missingCover, !reduceTransparency,
                   contrast == .standard, palette.theme == .faded {
                    GeometryReader { proxy in
                        KFImage(url).resizable().scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped().blur(radius: 34).opacity(0.17)
                    }.allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .background(palette.isNormal ? palette.text : palette.card)
            .clipShape(RoundedRectangle(cornerRadius: FadedRadius.hero, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: FadedRadius.hero, style: .continuous).strokeBorder(palette.border) }
            .onDisappear { partialCover = nil }
            .onChange(of: track.artwork) { _, _ in
                missingCover = nil
                partialCover = nil
                readyCover = nil
            }
        } else {
            Button(action: search) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Din lyd.\nDin stemning.")
                            .font(.system(.title2, design: .rounded, weight: .heavy))
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Label("Søg i musik", systemImage: "magnifyingglass")
                            .font(.subheadline.bold()).foregroundStyle(palette.isNormal ? palette.sunset : MusicEdition.accent(palette))
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 0)
                    if (palette.isNormal || palette.isDark) && MusePlace.music.artwork != nil && !typeSize.isAccessibilitySize {
                        Color.clear.frame(width: min(154, width * 0.37), height: 128)
                    } else if !typeSize.isAccessibilitySize && width > 275 {
                        MusicVinylArt()
                            .frame(width: min(154, width * 0.37))
                            .overlay(alignment: .topLeading) {
                                Image(systemName: "music.note").font(.title2.bold())
                                    .rotationEffect(.degrees(-14)).foregroundStyle(palette.isNormal ? palette.sunset : palette.iris)
                            }
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "music.note.list").font(.headline)
                                    .rotationEffect(.degrees(11))
                            }
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 128)
                .foregroundStyle(palette.isNormal ? palette.card : palette.text)
                .background {
                    if palette.isNormal {
                        if typeSize.isAccessibilitySize || contrast == .increased {
                            palette.text
                        } else {
                            MuseScene(pose: .music)
                        }
                    } else if palette.isDark, !typeSize.isAccessibilitySize,
                              contrast != .increased, !reduceTransparency, let art = MusePlace.music.darkArtwork {
                        palette.card.overlay { art.resizable().scaledToFill() }.clipped()
                            .overlay {
                                LinearGradient(colors: [.black.opacity(0.82), .black.opacity(0.58), .clear],
                                               startPoint: .leading, endPoint: .trailing)
                            }
                    } else {
                        palette.card
                        RadialGradient(colors: [palette.iris.opacity(0.19), .clear],
                                       center: UnitPoint(x: 0.8, y: 0.45), startRadius: 15, endRadius: 154)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: FadedRadius.hero, style: .continuous))
            }.buttonStyle(.plain)
        }
    }

    private var playbackStatus: String {
        if player.loading { return player.loadingStatus }
        let state = player.playing ? "Spiller nu" : (player.canPause ? "Venter på lyd" : "På pause")
        guard player.duration.isFinite, player.duration > 0 else { return state }
        return state + ", " + MusicEdition.time(player.position) + " af " + MusicEdition.time(player.duration)
    }

    private func controls(_ track: MusicTrack) -> some View {
        HStack(spacing: 5) {
            Button { player.toggle() } label: {
                Image(systemName: player.canPause ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(FadedBrand.actionText)
                    .frame(width: 48, height: 48)
                    .background(MusicEdition.playFill(palette), in: Circle())
            }
            .accessibilityLabel(player.canPause ? "Pause" : "Afspil")
            .disabled(player.loading && !player.canPause)
            MusicFavoriteButton(track: track)
            Menu {
                Button("Åbn afspiller og kø", systemImage: "music.note.list", action: open)
                Button("Forrige sang", systemImage: "backward.end.fill") { player.previous() }
                Button("Næste sang", systemImage: "forward.end.fill") { player.next() }
                    .disabled(player.index + 1 >= player.queue.count && !player.repeatAll && !player.repeatOne)
                Button("Bland køen", systemImage: "shuffle") { player.shuffle() }
                    .disabled(player.queue.count < 3)
                MusicDismissAction()
            } label: {
                Image(systemName: "ellipsis").font(.body.bold())
                    .frame(width: 44, height: 44)
                    .foregroundStyle(palette.text)
                    .background(palette.raised, in: Circle())
            }.accessibilityLabel("Afspilningsvalg")
        }
        .onScrollVisibilityChange(threshold: 0.01) { visible in controlsVisible = visible }
    }
}

/// The same transport is used on the dark overview and in the full player.
@MainActor struct MusicPositionControl: View {
    let trackID: String
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.fadedPalette) private var palette
    @State private var draft: Double?

    var body: some View {
        let duration = player.duration.isFinite && player.duration > 0 ? player.duration : 1
        let position = min(max(draft ?? player.position, 0), duration)
        if palette.theme == .faded {
            GeometryReader { geo in
                let width = max(1, geo.size.width - 12)
                let x = width * CGFloat(min(1, max(0, position / duration)))
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.text.opacity(0.23)).frame(height: 5)
                    Capsule().fill(palette.cyan).frame(width: x, height: 5)
                    Circle().fill(palette.cyan).frame(width: 12, height: 12).offset(x: x - 6)
                }
                .padding(.horizontal, 6).frame(height: 44).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        draft = Double(min(1, max(0, (value.location.x - 6) / width))) * duration
                    }.onEnded { value in
                        draft = nil
                        guard player.current?.id == trackID else { return }
                        player.seek(Double(min(1, max(0, (value.location.x - 6) / width))) * duration)
                    })
            }
            .frame(height: 44)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Spol i sangen")
            .accessibilityValue(MusicEdition.time(position) + " af " + MusicEdition.time(duration))
            .accessibilityAdjustableAction { direction in
                guard player.current?.id == trackID else { return }
                player.seek(min(duration, max(0, position + (direction == .increment ? 10 : -10))))
            }
        } else {
        Slider(value: Binding(get: { position }, set: { seconds in
            guard player.current?.id == trackID else { return }
            if draft != nil { draft = seconds } else { player.seek(seconds) }
        }), in: 0...duration) { editing in
            if editing {
                draft = position
            } else {
                if player.current?.id == trackID, let draft { player.seek(draft) }
                draft = nil
            }
        }
        .tint(MusicEdition.accent(palette))
        .accessibilityLabel("Spol i sangen")
        .accessibilityValue(MusicEdition.time(position) + " af " + MusicEdition.time(duration))
        }
    }
}

@MainActor struct MusicFavoriteButton: View {
    let track: MusicTrack
    @ObservedObject private var library = MusicLibrary.shared
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false

    var body: some View {
        let favorite = library.saved.favorites.contains { $0.id == track.id }
        Button { library.toggleFavorite(track) } label: {
            Image(systemName: favorite ? "heart.fill" : "heart")
                .foregroundStyle(favorite ? MusicEdition.accent(palette) : palette.text)
                .symbolEffect(.bounce, value: !reduced && !calm && favorite)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(MusePress())
        .accessibilityLabel(favorite ? "Fjern fra favoritter" : "Gem som favorit")
        .accessibilityValue(track.title)
        .accessibilityAddTraits(favorite ? .isSelected : [])
    }
}

@MainActor struct MusicDarkTransport: View {
    let track: MusicTrack
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) { playback; options }.fixedSize()
            VStack(spacing: 4) {
                HStack(spacing: 0) { playback }
                HStack(spacing: 0) { options }
            }
        }
        .frame(maxWidth: .infinity)
        .font(.system(size: 20, weight: .medium, design: .rounded))
        .buttonStyle(.plain)
        .labelStyle(.iconOnly)
        .foregroundStyle(MusicEdition.accent(palette))
    }

    @ViewBuilder private var playback: some View {
        Button { player.previous() } label: {
            Label("Forrige sang eller fra start", systemImage: "backward.end.fill")
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        Button { player.toggle() } label: {
            Label(player.canPause ? "Pause" : "Afspil", systemImage: player.canPause ? "pause.fill" : "play.fill")
                .font(.system(size: 17, weight: .bold)).foregroundStyle(Color.black)
                .frame(width: 40, height: 40).background(palette.cyan, in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.disabled(player.loading && !player.canPause)
        Button { player.next() } label: {
            Label("Næste sang", systemImage: "forward.end.fill")
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.disabled(player.index + 1 >= player.queue.count && !player.repeatAll && !player.repeatOne)
    }

    @ViewBuilder private var options: some View {
        // Plan 11 (M1/M2): transporten viser nu bland- og gentag-tilstand
        // som på boardet — shuffle lyser, når den er slået til, og gentag
        // går fra → kø → sang med repeat.1-ikon i sidste tilstand.
        Button { player.shuffle() } label: {
            Label("Bland køen", systemImage: "shuffle").frame(width: 44, height: 44).contentShape(Rectangle())
        }.foregroundStyle(player.isShuffled ? MusicEdition.accent(palette) : palette.text)
            .disabled(player.queue.count < 3)
            .accessibilityValue(player.isShuffled ? "Bland er slået til" : "Bland er slået fra")
        Button { player.cycleRepeat() } label: {
            Label("Gentagelse", systemImage: player.repeatOne ? "repeat.1" : "repeat")
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.foregroundStyle(player.repeatAll || player.repeatOne ? MusicEdition.accent(palette) : palette.text)
            .accessibilityValue(player.repeatOne ? "Gentag sang" : (player.repeatAll ? "Gentag kø" : "Gentag fra"))
        MusicFavoriteButton(track: track)
    }
}

@MainActor private struct MusicPlaybackNotice: View {
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        if let notice = player.notice { Text(notice).foregroundStyle(palette.secondary) }
    }
}


extension MusicView {
    private var libraryContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(library.importing ? "Importerer …" : "Importér lydfil", systemImage: "waveform.badge.plus") {
                importMusic = true
            }
            .disabled(library.importing)
            .onAppear { library.scanAudio() }
            .sheet(isPresented: Binding(get: { playlistExport != nil }, set: { if !$0 { playlistExport = nil } })) {
                if let playlistExport {
                    VStack {
                        ShareLink(item: playlistExport) { Label("Del playliste", systemImage: "square.and.arrow.up") }
                        Text("Lokale lydfiler skal ligge ved siden af listen.").font(.footnote)
                    }.presentationDetents([.medium])
                }
            }
            .fileImporter(isPresented: $importMusic, allowedContentTypes: [.mp3, .mpeg4Audio, .wav]) { result in
                switch result {
                case .success(let url): Task { await library.importAudio(url) }
                case .failure(let error): library.notice = error.localizedDescription
                }
            }
            .confirmationDialog("Slet den ukendte fil fra appen?", isPresented: Binding(
                get: { unknownAudio != nil }, set: { if !$0 { unknownAudio = nil } }
            ), presenting: unknownAudio) { file in
                Button("Slet " + file.lastPathComponent, role: .destructive) { library.deleteUnlisted(file) }
            }
            if !library.unlisted.isEmpty {
                DisclosureGroup("Ukendte musikfiler") {
                    ForEach(library.unlisted, id: \.self) { file in
                        Button(file.lastPathComponent, systemImage: "trash", role: .destructive) { unknownAudio = file }
                    }
                }
            }
            if library.saved.favorites.isEmpty && library.saved.downloads.isEmpty && library.saved.playlists.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Dit bibliotek er tomt endnu").font(.headline)
                    Text("Find musik under Søg, eller opret din første playliste. Sange, du gemmer som favorit eller henter til offline, vises her.")
                        .font(.footnote).foregroundStyle(palette.secondary)
                    Button("Søg i musik", systemImage: "magnifyingglass") { openSection(.search) }
                        .frame(minHeight: 44)
                    Button("Opret playliste", systemImage: "text.badge.plus") { showPlaylistName = true }
                        .frame(minHeight: 44)
                }.padding(14).fadedGlassSurface(radius: 16, tint: MusicEdition.surface(palette))
            }
            // Plan 11 (K1): biblioteket får den struktur, boardet lover —
            // kunstnere og albummer at gå på opdagelse i, bygget af
            // bibliotekets egne sange. Albummer vises kun, når mindst én
            // sang reelt har albumdata.
            artistSection
            albumSection
            // Plan 11: MusePanel har sin egen flade — den tidligere
            // ekstra fadedGlassSurface udenpå var dobbelt indpakning.
            MusePanel("Favoritter · \(library.saved.favorites.count)", icon: "heart") {
                ForEach(library.saved.favorites) { track in
                    trackRow(track) { player.play(library.saved.favorites, at: library.saved.favorites.firstIndex(of: track) ?? 0) }
                }
                if library.saved.favorites.isEmpty {
                    Text("Vælg Gem favorit i en sangs menu for at finde den her.").font(.footnote)
                }
            }
            MusePanel("Hentet · \(library.saved.downloads.count)", icon: "headphones") {
                ForEach(library.saved.downloads) { track in
                    trackRow(track) { player.play(library.saved.downloads, at: library.saved.downloads.firstIndex(of: track) ?? 0) }
                }
                if library.saved.downloads.isEmpty { Text("Hent en sang fra dens menu for at lytte offline.").font(.footnote) }
            }
            ForEach(library.saved.playlists) { playlist in
                DisclosureGroup(playlist.name + " · \(playlist.tracks.count)") {
                    if !playlist.tracks.isEmpty {
                        Button("Eksportér M3U", systemImage: "square.and.arrow.up") {
                            do {
                                let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                                let file = folder.appending(path: "Playliste.m3u")
                                var lines = ["#EXTM3U"]
                                for song in playlist.tracks {
                                    let name = (song.artist + " - " + song.title).components(separatedBy: .newlines).joined(separator: " ")
                                    if let local = library.localURL(song) {
                                        lines += ["#EXTINF:-1," + name, "./" + local.lastPathComponent]
                                    } else if song.id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil {
                                        lines += ["#EXTINF:-1," + name, "https://www.youtube.com/watch?v=" + song.id]
                                    } else { lines.append("# Mangler: " + name) }
                                }
                                try lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
                                playlistExport = file
                            } catch { library.notice = "Eksport mislykkedes." }
                        }
                    }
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

    /// Plan 11 (K1): alle kunstnere i brugerens eget bibliotek med antal
    /// sange og vej til kunstnersiden.
    private var artistSection: some View {
        let artists = MusicCollection.artists(in: MusicCollection.allTracks(in: library))
        return Group {
            if !artists.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    shelfTitle("Kunstnere")
                    ForEach(artists, id: \.name) { entry in
                        Button {
                            artistRoute = MusicArtistRoute(artist: entry.name, seed: entry.tracks[0])
                        } label: {
                            HStack(spacing: 12) {
                                MusicLinkedCover(url: entry.tracks.first(where: { $0.artwork != nil })?.artwork, side: 48)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.name).font(.headline).lineLimit(1)
                                    Text(entry.tracks.count == 1 ? "1 sang" : "\(entry.tracks.count) sange")
                                        .font(.caption).foregroundStyle(palette.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").foregroundStyle(palette.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(minHeight: 56).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityHint("Åbner kunstnersiden")
                    }
                }
                .padding(14).fadedGlassSurface(radius: 16, tint: MusicEdition.surface(palette))
            }
        }
    }

    /// Plan 11 (K1): albumgitter over de albummer, brugerens sange reelt
    /// har albumdata for. Vises ikke, før kataloget leverer albumfelter.
    private var albumSection: some View {
        let albums = MusicCollection.albums(in: MusicCollection.allTracks(in: library))
        return Group {
            if !albums.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    shelfTitle("Albummer")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12),
                                             count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 12) {
                        ForEach(albums, id: \.id) { album in
                            Button {
                                albumRoute = MusicAlbumRoute(tileID: album.id, title: album.title, artist: album.artist, seed: album.tracks[0])
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    MusicCover(url: album.tracks.first(where: { $0.artwork != nil })?.artwork, vinylPlaceholder: true)
                                        .aspectRatio(1, contentMode: .fit)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .matchedTransitionSource(id: album.id, in: albumZoom)
                                    Text(album.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                        .foregroundStyle(palette.text)
                                    Text(album.artist).font(.caption).foregroundStyle(palette.secondary).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(.plain)
                                .accessibilityHint("Åbner albummet")
                        }
                    }
                }
                .padding(14).fadedGlassSurface(radius: 16, tint: MusicEdition.surface(palette))
            }
        }
    }

    /// Plan 11 (M9): hentestatus med både MB og procent, når overførslen
    /// kender sin samlede størrelse; ellers kun de hentede MB som før.
    private func downloadStatusText(_ track: MusicTrack) -> String {
        guard let bytes = library.transferred[track.id] else { return "Henter …" }
        let written = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        guard let total = library.downloadTotals[track.id], total > 0 else { return written }
        let percent = Int((Double(bytes) / Double(total) * 100).rounded())
        return "\(written) af \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file)) · \(percent) %"
    }

    private func trackRow(_ track: MusicTrack, compact: Bool = false, play: @escaping () -> Void) -> some View {
        let illustrated = compact && palette.theme == .faded && !typeSize.isAccessibilitySize
        let layout = illustrated ? AnyLayout(ZStackLayout(alignment: .topTrailing)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Button(action: play) {
                if illustrated {
                    VStack(alignment: .leading, spacing: 2) {
                        Spacer(minLength: 46)
                        Text(track.title).font(.subheadline.bold()).lineLimit(2)
                        Text(track.artist).font(.caption).lineLimit(1)
                        if !track.durationLabel.isEmpty { Text(track.durationLabel).font(.caption2.monospacedDigit()) }
                    }
                    .foregroundStyle(.white).multilineTextAlignment(.leading)
                    .padding(10).frame(maxWidth: .infinity, minHeight: 128, alignment: .bottomLeading)
                    .background {
                        MusicCover(url: track.artwork, vinylPlaceholder: true).id(track.artwork)
                            .overlay(LinearGradient(colors: [.clear, .black.opacity(0.82), .black.opacity(0.96)],
                                                    startPoint: .top, endPoint: .bottom))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(palette.border) }
                } else {
                HStack(spacing: 10) {
                    artwork(track, size: compact ? 40 : 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title).font(.subheadline.weight(.semibold))
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        Text(track.artist).font(.caption).foregroundStyle(palette.secondary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        if (!compact || (palette.theme == .faded && typeSize.isAccessibilitySize)), !track.durationLabel.isEmpty {
                            Text(track.durationLabel).font(.caption.monospacedDigit())
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if compact, palette.theme == .faded, !typeSize.isAccessibilitySize, !track.durationLabel.isEmpty {
                        Text(track.durationLabel).font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                            .fixedSize()
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(minHeight: 44).contentShape(Rectangle())
                }
            }.buttonStyle(MusePress()).accessibilityHint("Afspiller sangen")
            if library.downloading.contains(track.id) {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.small)
                    Text(downloadStatusText(track))
                        .font(.caption2.monospacedDigit())
                }.padding(.trailing, illustrated ? 46 : 0)
            }
            Menu {
                Button("Afspil", systemImage: "play.fill", action: play)
                Button("Spil næste", systemImage: "text.insert") { player.playNext(track) }
                if let file = library.localURL(track) {
                    ShareLink(item: file) { Label("Del lydfil", systemImage: "square.and.arrow.up") }
                }
                Button("Føj til kø", systemImage: "text.line.last.and.arrowtriangle.forward") { player.enqueue(track) }
                // Plan 11 (K1): vej til kunstner- og albumsider fra hver sang.
                Button("Mere fra \(track.artist)", systemImage: "person.crop.circle") {
                    artistRoute = MusicArtistRoute(artist: track.artist, seed: track)
                }
                if let album = track.album, !album.isEmpty {
                    Button("Åbn albummet »\(album)«", systemImage: "square.stack") {
                        albumRoute = MusicAlbumRoute(title: album, artist: track.artist, seed: track)
                    }
                }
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
                    .foregroundStyle(illustrated ? Color.white : palette.text).frame(width: 44, height: 44)
                    .background(illustrated ? Color.black.opacity(0.7) : .clear, in: Circle())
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
        // Plan 11 (M12): lokale treff er klar med det samme, før
        // katalogsvaret kommer.
        localResults = MusicCollection.allTracks(in: library).filter {
            $0.title.localizedCaseInsensitiveContains(input) || $0.artist.localizedCaseInsensitiveContains(input)
        }
        notice = nil
        openSection(.search)
        search = Task {
            defer { if !Task.isCancelled { searching = false } }
            do {
                let tracks = try await MusicCatalog.search(input)
                try Task.checkCancellation()
                results = tracks
                if tracks.isEmpty && localResults.isEmpty { notice = "Ingen sange fundet. Prøv kunstnerens navn eller en anden titel." }
            } catch is CancellationError { return }
            catch { if !Task.isCancelled { notice = error.localizedDescription } }
        }
    }
}

struct MusicCover: View {
    @Environment(\.fadedPalette) private var palette
    let url: URL?
    var symbol = "music.note"
    var vinylPlaceholder = false
    @Environment(\.mediaCardLoadingVisible) private var cardsVisible
    @State private var partial: URL?
    @State private var finished: URL?

    var body: some View {
        GeometryReader { geometry in
            KFImage(url)
                .placeholder {
                    ZStack {
                        placeholder
                        if cardsVisible, let url, partial == url, finished != url {
                            MediaCardGlint().id(url)
                        }
                    }
                }
                .onProgress { received, total in
                    Task { @MainActor in
                        guard let url, finished != url else { return }
                        partial = received > 0 && received < total ? url : nil
                    }
                }
                .onSuccess { _ in Task { @MainActor in finished = url; partial = nil } }
                .onFailure { _ in Task { @MainActor in finished = url; partial = nil } }
                .resizable().scaledToFill()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .background { placeholder }
                .clipped()
                .onDisappear { partial = nil }
                .onChange(of: url) { _, _ in partial = nil; finished = nil }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var placeholder: some View {
        if vinylPlaceholder {
            MusicVinylArt()
        } else {
            Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(palette.secondary)
        }
    }
}

enum MusicEdition {
    static func time(_ value: Double) -> String {
        guard value.isFinite, value >= 0, value < Double(Int.max) else { return "0:00" }
        return "\(Int(value) / 60):" + String(format: "%02d", Int(value) % 60)
    }

    static func accent(_ palette: FadedPalette) -> Color {
        palette.theme == .faded ? FadedBoardTheme.accent : palette.cyan
    }

    static func playFill(_ palette: FadedPalette) -> LinearGradient {
        let start = palette.actionFill
        let end = palette.theme == .faded ? palette.lime : start
        return LinearGradient(colors: [start, end], startPoint: .top, endPoint: .bottom)
    }

    static func coverShadow(_ palette: FadedPalette) -> Color {
        palette.isDark ? palette.background.opacity(0.28) : palette.text.opacity(0.14)
    }

    static func surface(_ palette: FadedPalette) -> Color {
        palette.card
    }
}

struct MusicBackdrop: View {
    @Environment(\.fadedPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        // The shared Muse backdrop handles the user's preset, hue and motion settings.
        if (palette.theme == .faded || palette.isNormal), contrast == .standard, !opaque {
            FadedBackground()
        } else {
            palette.background.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

// MARK: - Plan 11 (K1): Kunstner- og albumsider

/// Navigationsmål til kunstnersiden. `seed` er den sang, brugeren kom fra,
/// så siden også virker for en sang, der endnu ikke ligger i biblioteket
/// (fx et katalogresultat). Hashable sammenligner kun på sangens id.
struct MusicArtistRoute: Hashable {
    let artist: String
    let seed: MusicTrack
    static func == (a: Self, b: Self) -> Bool { a.artist == b.artist && a.seed.id == b.seed.id }
    func hash(into hasher: inout Hasher) { hasher.combine(artist); hasher.combine(seed.id) }
}

/// Navigationsmål til albumsiden, se MusicArtistRoute.
struct MusicAlbumRoute: Hashable {
    var tileID: String? = nil
    let title: String
    let artist: String
    let seed: MusicTrack
    static func == (a: Self, b: Self) -> Bool {
        a.title == b.title && a.artist == b.artist && a.seed.id == b.seed.id
    }
    func hash(into hasher: inout Hasher) {
        hasher.combine(title); hasher.combine(artist); hasher.combine(seed.id)
    }
}

/// Gruppering af brugerens egne sange i kunstnere og albummer. Bygger kun
/// på MusicLibrarys gemte data (favoritter, downloads, playlister,
/// seneste) plus eventuelle frø-sange fra navigationen — ingen data
/// opfindes, og albummer opstår kun, hvor MusicTrack.album reelt er sat.
enum MusicCollection {
    struct ArtistEntry {
        let name: String
        let tracks: [MusicTrack]
    }
    struct AlbumEntry {
        let title: String
        let artist: String
        var tracks: [MusicTrack]
        var id: String { title + "\u{1F}" + artist }
    }

    @MainActor static func allTracks(in library: MusicLibrary, extra: [MusicTrack] = []) -> [MusicTrack] {
        var seen = Set<String>()
        var result: [MusicTrack] = []
        func add(_ tracks: [MusicTrack]) {
            for track in tracks where seen.insert(track.id).inserted { result.append(track) }
        }
        add(library.saved.favorites)
        add(library.saved.downloads)
        for playlist in library.saved.playlists { add(playlist.tracks) }
        add(library.recent)
        add(extra)
        return result
    }

    static func sameArtist(_ a: String, _ b: String) -> Bool {
        a.localizedCaseInsensitiveCompare(b) == .orderedSame
    }

    static func artists(in tracks: [MusicTrack]) -> [ArtistEntry] {
        var names: [String] = []
        var grouped: [String: [MusicTrack]] = [:]
        for track in tracks {
            let key = track.artist.folding(options: .caseInsensitive, locale: nil)
            if grouped[key] == nil { names.append(track.artist); grouped[key] = [] }
            grouped[key]?.append(track)
        }
        return names
            .map { ArtistEntry(name: $0, tracks: grouped[$0.folding(options: .caseInsensitive, locale: nil)] ?? []) }
            .sorted {
                $0.tracks.count != $1.tracks.count
                    ? $0.tracks.count > $1.tracks.count
                    : $0.name.localizedCompare($1.name) == .orderedAscending
            }
    }

    static func albums(in tracks: [MusicTrack]) -> [AlbumEntry] {
        var order: [String] = []
        var grouped: [String: AlbumEntry] = [:]
        for track in tracks {
            guard let album = track.album, !album.isEmpty else { continue }
            let key = (album + "\u{1F}" + track.artist).folding(options: .caseInsensitive, locale: nil)
            if var entry = grouped[key] {
                entry.tracks.append(track)
                grouped[key] = entry
            } else {
                order.append(key)
                grouped[key] = AlbumEntry(title: album, artist: track.artist, tracks: [track])
            }
        }
        return order.compactMap { grouped[$0] }
    }

    static func tracks(forArtist artist: String, in tracks: [MusicTrack]) -> [MusicTrack] {
        tracks.filter { sameArtist($0.artist, artist) }
    }

    static func tracks(forAlbum title: String, artist: String, in tracks: [MusicTrack]) -> [MusicTrack] {
        tracks.filter {
            ($0.album ?? "").localizedCaseInsensitiveCompare(title) == .orderedSame && sameArtist($0.artist, artist)
        }
    }
}

/// Én sangrække til kunstner- og albumsiderne: cover, titel, favorit og en
/// lille menu (afspil, kø, playliste). Sletning bor fortsat i biblioteket,
/// hvor omfanget forklares i dialogerne.
@MainActor private struct MusicSongRow: View {
    let track: MusicTrack
    var number: Int? = nil
    let play: () -> Void
    @ObservedObject private var library = MusicLibrary.shared
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        HStack(spacing: 10) {
            if let number {
                Text("\(number)").font(.subheadline.monospacedDigit())
                    .foregroundStyle(palette.secondary).frame(width: 22)
            }
            MusicLinkedCover(url: track.artwork, side: 44)
            Button(action: play) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text(subtitle).font(.caption).foregroundStyle(palette.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if player.current?.id == track.id {
                Image(systemName: "speaker.wave.2.fill")
                    .foregroundStyle(MusicEdition.accent(palette))
                    .accessibilityHidden(true)
            }
            MusicFavoriteButton(track: track)
            Menu {
                Button("Afspil", systemImage: "play.fill", action: play)
                Button("Spil næste", systemImage: "text.insert") { player.playNext(track) }
                if let file = library.localURL(track) {
                    ShareLink(item: file) { Label("Del lydfil", systemImage: "square.and.arrow.up") }
                }
                Button("Føj til kø", systemImage: "text.line.last.and.arrowtriangle.forward") { player.enqueue(track) }
                if !library.saved.playlists.isEmpty {
                    Menu("Føj til playliste", systemImage: "text.badge.plus") {
                        ForEach(library.saved.playlists) { list in
                            Button(list.name) { library.add(track, to: list.id) }
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis").font(.body.bold())
                    .foregroundStyle(palette.text)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("Sangvalg for " + track.title)
        }
    }

    private var subtitle: String {
        if let album = track.album, !album.isEmpty { return album }
        return track.artist
    }
}

/// Kunstnerside: stort headerbillede fra kunstnerens eget covermateriale,
/// afspil/bland, albummer (når de kendes) og alle kunstnerens sange fra
/// brugerens bibliotek.
@MainActor struct MusicArtistPage: View {
    let route: MusicArtistRoute
    @ObservedObject private var library = MusicLibrary.shared
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.fadedPalette) private var palette

    private var tracks: [MusicTrack] {
        MusicCollection.tracks(forArtist: route.artist,
                               in: MusicCollection.allTracks(in: library, extra: [route.seed]))
    }
    private var albums: [MusicCollection.AlbumEntry] { MusicCollection.albums(in: tracks) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if !albums.isEmpty { albumShelf }
                songList
            }
            .padding(.horizontal, FadedSpacing.edge).padding(.vertical, 16)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(palette.text)
        .background { MusicBackdrop() }
        .navigationTitle(route.artist)
        .navigationBarTitleDisplayMode(.inline)
        .tint(MusicEdition.accent(palette))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            MusicCover(url: tracks.first(where: { $0.artwork != nil })?.artwork, vinylPlaceholder: true)
                .frame(height: 180)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(palette.border) }
            Text(route.artist).font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Text(tracks.count == 1 ? "1 sang i dit bibliotek" : "\(tracks.count) sange i dit bibliotek")
                .foregroundStyle(palette.secondary)
            HStack(spacing: 10) {
                playButton("Afspil", systemImage: "play.fill") { player.play(tracks) }
                playButton("Bland", systemImage: "shuffle") {
                    player.play(tracks)
                    player.shuffle()
                }
            }
        }
    }

    private func playButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.onIris)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(MusicEdition.accent(palette), in: Capsule())
        }.buttonStyle(.plain)
            .disabled(tracks.isEmpty)
    }

    private var albumShelf: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Albummer").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(albums, id: \.id) { album in
                        NavigationLink(value: MusicAlbumRoute(title: album.title, artist: album.artist,
                                                              seed: album.tracks[0])) {
                            VStack(alignment: .leading, spacing: 6) {
                                MusicCover(url: album.tracks.first(where: { $0.artwork != nil })?.artwork,
                                           vinylPlaceholder: true)
                                    .frame(width: 132, height: 132)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                Text(album.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    .foregroundStyle(palette.text)
                                Text(album.tracks.count == 1 ? "1 sang" : "\(album.tracks.count) sange")
                                    .font(.caption).foregroundStyle(palette.secondary)
                            }.frame(width: 132, alignment: .leading)
                        }.buttonStyle(.plain)
                    }
                }
            }.scrollIndicators(.hidden)
        }
    }

    private var songList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sange").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                    MusicSongRow(track: track) { player.play(tracks, at: index) }
                        .padding(.horizontal, 10).padding(.vertical, 4)
                    if index < tracks.count - 1 { Divider().padding(.leading, 64) }
                }
            }.fadedGlassSurface(radius: 16, tint: MusicEdition.surface(palette))
        }
    }
}

/// Albumsider: stort cover, kunstnerlink, ærlig oversigt (antal sange og
/// samlet tid kun ud fra kendte varigheder) og sporliste i gemt rækkefølge.
@MainActor struct MusicAlbumPage: View {
    let route: MusicAlbumRoute
    @ObservedObject private var library = MusicLibrary.shared
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.fadedPalette) private var palette

    private var tracks: [MusicTrack] {
        MusicCollection.tracks(forAlbum: route.title, artist: route.artist,
                               in: MusicCollection.allTracks(in: library, extra: [route.seed]))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                trackList
            }
            .padding(.horizontal, FadedSpacing.edge).padding(.vertical, 16)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(palette.text)
        .background { MusicBackdrop() }
        .navigationTitle(route.title)
        .navigationBarTitleDisplayMode(.inline)
        .tint(MusicEdition.accent(palette))
    }

    private var header: some View {
        VStack(spacing: 12) {
            MusicCover(url: tracks.first(where: { $0.artwork != nil })?.artwork, vinylPlaceholder: true)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 300)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: MusicEdition.coverShadow(palette), radius: 12, y: 6)
            Text(route.title).font(.title.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            NavigationLink(value: MusicArtistRoute(artist: route.artist, seed: route.seed)) {
                Text(route.artist)
                    .foregroundStyle(MusicEdition.accent(palette))
                    .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel("Mere fra " + route.artist)
            Text(summary).foregroundStyle(palette.secondary)
            HStack(spacing: 10) {
                playButton("Afspil alle", systemImage: "play.fill") { player.play(tracks) }
                playButton("Bland", systemImage: "shuffle") {
                    player.play(tracks)
                    player.shuffle()
                }
            }
        }.frame(maxWidth: .infinity)
    }

    private var summary: String {
        var parts = [tracks.count == 1 ? "1 sang" : "\(tracks.count) sange"]
        let total = tracks.reduce(0) { $0 + $1.duration }
        if total > 0, tracks.allSatisfy({ $0.duration > 0 }) {
            parts.append(MusicEdition.time(total))
        }
        return parts.joined(separator: " · ")
    }

    private func playButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.onIris)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(MusicEdition.accent(palette), in: Capsule())
        }.buttonStyle(.plain)
            .disabled(tracks.isEmpty)
    }

    private var trackList: some View {
        VStack(spacing: 0) {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                MusicSongRow(track: track, number: index + 1) { player.play(tracks, at: index) }
                    .padding(.horizontal, 10).padding(.vertical, 4)
                if index < tracks.count - 1 { Divider().padding(.leading, 92) }
            }
        }.fadedGlassSurface(radius: 16, tint: MusicEdition.surface(palette))
    }
}
