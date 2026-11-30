import SwiftUI
import UniformTypeIdentifiers

struct ArcadeView: View {
    let onBack: () -> Void
    @Environment(\.fadedPalette) private var palette
    @ObservedObject private var library = ArcadeLibrary.shared
    @State private var showImport = false
    @State private var showBrowser = false
    @State private var playing: ArcadeGame?
    @State private var query = ""
    @State private var favoritesOnly = false
    @State private var showCredits = false

    private var visibleGames: [ArcadeGame] {
        library.games.filter { (!favoritesOnly || $0.favorite) && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
            .sorted { ($0.lastPlayed ?? $0.imported) > ($1.lastPlayed ?? $1.imported) }
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 20) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Din lille arkade").font(.largeTitle.bold())
                            Text("Spil på din iPhone. Fortsæt, hvor du slap.").font(.callout)
                            Button("Find spil", systemImage: "globe") { showBrowser = true }.buttonStyle(.borderedProminent)
                        }
                        Image(systemName: "gamecontroller.fill").font(.system(size: 58)).accessibilityHidden(true)
                    }.padding(24).foregroundStyle(Color(red: 0.08, green: 0.12, blue: 0.22))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LinearGradient(colors: [Color(red: 0.68, green: 0.82, blue: 1), Color(red: 0.79, green: 0.74, blue: 0.98)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 26))
                    HStack {
                        Text("Mit bibliotek").font(.title2.bold())
                        Spacer()
                        Button("Importér", systemImage: "plus") { showImport = true }.disabled(library.importing)
                    }
                    HStack {
                        Image(systemName: "magnifyingglass")
                        TextField("Find et spil", text: $query).textFieldStyle(.plain)
                        Toggle(isOn: $favoritesOnly) { Label("Favoritter", systemImage: favoritesOnly ? "star.fill" : "star") }.toggleStyle(.button).labelStyle(.iconOnly)
                    }.padding(14).fadedGlassSurface(radius: 18)
                    if library.importing { ProgressView("Importerer spil …") }
                    if let notice = library.notice { Text(notice).font(.callout).foregroundStyle(palette.secondary) }
                    if library.games.isEmpty {
                        ContentUnavailableView("Dit første spil", systemImage: "gamecontroller", description: Text("Find et spil i browseren, eller importér en ROM fra Filer. GB, GBC, GBA, NES, SNES, Nintendo 64 og DS."))
                    } else if visibleGames.isEmpty { Text("Ingen spil matcher søgningen.").foregroundStyle(palette.secondary) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 14)], spacing: 16) {
                        ForEach(visibleGames) { game in
                            Button {
                                guard FileManager.default.fileExists(atPath: ArcadeStorage.shared.rom(game).path) else {
                                    library.notice = "Spilfilen mangler. Importér spillet igen fra Filer."; return
                                }
                                playing = game
                                Task { await library.played(game) }
                            } label: {
                                VStack(alignment: .leading, spacing: 10) {
                                    ZStack(alignment: .bottomLeading) {
                                        RoundedRectangle(cornerRadius: 20).fill(LinearGradient(colors: [.blue.opacity(0.55), .indigo.opacity(0.65)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                        Image(systemName: "gamecontroller.fill").font(.system(size: 52)).foregroundStyle(.white.opacity(0.8)).frame(maxWidth: .infinity, maxHeight: .infinity)
                                        Text(game.system.title).font(.caption.bold()).padding(12)
                                    }.aspectRatio(1, contentMode: .fit)
                                    Text(game.title).font(.headline).lineLimit(2)
                                    Label(game.lastPlayed == nil ? "Spil" : "Fortsæt", systemImage: "play.fill").font(.caption).foregroundStyle(palette.secondary)
                                }.foregroundStyle(palette.text)
                            }.buttonStyle(.plain).contextMenu {
                                Button(game.favorite ? "Fjern fra favoritter" : "Føj til favoritter", systemImage: "star") { Task { await library.toggleFavorite(game) } }
                            }
                        }
                    }
                    Text("Spilmotorer fra Delta · Redigering af gamingklip findes i Klip i bundhjulet.").font(.footnote).foregroundStyle(palette.secondary)
                }.padding(FadedSpacing.edge)
            }.background { FadedBackground() }.foregroundStyle(palette.text)
                .navigationTitle("Arkade").navigationBarBackButtonHidden(true).toolbarBackground(.hidden, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Tilbage", systemImage: "chevron.left", action: onBack) }
                    ToolbarItem(placement: .topBarTrailing) { Button("Om Arkade", systemImage: "info.circle") { showCredits = true } }
                }
        }
        .task { await library.refresh() }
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
