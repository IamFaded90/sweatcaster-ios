import SwiftUI
import UniformTypeIdentifiers

struct ArcadeView: View {
    let onBack: () -> Void
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var library = ArcadeLibrary.shared
    @State private var showImport = false
    @State private var showBrowser = false
    @State private var playing: ArcadeGame?
    @State private var query = ""
    @State private var favoritesOnly = false
    @State private var showCredits = false
    @State private var loadingLibrary = true
    @State private var missingGame: ArcadeGame?

    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var currentGame: ArcadeGame? {
        library.games.filter { $0.lastPlayed != nil }.max { ($0.lastPlayed ?? $0.imported) < ($1.lastPlayed ?? $1.imported) }
    }

    private var visibleGames: [ArcadeGame] {
        let term = searchTerm
        return library.games.filter { game in
            (!favoritesOnly || game.favorite) && (term.isEmpty
                || game.title.localizedStandardContains(term) || game.system.title.localizedStandardContains(term))
        }.sorted { ($0.lastPlayed ?? $0.imported) > ($1.lastPlayed ?? $1.imported) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: FadedSpacing.l) {
                    arcadeHero
                    libraryStatus
                    gameShelf
                }
                .frame(maxWidth: 740)
                .padding(FadedSpacing.edge)
                .frame(maxWidth: .infinity)
            }
            .refreshable { await refreshLibrary() }
            .scrollDismissesKeyboard(.interactively)
            .background { FadedBackground() }.foregroundStyle(palette.text)
            .navigationTitle("Arkade").navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true).toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Tilbage", systemImage: "chevron.left", action: onBack) }
                ToolbarItem(placement: .topBarTrailing) { Button("Om Arkade", systemImage: "info.circle") { showCredits = true } }
            }
        }
        .task { await refreshLibrary() }
        .alert("Spilfilen mangler", isPresented: Binding(
            get: { missingGame != nil }, set: { if !$0 { missingGame = nil } }),
               presenting: missingGame) { _ in
            Button("Importér spil") { showImport = true }
            Button("Luk", role: .cancel) {}
        } message: { game in
            Text("Du kan importere en ny kopi af \(game.title) fra Filer.")
        }
        .fileImporter(isPresented: $showImport, allowedContentTypes: [.data, .zip]) { result in
            switch result {
            case .success(let url): Task { await library.importGame(url) }
            case .failure(let error): library.notice = error.localizedDescription
            }
        }
        .sheet(isPresented: $showBrowser) { ArcadeBrowser() }
        .sheet(isPresented: $showCredits) { ArcadeCredits() }
        .fullScreenCover(item: $playing) { game in ArcadePlaySession(game: game) { playing = nil } }
    }

    private var arcadeHero: some View {
        FadedCard(size: .hero) {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 16) { heroTitle; Spacer(minLength: 0); heroIcon }
                    heroTitle
                }
                if let currentGame {
                    FadedPrimaryButton("Spil igen", icon: "play.fill") { play(currentGame) }
                        .accessibilityLabel("Spil \(currentGame.title) igen")
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { importActions }
                    VStack(alignment: .leading, spacing: 8) { importActions }
                }
                .disabled(library.importing)
            }
        }
    }

    private var heroTitle: some View {
        VStack(alignment: .leading, spacing: 6) {
            if currentGame != nil {
                Text("Sidst spillet").font(.subheadline.weight(.semibold)).foregroundStyle(palette.secondary)
            }
            Text(currentGame?.title ?? "Spil uden net")
                .font(FadedTypography.title).accessibilityAddTraits(.isHeader)
            if let currentGame {
                Text(currentGame.system.title).font(.subheadline).foregroundStyle(palette.secondary)
            } else {
                Text("Find dine spil, eller importér en spilfil fra Filer.")
                    .font(.subheadline).foregroundStyle(palette.secondary)
            }
        }
    }

    private var heroIcon: some View {
        Image(systemName: "gamecontroller.fill").font(.system(size: 39, weight: .medium))
            .foregroundStyle(palette.isDark ? FadedBrand.sky : palette.text)
            .frame(width: 76, height: 76)
            .background { ChatGlassSurface(radius: 23, colors: [FadedBrand.blue, palette.purple]) }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var importActions: some View {
        if currentGame == nil {
            FadedPrimaryButton("Find spil", icon: "globe") { showBrowser = true }
        } else {
            FadedSecondaryButton("Find spil", icon: "globe") { showBrowser = true }
        }
        FadedSecondaryButton("Importér spil", icon: "folder") { showImport = true }
    }

    @ViewBuilder private var libraryStatus: some View {
        if library.importing || loadingLibrary {
            FadedCard(size: .compact) {
                ProgressView(library.importing ? "Importerer spil…" : "Åbner dit spilbibliotek…")
                    .font(.subheadline).accessibilityAddTraits(.updatesFrequently)
            }
        } else if let notice = library.notice {
            FadedCard(size: .compact) {
                HStack(spacing: 10) {
                    Label(notice, systemImage: "info.circle").font(.subheadline)
                    Spacer(minLength: 0)
                    Button("Skjul besked", systemImage: "xmark.circle") { library.notice = nil }
                        .labelStyle(.iconOnly).buttonStyle(.plain)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
            }
        }
    }

    @ViewBuilder private var gameShelf: some View {
        if !loadingLibrary || !library.games.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                FadedSectionLabel("Mit bibliotek")
                if library.games.isEmpty {
                    FadedEmptyState(icon: "square.stack", title: "Her kommer dine spil til at ligge",
                                    detail: "Game Boy, Game Boy Color, Game Boy Advance, Nintendo, Super Nintendo, Nintendo 64 og Nintendo DS.")
                } else {
                    librarySearch
                    if visibleGames.isEmpty {
                        FadedEmptyState(icon: "magnifyingglass", title: "Ingen spil fundet",
                                        detail: "Prøv en anden søgning, eller vis alle spil.", actionTitle: "Vis alle spil") {
                            query = ""
                            favoritesOnly = false
                        }
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 290 : 145), spacing: 12)], spacing: 12) {
                            ForEach(visibleGames) { game in gameCard(game) }
                        }
                    }
                }
            }
        }
    }

    private var librarySearch: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(palette.secondary).accessibilityHidden(true)
            TextField("Søg efter spil eller konsol", text: $query)
                .textFieldStyle(.plain).submitLabel(.search).frame(minHeight: 44)
            if !query.isEmpty {
                Button("Ryd søgning", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            Button("Kun favoritter", systemImage: favoritesOnly ? "star.fill" : "star") { favoritesOnly.toggle() }
                .labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(Rectangle())
                .foregroundStyle(favoritesOnly && palette.isDark ? FadedBrand.sky : palette.text)
                .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
        }
        .buttonStyle(.plain)
        .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 4)
        .fadedGlassSurface(radius: 18)
    }

    private func gameCard(_ game: ArcadeGame) -> some View {
        let consoleIcon: String = switch game.system {
        case .gameBoy, .gameBoyAdvance: "rectangle.portrait"
        case .ds: "rectangle.split.1x2"
        case .nes, .snes, .n64: "gamecontroller.fill"
        }
        return ZStack(alignment: .topTrailing) {
            Button { play(game) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: consoleIcon)
                        .font(.title.weight(.medium))
                        .foregroundStyle(palette.isDark ? FadedBrand.sky : palette.text)
                        .frame(maxWidth: .infinity, minHeight: 74)
                        .background {
                            RoundedRectangle(cornerRadius: 14).fill(LinearGradient(
                                colors: [FadedBrand.blue.opacity(0.26), palette.purple.opacity(0.19)],
                                startPoint: .topLeading, endPoint: .bottomTrailing))
                        }
                        .accessibilityHidden(true)
                    Text(game.title).font(.headline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    Text(game.system.title).font(.caption).foregroundStyle(palette.secondary)
                    Label("Spil", systemImage: "play.fill").font(.caption.weight(.semibold))
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(game.favorite ? "Fjern fra favoritter" : "Føj til favoritter", systemImage: game.favorite ? "star.fill" : "star") {
                Task { await library.toggleFavorite(game) }
            }
            .labelStyle(.iconOnly).buttonStyle(.plain)
            .frame(width: 44, height: 44)
            .foregroundStyle(game.favorite && palette.isDark ? FadedBrand.sky : palette.secondary)
            .background {
                Circle().fill(palette.card).frame(width: 29, height: 29)
            }
            .contentShape(Rectangle()).padding(9)
            .accessibilityHint(game.title)
        }
        .fadedGlassSurface(radius: 20)
    }

    private func play(_ game: ArcadeGame) {
        guard FileManager.default.fileExists(atPath: ArcadeStorage.shared.rom(game).path) else {
            missingGame = game
            return
        }
        playing = game
        Task { await library.played(game) }
    }

    private func refreshLibrary() async {
        guard !library.importing else {
            loadingLibrary = false
            return
        }
        loadingLibrary = library.games.isEmpty
        await library.refresh()
        loadingLibrary = false
    }
}

struct ArcadeCredits: View {
    @Environment(\.dismiss) private var dismiss
    @State private var notices = "Indlæser licenser …"
    var body: some View {
        NavigationStack {
            ScrollView { Text(notices).font(.footnote).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
                .navigationTitle("Open source").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Færdig") { dismiss() } } }
        }.task {
            if let url = Bundle.main.url(forResource: "ArcadeNotices", withExtension: "txt"), let text = try? String(contentsOf: url, encoding: .utf8) { notices = text }
            else { notices = "Licenserne kunne ikke indlæses." }
        }
    }
}
