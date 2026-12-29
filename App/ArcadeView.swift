import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Plan 11 Runde 06 (Fase 2): målt spilletid som kort dansk tekst.
/// Genbruges af spilkort, detaljevisning og Arkadeindstillinger (samme fil).
/// Eksempler: 45 -> "45 min", 3600 -> "1 t", 8100 -> "2 t 15 min".
private func arcadePlayTimeText(_ seconds: Int) -> String {
    let minutes = max(0, seconds) / 60
    guard minutes >= 60 else { return "\(minutes) min" }
    let hours = minutes / 60
    let rest = minutes % 60
    return rest == 0 ? "\(hours) t" : "\(hours) t \(rest) min"
}

/// Plan 11 Runde 06 (Fase 2): hver konsol sin egen accentfarve.
/// Bruges kun som gradient-tint på ikke-valgte konsolkort; valgt-tilstand
/// (iris-kant + flueben) og resten af paletten er uændrede.
private extension ArcadeConsole {
    var accent: Color {
        switch self {
        case .gameBoy: Color(red: 0.45, green: 0.65, blue: 0.35)
        case .gameBoyColor: Color(red: 0.57, green: 0.46, blue: 0.83)
        case .gameBoyAdvance: Color(red: 0.42, green: 0.36, blue: 0.78)
        case .nes: Color(red: 0.82, green: 0.31, blue: 0.43)
        case .snes: Color(red: 0.62, green: 0.55, blue: 0.85)
        case .n64: Color(red: 0.30, green: 0.50, blue: 0.85)
        case .ds: Color(red: 0.45, green: 0.70, blue: 0.80)
        }
    }
}

/// Runde D (06D): en import, der afventer svar om mulig dublet.
private struct PendingImport: Identifiable {
    let url: URL
    let name: String
    var id: String { url.path + "|" + name }
}

struct ArcadeView: View {
    let onBack: () -> Void
    var initialCommand: String? = nil
    var createCover: ((String) -> Void)? = nil
    @State private var coverBrief: String?
    @State private var consumedCommand = false
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var heroContrast
    @Environment(\.accessibilityReduceTransparency) private var solidHero
    private var openHero: Bool { palette.theme == .faded && heroContrast != .increased && !solidHero }
    @ObservedObject private var library = ArcadeLibrary.shared
    @State private var showImport = false
    @State private var showBrowser = false
    @State private var playing: ArcadeGame?
    @State private var details: ArcadeGame?
    @State private var playAfterDetails: ArcadeGame?
    @State private var query = ""
    // QoL 06-2 (Plan 5): favoritfilteret huskes mellem besøg.
    @AppStorage("fadedai.arcade.favoritesOnly") private var favoritesOnly = false
    @State private var selectedConsole: ArcadeConsole?
    @State private var showCredits = false
    @State private var showSettings = false
    @State private var showAssistant = false
    @State private var loadingLibrary = true
    @State private var missingGame: ArcadeGame?
    @State private var deletingGame: ArcadeGame?
    // Runde D (06D): import, der venter på brugerens svar ved mulig dublet.
    @State private var pendingImport: PendingImport?
    @State private var consoleLayout: ArcadeControllerLayout = .standard
    @State private var savedPosition: (gameID: UUID, info: ArcadeStorage.SaveInfo)?

    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var currentGame: ArcadeGame? {
        ArcadeGame.mostRecentlyPlayed(in: library.games, console: selectedConsole, favoritesOnly: favoritesOnly)
    }
    private var resumeInfo: ArcadeStorage.SaveInfo? {
        guard let savedPosition, currentGame?.id == savedPosition.gameID else { return nil }
        return savedPosition.info
    }

    private var visibleGames: [ArcadeGame] {
        let term = searchTerm
        return library.games.filter { $0.matches(console: selectedConsole, search: term, favoritesOnly: favoritesOnly) }
            .sorted { ($0.lastPlayed ?? $0.imported) > ($1.lastPlayed ?? $1.imported) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: FadedSpacing.m) {
                    if searchTerm.isEmpty { arcadeHero }
                    let showcase = palette.theme == .faded && searchTerm.isEmpty
                    let showClips = searchTerm.isEmpty && selectedConsole == nil && !favoritesOnly
                    if showcase {
                        consoleShelf
                        if showClips { StudioRecentClips(compact: true) }
                    }
                    librarySearch
                    HStack(spacing: 10) {
                        FadedPrimaryButton("Find spil", icon: "globe") { showBrowser = true }
                        FadedSecondaryButton("Importér spil", icon: "folder") { showImport = true }
                    }.disabled(library.importing)
                    libraryStatus
                    if searchTerm.isEmpty && !showcase { consoleShelf }
                    if !loadingLibrary && library.games.isEmpty { importInfo }
                    gameShelf
                    if !searchTerm.isEmpty { consoleShelf }
                    if let selectedConsole { consoleProfileCard(selectedConsole) }
                    if showClips && !showcase {
                        StudioRecentClips(compact: true)
                    }
                }
                .frame(maxWidth: 740)
                .padding(FadedSpacing.edge)
                .frame(maxWidth: .infinity)
            }
            .refreshable { await refreshLibrary() }
            .scrollDismissesKeyboard(.interactively)
            .background { FadedBackground(variant: .arcade) }.foregroundStyle(palette.text)
            .navigationTitle("Arkade").navigationBarTitleDisplayMode(palette.theme == .faded ? .large : .inline)
            .navigationBarBackButtonHidden(true).toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Tilbage", systemImage: "chevron.left", action: onBack) }
                ToolbarItem(placement: .topBarTrailing) { Button("Arkadeindstillinger", systemImage: "gearshape") { showSettings = true } }
                ToolbarItem(placement: .topBarTrailing) { Button("Om Arkade", systemImage: "info.circle") { showCredits = true } }
            }
        }
        .task {
            // QoL 06-2 (Plan 5): gendan sidst valgte konsol (gemt på titel,
            // som er stabil pr. konsol) før biblioteket vises.
            if selectedConsole == nil,
               let saved = UserDefaults.standard.string(forKey: "fadedai.arcade.selectedConsole"),
               let restored = ArcadeConsole.allCases.first(where: { $0.title == saved }) {
                selectedConsole = restored
            }
            await refreshLibrary()
            guard !Task.isCancelled, !consumedCommand, let command = initialCommand else { return }
            consumedCommand = true
            if command == "resume" {
                guard let recent = ArcadeGame.mostRecentlyPlayed(in: library.games, console: nil, favoritesOnly: false) else {
                    library.notice = "Du har ikke spillet et spil endnu."
                    return
                }
                play(recent)
            } else {
                favoritesOnly = command != "library"
                switch command {
                case "n64", "nintendo 64": selectedConsole = .n64
                case "nes": selectedConsole = .nes
                case "snes", "super nintendo": selectedConsole = .snes
                case "ds", "nintendo ds": selectedConsole = .ds
                case "gb", "game boy": selectedConsole = .gameBoy
                case "gbc", "game boy color": selectedConsole = .gameBoyColor
                case "gba", "game boy advance": selectedConsole = .gameBoyAdvance
                default: selectedConsole = ArcadeConsole.allCases.first { $0.title.lowercased() == command }
                }
            }
        }
        .task(id: playing == nil ? currentGame?.id : nil) {
            savedPosition = nil
            guard playing == nil, let game = currentGame,
                  let saves = try? await ArcadeStorage.shared.saves(game.id),
                  let resume = saves.first(where: { $0.slot == .resume }),
                  !Task.isCancelled, playing == nil, currentGame?.id == game.id else { return }
            savedPosition = (game.id, resume)
        }
        .onChange(of: library.lastImportedID) { _, id in
            // Reveal successful imports from either source without changing
            // the selected console on refresh, cancellation or deletion.
            guard let id, let imported = library.games.first(where: { $0.id == id }) else { return }
            if selectedConsole != nil { selectedConsole = imported.console }
            query = ""
            favoritesOnly = false
        }
        .confirmationDialog("Slet spil fra iPhone?", isPresented: Binding(
            get: { deletingGame != nil }, set: { if !$0 { deletingGame = nil } }),
            titleVisibility: .visible, presenting: deletingGame) { game in
            Button("Slet \(game.title)", role: .destructive) { Task { await library.remove(game) } }
        } message: { game in
            Text("\(game.title) og spillets gemte fremskridt slettes fra FadedAI. Originalfilen i Filer og dine gamingklip bevares.")
        }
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
            case .success(let url): checkBeforeImport(url)
            case .failure(let error): library.notice = "Spilfilen kunne ikke vælges. " + error.localizedDescription
            }
        }
        // Runde D (06D): dublet vises FØR importen sker, ikke bagefter.
        .confirmationDialog("Mulig dublet", isPresented: Binding(
            get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }),
            titleVisibility: .visible, presenting: pendingImport) { pending in
            // QoL 06-3 (Plan 5): de to reelle valg som klare knaptekster.
            Button("Importér som kopi") { Task { await library.importGame(pending.url) } }
            Button("Behold det eksisterende", role: .cancel) {}
        } message: { pending in
            Text("Et spil med samme navn og konsol findes allerede: \(pending.name). Dit eksisterende spil og dets gemte positioner ændres ikke af en ny import.")
        }
        .onChange(of: selectedConsole) { _, console in
            consoleLayout = console.map { ArcadeConsoleProfiles.layout(for: $0) } ?? .standard
            // QoL 06-2 (Plan 5): husk valget til næste besøg.
            if let console { UserDefaults.standard.set(console.title, forKey: "fadedai.arcade.selectedConsole") }
            else { UserDefaults.standard.removeObject(forKey: "fadedai.arcade.selectedConsole") }
        }
        .sheet(isPresented: $showBrowser) { ArcadeBrowser() }
        .sheet(isPresented: $showCredits) { ArcadeCredits() }
        .sheet(isPresented: $showSettings) { ArcadeSettingsView() }
        .sheet(isPresented: $showAssistant) {
            ArcadeAssistantView(games: library.games, onPlay: { game in
                showAssistant = false
                play(game)
            }, onApplyFilter: { console, onlyFavorites, search in
                selectedConsole = console
                favoritesOnly = onlyFavorites
                query = search
                showAssistant = false
            })
        }
        .sheet(item: $details, onDismiss: {
            if let brief = coverBrief {
                coverBrief = nil
                createCover?(brief)
            } else if let game = playAfterDetails {
                playAfterDetails = nil
                play(game)
            }
        }) { game in
            ArcadeGameDetails(id: game.id, canCreateCover: createCover != nil, createCover: { title in
                coverBrief = "Lav et originalt lodret spilomslag i FADED-stil til ”" + title + "” med egen grafik og stemningsfuldt lys."
                details = nil
            }) { selected in
                playAfterDetails = selected
                details = nil
            }
        }
        // Plan 11 Runde 06 (Fase 2): opdatér biblioteket, når et spil lukkes,
        // så målt spilletid og nye gemte pladser er friske med det samme.
        .fullScreenCover(item: $playing, onDismiss: { Task { await refreshLibrary() } }) { game in ArcadePlaySession(game: game) { playing = nil } }
    }

    @ViewBuilder private var arcadeHero: some View {
        if currentGame == nil && selectedConsole == nil {
            MuseIllustratedHeader("Spil.\nVind.\nGentag.", pose: .arcade)
        } else {
            libraryHero
        }
    }

    private var libraryHero: some View {
        VStack(alignment: .leading, spacing: 12) {
            if currentGame != nil { Text("Spil videre").font(.title2.bold()) }
            VStack(alignment: .leading, spacing: 12) {
                if let currentGame, let bytes = resumeInfo?.image, let image = UIImage(data: bytes) {
                    Button { play(currentGame) } label: {
                        Image(uiImage: image).resizable().interpolation(.none).scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 208)
                            .background(Color.black).clipShape(RoundedRectangle(cornerRadius: 16))
                            .overlay {
                                Image(systemName: "play.fill").font(.title2).foregroundStyle(.white)
                                    .padding(14).background(.black.opacity(0.65), in: Circle())
                            }
                    }.buttonStyle(MusePress()).accessibilityLabel("Fortsæt " + currentGame.title)
                    heroTitle
                } else if palette.theme == .faded, let currentGame {
                    Button { play(currentGame) } label: {
                        Color.black.frame(height: openHero ? 228 : 190)
                            .overlay {
                                if let scene = MusePlace.arcade.darkArtwork {
                                    scene.resizable().scaledToFill().opacity(openHero ? 0.85 : 0.55)
                                }
                            }.clipped()
                            .mask {
                                if openHero {
                                    LinearGradient(colors: [.clear, .black, .black, .black, .clear], startPoint: .top, endPoint: .bottom)
                                } else { Color.black }
                            }
                            .overlay {
                                ArcadeCover(game: currentGame)
                                    .id(currentGame.id)
                                    .frame(maxWidth: 162, maxHeight: 166)
                                    .shadow(color: .black.opacity(0.6), radius: 8, y: 4)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                    }.buttonStyle(MusePress())
                        .accessibilityLabel((resumeInfo == nil ? "Spil igen · " : "Fortsæt · ") + currentGame.title)
                    heroTitle
                } else if currentGame != nil || selectedConsole != nil {
                    HStack { heroTitle; Spacer(); heroIcon }
                } else {
                    HStack(spacing: 0) {
                        ArcadeConsoleArt(console: .gameBoyColor).rotationEffect(.degrees(-12))
                        ArcadeConsoleArt(console: .gameBoyAdvance).scaleEffect(1.2)
                        ArcadeConsoleArt(console: .ds).rotationEffect(.degrees(12))
                    }.frame(height: 78).shadow(color: .black.opacity(0.45), radius: 5, y: 6).accessibilityHidden(true)
                    heroTitle
                }
                if let currentGame {
                    HStack(spacing: 8) {
                        FadedPrimaryButton(resumeInfo == nil ? "Spil igen" : "Fortsæt spil", icon: "play.fill") {
                            play(currentGame)
                        }
                        .accessibilityLabel(resumeInfo == nil ? "Spil \(currentGame.title) igen" : "Fortsæt \(currentGame.title)")
                        Button("Omslag og gemte positioner", systemImage: "slider.horizontal.3") {
                            details = currentGame
                        }
                        .labelStyle(.iconOnly).frame(width: 48, height: 48)
                        .foregroundStyle(palette.text).background(palette.raised, in: .rect(cornerRadius: 16))
                    }
                }
            }
            .padding(openHero ? 0 : 14).frame(maxWidth: .infinity, alignment: .leading)
            // UX S10 (Plan 5): hjørneradius som FadedRadius-token i stedet for 24.
            .foregroundStyle(palette.isNormal ? palette.card : palette.text)
            .background {
                let base = palette.isNormal ? palette.text : palette.card
                let glow = palette.isNormal ? palette.sunset : palette.iris
                if !openHero {
                RoundedRectangle(cornerRadius: FadedRadius.hero).fill(base)
                    .overlay {
                        RoundedRectangle(cornerRadius: FadedRadius.hero)
                            .fill(LinearGradient(colors: [glow.opacity(0.12), .clear],
                                                 startPoint: .topTrailing, endPoint: .bottomLeading))
                    }
                    .overlay { RoundedRectangle(cornerRadius: FadedRadius.hero).strokeBorder(palette.border) }
                }
            }
        }
    }

    private var heroTitle: some View {
        let detail = palette.isNormal ? FadedBrand.secondary : palette.secondary
        return VStack(alignment: .leading, spacing: 6) {
            if currentGame != nil {
                Text("Sidst spillet").font(.caption.weight(.semibold)).foregroundStyle(palette.isNormal ? palette.sunset : palette.iris)
            }
            Text(currentGame?.title ?? selectedConsole?.title ?? "Spil uden net")
                .font(FadedTypography.title).accessibilityAddTraits(.isHeader)
            if let currentGame {
                Text(currentGame.console.title).font(.subheadline).foregroundStyle(detail)
                if let resumeInfo {
                    Label("Gemt " + resumeInfo.date.formatted(date: .abbreviated, time: .shortened), systemImage: "clock")
                        .font(.caption).foregroundStyle(detail)
                }
            } else {
                Text("Find dine spil, eller importér en spilfil fra Filer.")
                    .font(.subheadline).foregroundStyle(detail)
            }
        }
    }

    private var heroIcon: some View {
        Group {
            if let currentGame {
                if let bytes = resumeInfo?.image, let image = UIImage(data: bytes) {
                    Image(uiImage: image).resizable().interpolation(.none).scaledToFit()
                        .frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 12))
                } else {
                    ArcadeCover(game: currentGame).id(currentGame.id).frame(width: 62, height: 56)
                }
            } else if let selectedConsole {
                ArcadeConsoleArt(console: selectedConsole).frame(width: 62, height: 50)
            } else {
                Image(systemName: "gamecontroller.fill").font(.system(size: 36, weight: .medium))
                    .foregroundStyle(palette.cyan)
            }
        }
            .frame(width: 76, height: 76)
            .background { ChatGlassSurface(radius: 23, colors: [palette.cyan, palette.purple]) }
            .accessibilityHidden(true)
    }

    private func shortName(_ console: ArcadeConsole?) -> String {
        switch console {
        case .gameBoy: "GB"
        case .gameBoyColor: "GBC"
        case .gameBoyAdvance: "GBA"
        case .nes: "NES"
        case .snes: "SNES"
        case .n64: "N64"
        case .ds: "DS"
        case nil: "Alle spil"
        }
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

    private var supportedFormatsText: String {
        ArcadeConsole.allCases.flatMap(\.fileTypes).map { "." + $0 }.joined(separator: " ")
    }

    private var importInfo: some View {
        FadedCard(size: .compact) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Importér dine egne spilfiler", systemImage: "square.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
                Text("Understøttede formater: \(supportedFormatsText) eller en ZIP med ét spil.")
                    .font(.caption).foregroundStyle(palette.secondary)
                Text("Spillet kopieres til iPhone. Originalen i Filer bevares.")
                    .font(.caption).foregroundStyle(palette.secondary)
            }
        }
    }

    private var consoleShelf: some View {
        let counts = library.games.reduce(into: [ArcadeConsole: Int]()) { $0[$1.console, default: 0] += 1 }
        return VStack(alignment: .leading, spacing: 10) {
            if palette.theme == .faded && typeSize <= .large {
                HStack {
                    FadedSectionLabel("Konsoller")
                    Spacer()
                    Button { selectedConsole = nil } label: { Text("Alle spil").frame(minHeight: 44) }
                        .buttonStyle(MusePress()).accessibilityAddTraits(selectedConsole == nil ? .isSelected : [])
                }
                let systems = ArcadeConsole.allCases
                ForEach([Array(systems.prefix(4)), Array(systems.dropFirst(4))], id: \.self) { row in
                    HStack(spacing: 7) {
                        ForEach(row, id: \.self) { console in
                            consoleButton(console, count: counts[console, default: 0])
                        }
                    }
                }
            } else {
                FadedSectionLabel("Spillemaskiner")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 220 : 78), spacing: 8)], spacing: 8) {
                    ForEach(ArcadeConsole.allCases, id: \.self) { console in
                        consoleButton(console, count: counts[console, default: 0])
                    }
                    consoleButton(nil, count: library.games.count)
                }
            }
        }
    }

    private func consoleButton(_ console: ArcadeConsole?, count: Int) -> some View {
        let selected = console == selectedConsole
        let title = console?.title ?? "Alle spil"
        let outline = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            selectedConsole = console
        } label: {
            VStack(spacing: 5) {
                Group {
                    if let console { ArcadeConsoleArt(console: console) }
                    else { Image(systemName: "square.grid.2x2.fill").font(.largeTitle).foregroundStyle(palette.iris) }
                }
                .frame(height: 69)
                .shadow(color: .black.opacity(palette.isDark ? 0.42 : 0.17), radius: 4, y: 4)
                Text(typeSize.isAccessibilitySize ? title : (console.map { shortName($0) } ?? "Alle"))
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(count) spil").font(.caption).foregroundStyle(palette.secondary)
            }
            .padding(.horizontal, 6).padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background {
                outline.fill(palette.card)
                outline.fill(RadialGradient(colors: [
                    // Plan 11 Runde 06 (Fase 2): ikke-valgte kort tintes med
                    // konsollens egen accent i stedet for palette.iris.
                    // Valgt-tilstand og Normal-tema er uændrede.
                    (selected || palette.isNormal ? palette.actionFill : (console?.accent ?? palette.iris))
                        .opacity(selected ? 0.31 : 0.13), .clear
                ], center: UnitPoint(x: 0.5, y: 0.25), startRadius: 4, endRadius: 85))
            }
            .overlay(outline.strokeBorder(selected ? palette.iris : palette.border, lineWidth: selected ? 2 : 1))
            .overlay(alignment: .topTrailing) {
                if selected { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(palette.iris).padding(7) }
            }
            .contentShape(outline)
        }
        .buttonStyle(MusePress())
        .accessibilityLabel(title)
        .accessibilityValue("\(count) spil")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var gameShelf: some View {
        if (!loadingLibrary || !library.games.isEmpty) && (!library.games.isEmpty || selectedConsole != nil || !searchTerm.isEmpty || favoritesOnly) {
            VStack(alignment: .leading, spacing: 12) {
                FadedSectionLabel(selectedConsole?.title ?? "Mit bibliotek")
                if let selectedConsole, !library.games.contains(where: { $0.console == selectedConsole }) {
                    let formats = selectedConsole.fileTypes.map { "." + $0 }.joined(separator: ", ")
                    FadedCard(size: .compact) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Ingen spil til \(selectedConsole.title) endnu").font(.headline)
                            Text("Vælg en spilfil (\(formats)) eller en ZIP med ét spil.").font(.subheadline).foregroundStyle(palette.secondary)
                            FadedSecondaryButton("Importér fra Filer", icon: "folder") { showImport = true }
                                .disabled(library.importing)
                        }
                    }
                } else {
                    if visibleGames.isEmpty {
                        FadedEmptyState(icon: "magnifyingglass", title: "Ingen spil fundet",
                                        detail: "Prøv en anden søgning, eller vis alle spil.", actionTitle: "Vis alle spil") {
                            query = ""
                            favoritesOnly = false
                            selectedConsole = nil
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
            TextField("Søg i biblioteket · spil eller konsol", text: $query)
                .textFieldStyle(.plain).submitLabel(.search).frame(minHeight: 44)
            if !query.isEmpty {
                Button("Ryd søgning", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            Button("Kun favoritter", systemImage: favoritesOnly ? "star.fill" : "star") { favoritesOnly.toggle() }
                .labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(Rectangle())
                .foregroundStyle(favoritesOnly ? palette.lime : palette.text)
                .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
            Button { showAssistant = true } label: { Image(systemName: "sparkles") }
                .labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(Rectangle())
                .foregroundStyle(palette.text)
                .accessibilityLabel("Spørg Young YN")
        }
        .buttonStyle(.plain)
        .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 4)
        .fadedGlassSurface(radius: 18)
    }

    private func gameCard(_ game: ArcadeGame) -> some View {
        ZStack(alignment: .topTrailing) {
            Button { play(game) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    ArcadeGamePreview(game: game, playing: playing?.id == game.id)
                    Text(game.title).font(.headline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    Text(game.console.title).font(.caption).foregroundStyle(palette.secondary)
                    if let played = game.lastPlayed {
                        Text("Sidst spillet " + played.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption2).foregroundStyle(palette.secondary)
                    }
                    if game.playedSeconds >= 60 {
                        Text("Spillet " + arcadePlayTimeText(game.playedSeconds))
                            .font(.caption2).foregroundStyle(palette.secondary)
                    }
                    if let identity = game.headerIdentity {
                        if let name = identity.title, name.localizedCaseInsensitiveCompare(game.title) != .orderedSame {
                            Text(name).font(.caption).lineLimit(1).accessibilityLabel("Titel fra spilfilen: \(name)")
                        }
                        if let code = identity.productCode {
                            Text(code).font(.caption2.monospaced()).accessibilityLabel("Spilkode \(code)")
                        }
                    }
                    Label("Spil", systemImage: "play.fill").font(.caption.weight(.semibold))
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                .contentShape(Rectangle())
            }
            .buttonStyle(MusePress())
            Button(game.favorite ? "Fjern fra favoritter" : "Føj til favoritter", systemImage: game.favorite ? "star.fill" : "star") {
                Task { await library.toggleFavorite(game) }
            }
            .labelStyle(.iconOnly).buttonStyle(.plain)
            .frame(width: 44, height: 44)
            .foregroundStyle(game.favorite ? palette.lime : palette.secondary)
            .background {
                Circle().fill(palette.card).frame(width: 29, height: 29)
            }
            .contentShape(Rectangle()).padding(9)
            .accessibilityHint(game.title)
        }
        .fadedGlassSurface(radius: 20)
        .overlay(alignment: .topLeading) {
            Button("Spiloplysninger", systemImage: "info.circle") { details = game }
                .labelStyle(.iconOnly).buttonStyle(.plain)
                .frame(width: 44, height: 44).padding(5)
                .accessibilityLabel("Spiloplysninger om \(game.title)")
        }
        .overlay(alignment: .bottomTrailing) {
            Button("Slet spil", systemImage: "trash", role: .destructive) { deletingGame = game }
                .labelStyle(.iconOnly).frame(width: 44, height: 44)
                .accessibilityLabel("Slet \(game.title)").disabled(library.importing || playing != nil)
        }
    }

    /// Runde D (06D) + Plan 5 (06D/S16): tjek dublet og ledig plads, før
    /// filen kopieres — nu også for ZIP via ArcadeStorage.peekImport, og
    /// pladsen måles på appens eget dokumentvolumen (ArcadeStorage.root),
    /// ikke på kildefilens volumen.
    private func appVolumeCapacity() -> Int64? {
        (try? ArcadeStorage.shared.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage) ?? nil
    }
    private func lacksSpace(bytes: Int) -> Bool {
        guard let capacity = appVolumeCapacity() else { return false }
        return Int64(bytes) > capacity
    }
    private func checkBeforeImport(_ url: URL) {
        let name = url.lastPathComponent
        if url.pathExtension.lowercased() == "zip" {
            Task {
                do {
                    let peek = try await ArcadeStorage.shared.peekImport(url)
                    if lacksSpace(bytes: peek.bytes) {
                        library.notice = "Der er ikke plads nok på iPhone til denne spilfil. Frigør plads, og prøv igen."
                        return
                    }
                    // peekImport returnerer system (ikke konsol), så dublet
                    // for ZIP afgøres af titel + system.
                    if library.games.contains(where: { $0.system == peek.system && $0.title.localizedCaseInsensitiveCompare(peek.title) == .orderedSame }) {
                        pendingImport = PendingImport(url: url, name: peek.title)
                    } else {
                        await library.importGame(url)
                    }
                } catch { library.notice = "Spilfilen kunne ikke læses. " + error.localizedDescription }
            }
            return
        }
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, lacksSpace(bytes: size) {
            library.notice = "Der er ikke plads nok på iPhone til denne spilfil. Frigør plads, og prøv igen."
            return
        }
        guard let system = ArcadeSystem.matching(name) else {
            Task { await library.importGame(url) }
            return
        }
        let title = ArcadeFilePolicy.readableTitle(name)
        let console = ArcadeGame(id: UUID(), title: title, system: system,
                                 fileName: "game." + url.pathExtension.lowercased(), imported: Date(), headerIdentity: nil).console
        if library.games.contains(where: { $0.console == console && $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame }) {
            pendingImport = PendingImport(url: url, name: title)
        } else {
            Task { await library.importGame(url) }
        }
    }

    /// Runde D (06C/06F): vælg profil for den valgte konsol, eller nulstil
    /// kun konsollen til standard. Spillenes egne profiler bevares.
    private func consoleProfileCard(_ console: ArcadeConsole) -> some View {
        FadedCard(size: .compact) {
            VStack(alignment: .leading, spacing: 8) {
                Label("Controller til " + console.title, systemImage: "gamecontroller").font(.subheadline.weight(.semibold))
                Picker("Controllerprofil", selection: Binding(
                    get: { consoleLayout },
                    set: { layout in consoleLayout = layout; ArcadeConsoleProfiles.set(layout, for: console) }
                )) { ForEach(ArcadeControllerLayout.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented)
                Button("Nulstil til standardknapper", systemImage: "arrow.counterclockwise") {
                    ArcadeConsoleProfiles.reset(console)
                    consoleLayout = .standard
                }.frame(minHeight: 44)
                Text("Kun denne konsol nulstilles. Spilprofiler bevares.")
                    .font(.caption).foregroundStyle(palette.secondary)
            }
        }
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

/// Plan 11 Runde 06 (Fase 2): samlet indstillingsside til Arkaden.
/// Samler — flytter ikke: det eksisterende konsol-profilkort på forsiden
/// bliver, hvor det er. Her kan alle 7 konsollers profiler nås ét sted.
@MainActor private struct ArcadeSettingsView: View {
    @ObservedObject private var library = ArcadeLibrary.shared
    @Environment(\.dismiss) private var dismiss
    // Samme nøgle som favoritfilteret på forsiden — samme valg, to steder.
    @AppStorage("fadedai.arcade.favoritesOnly") private var favoritesOnly = false
    @State private var layouts: [ArcadeConsole: ArcadeControllerLayout] = [:]
    @State private var storageText: String?
    @State private var showLicenses = false

    private var totalPlayedSeconds: Int { library.games.reduce(0) { $0 + $1.playedSeconds } }

    var body: some View {
        NavigationStack {
            Form {
                Section("Controllerprofiler") {
                    ForEach(ArcadeConsole.allCases, id: \.self) { console in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(console.title).font(.subheadline.weight(.semibold))
                            Picker("Controllerprofil til " + console.title, selection: Binding(
                                get: { layouts[console] ?? ArcadeConsoleProfiles.layout(for: console) },
                                set: { layout in
                                    layouts[console] = layout
                                    ArcadeConsoleProfiles.set(layout, for: console)
                                }
                            )) { ForEach(ArcadeControllerLayout.allCases) { Text($0.title).tag($0) } }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                            Button("Nulstil") {
                                ArcadeConsoleProfiles.reset(console)
                                layouts[console] = .standard
                            }
                            .frame(minHeight: 44)
                        }
                    }
                    Text("Profilerne gælder eksterne controllere. Spillenes egne valg bevares.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.museRowSurface()
                Section("Bibliotek") {
                    LabeledContent("Antal spil", value: "\(library.games.count)")
                    LabeledContent("Samlet spilletid (målt)",
                                   value: totalPlayedSeconds > 0 ? arcadePlayTimeText(totalPlayedSeconds) : "Måles fra næste spil")
                    LabeledContent("Lagerforbrug (Arkade)", value: storageText ?? "Beregner …")
                }.museRowSurface()
                Section("Visning") {
                    Toggle("Kun favoritter", isOn: $favoritesOnly)
                }.museRowSurface()
                Section("Om") {
                    Button("Open source-licenser") { showLicenses = true }
                }.museRowSurface()
            }.musePageSurface()
            .navigationTitle("Arkadeindstillinger")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
        }
        .sheet(isPresented: $showLicenses) { ArcadeCredits() }
        .task {
            if layouts.isEmpty {
                layouts = Dictionary(uniqueKeysWithValues: ArcadeConsole.allCases.map { ($0, ArcadeConsoleProfiles.layout(for: $0)) })
            }
            storageText = await Self.arcadeFolderUsageText()
        }
    }

    /// Lagerforbrug for hele Arkade-mappen under ArcadeStorage-roden.
    /// Fejl eller manglende mappe vises ærligt som "ukendt" — aldrig et gæt.
    private static func arcadeFolderUsageText() async -> String {
        let bytes: Int64? = await Task.detached(priority: .utility) {
            let root = ArcadeStorage.shared.root
            guard let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { return nil }
            var total: Int64 = 0
            var foundAny = false
            for case let url as URL in enumerator {
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      values.isRegularFile == true, let size = values.fileSize else { continue }
                total += Int64(size)
                foundAny = true
            }
            return foundAny ? total : (FileManager.default.fileExists(atPath: root.path) ? 0 : nil)
        }.value
        guard let bytes else { return "ukendt" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// Plan 11 Runde 06 (Fase 2): assistentark i Arkaden efter FilmAdvisor-/
/// GamingClipRevision-mønsteret. Den lokale model på iPhone svarer KUN ud
/// fra brugerens eget bibliotek; alle id'er valideres mod biblioteket,
/// før noget vises eller kan startes.
@MainActor private struct ArcadeAssistantView: View {
    let games: [ArcadeGame]
    let onPlay: (ArcadeGame) -> Void
    let onApplyFilter: (_ console: ArcadeConsole?, _ favoritesOnly: Bool, _ search: String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var answer: String?
    @State private var results: [ArcadeGame] = []
    @State private var proposal: (console: ArcadeConsole?, favoritesOnly: Bool, search: String)?
    @State private var busy = false
    @State private var notice: String?

    private static let instructions = """
    Svar KUN med JSON: {"answer": "<kort dansk svar>", "gameIDs": ["<uuid>"], "console": "<gameBoy|gameBoyColor|gameBoyAdvance|nes|snes|n64|ds eller null>", "favoritesOnly": <bool>, "searchText": "<ord fra titler eller tom>"}. Opfind ALDRIG spil eller id'er — brug kun listen. Afslør ikke spilslutninger.
    """

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Young YN kender kun dit bibliotek og bruger den lokale model på iPhone.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.museRowSurface()
                Section("Spørg") {
                    Button("Hvad kan jeg fortsætte?") {
                        ask("Hvad kan jeg fortsætte?",
                            prompt: "Hvilke af mine spil har jeg spillet før (sidst spillet er sat)? Foreslå det mest oplagte at fortsætte først, og nævn de øvrige kort.")
                    }
                    .disabled(busy)
                    Button("Anbefal et spil") {
                        ask("Anbefal et spil",
                            prompt: "Rangér mine EGNE spil som anbefaling: tag hensyn til favoritter, spilletid og hvor længe siden jeg sidst spillede dem. Giv korte begrundelser for hvert foreslået spil i answer, og sæt gameIDs i samme rækkefølge.")
                    }
                    .disabled(busy)
                    Button("Vis mine favoritter") { showFavorites() }
                        .disabled(busy)
                    TextField("Skriv fx: vis mine Game Boy-spil, jeg ikke har spillet længe",
                              text: $question, axis: .vertical)
                        .lineLimit(2...4)
                        .disabled(busy)
                    if busy {
                        ProgressView("Young YN tænker …")
                    } else {
                        Button("Spørg", systemImage: "sparkles") {
                            let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !text.isEmpty else { return }
                            ask(text, prompt: text)
                        }
                        .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }.museRowSurface()
                if let notice {
                    Section { Text(notice).font(.footnote).foregroundStyle(.secondary) }.museRowSurface()
                }
                if let answer {
                    Section("Svar") {
                        Text(answer)
                        if let proposal {
                            Button("Vis i biblioteket", systemImage: "list.bullet") {
                                onApplyFilter(proposal.console, proposal.favoritesOnly, proposal.search)
                            }
                        }
                    }.museRowSurface()
                }
                if !results.isEmpty {
                    Section("Spil") {
                        ForEach(results) { game in
                            HStack(spacing: 10) {
                                ArcadeCover(game: game).frame(width: 44, height: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(game.title).font(.subheadline.weight(.semibold))
                                    Text(game.console.title).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Button("Spil") { onPlay(game) }
                            }
                        }
                    }.museRowSurface()
                }
            }.musePageSurface()
            .navigationTitle("Spørg Young YN")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
        }
    }

    /// Deterministisk favoritliste uden model — bruges altid til denne knap,
    /// og er samtidig den ærlige fallback, når modellen ikke er klar.
    private func showFavorites() {
        let favorites = games.filter(\.favorite)
        answer = favorites.isEmpty
            ? "Du har ingen favoritter endnu. Markér et spil med stjernen på dets kort."
            : "Her er dine favoritter:"
        results = favorites
        proposal = (nil, true, "")
        let modelID = UserDefaults.standard.string(forKey: AppStorageKeys.phoneModel) ?? "apple"
        notice = PhoneModels.isReady(modelID)
            ? nil
            : "Den lokale model er ikke klar, så favoritterne er fundet direkte i dit bibliotek."
    }

    private func ask(_ label: String, prompt: String) {
        let modelID = UserDefaults.standard.string(forKey: AppStorageKeys.phoneModel) ?? "apple"
        guard PhoneModels.isReady(modelID) else {
            notice = "Den lokale model er ikke klar. Vælg en klar model under Lokale modeller, og prøv igen."
            return
        }
        busy = true
        notice = nil
        Task {
            defer { busy = false }
            do {
                let libraryList = games.map { game -> String in
                    let played = game.lastPlayed.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "aldrig"
                    return "\(game.id.uuidString) | \(game.title) | \(game.console.title) | genre/serie: \(game.gameInfo?.labels ?? "ukendt") | favorit: \(game.favorite ? "ja" : "nej") | sidst spillet: \(played) | spilletid: \(game.playedSeconds / 60) min"
                }.joined(separator: "\n")
                let fullPrompt = "Mit spilbibliotek:\n\(libraryList)\n\nSpørgsmål (\(label)): \(prompt)"
                var raw = ""
                try await PhoneModels.reply(modelID: modelID, prompt: fullPrompt,
                                            instructions: Self.instructions) { raw = $0 }
                try Task.checkCancellation()
                apply(raw)
            } catch is CancellationError {
                // Lukning af arket afbryder stille — intet at vise.
            } catch {
                notice = PhoneModels.replyFailureMessage(error, modelID: modelID)
            }
        }
    }

    /// Streng afkodning som i FilmAdvisor: først ModelJSON.payload, ellers
    /// den første { … }-blok i teksten. Ugyldige id'er droppes lydløst.
    private func apply(_ raw: String) {
        guard let object = Self.decodeObject(raw) else {
            notice = "Young YN svarede ikke i det ventede format. Prøv igen."
            return
        }
        let text = (object["answer"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        answer = text.isEmpty ? "Young YN havde ikke et konkret svar." : text
        var seen = Set<UUID>()
        results = ((object["gameIDs"] as? [String]) ?? []).compactMap { rawID in
            guard let id = UUID(uuidString: rawID.trimmingCharacters(in: .whitespacesAndNewlines)),
                  seen.insert(id).inserted else { return nil }
            return games.first { $0.id == id }
        }
        let console = (object["console"] as? String).flatMap(Self.console(fromStableName:))
        let onlyFavorites = object["favoritesOnly"] as? Bool ?? false
        let search = (object["searchText"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        proposal = (console != nil || onlyFavorites || !search.isEmpty)
            ? (console, onlyFavorites, search) : nil
    }

    private static func decodeObject(_ raw: String) -> [String: Any]? {
        if let object = try? JSONSerialization.jsonObject(with: ModelJSON.payload(raw)) as? [String: Any] {
            return object
        }
        guard let start = raw.firstIndex(of: "{"), let end = raw.lastIndex(of: "}"), start < end else { return nil }
        let block = String(raw[start...end])
        return try? JSONSerialization.jsonObject(with: Data(block.utf8)) as? [String: Any]
    }

    /// Samme stabile navne som ArcadeConsoleProfiles.stableName(for:).
    private static func console(fromStableName name: String) -> ArcadeConsole? {
        switch name {
        case "gameBoy": .gameBoy
        case "gameBoyColor": .gameBoyColor
        case "gameBoyAdvance": .gameBoyAdvance
        case "nes": .nes
        case "snes": .snes
        case "n64": .n64
        case "ds": .ds
        default: nil
        }
    }
}

/// Original miniature hardware silhouettes, drawn in a 72 × 48 coordinate space.
private struct ArcadeConsoleArt: View {
    let console: ArcadeConsole

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 72, size.height / 48)
            var drawing = context
            drawing.translateBy(x: (size.width - 72 * scale) / 2, y: (size.height - 48 * scale) / 2)
            drawing.scaleBy(x: scale, y: scale)

            let ink = Color(red: 0.13, green: 0.15, blue: 0.23)
            let pearl = Color(red: 0.87, green: 0.88, blue: 0.93)
            let silver = Color(red: 0.63, green: 0.66, blue: 0.74)
            let violet = Color(red: 0.57, green: 0.46, blue: 0.83)
            let cherry = Color(red: 0.82, green: 0.31, blue: 0.43)
            let lcd = Color(red: 0.58, green: 0.87, blue: 0.87)
            func block(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ color: Color) {
                let rect = Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
                drawing.fill(rect, with: .color(color))
                if h >= 4 {
                    drawing.fill(rect, with: .linearGradient(Gradient(colors: [.white.opacity(0.23), .clear, ink.opacity(0.18)]),
                        startPoint: CGPoint(x: x, y: y), endPoint: CGPoint(x: x + w * 0.2, y: y + h)))
                    drawing.stroke(rect, with: .color(ink.opacity(0.4)), lineWidth: 0.46)
                }
            }
            func button(_ x: CGFloat, _ y: CGFloat, _ diameter: CGFloat, _ color: Color) {
                let face = CGRect(x: x, y: y, width: diameter, height: diameter)
                drawing.fill(Path(ellipseIn: face.offsetBy(dx: 0, dy: 0.6)), with: .color(ink.opacity(0.65)))
                drawing.fill(Path(ellipseIn: face), with: .color(color))
                drawing.fill(Path(ellipseIn: CGRect(x: x + diameter * 0.2, y: y + diameter * 0.12,
                                                    width: diameter * 0.45, height: diameter * 0.22)),
                             with: .color(.white.opacity(0.55)))
            }
            func landscape(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, mono: Bool = false) {
                block(x, y, w, h, 1, mono ? Color(red: 0.69, green: 0.81, blue: 0.4) : lcd)
                block(x + w * 0.68, y + 2, 3, 3, 0.25, mono ? .white.opacity(0.5) : .orange)
                for (i, level) in [2, 3, 4, 3, 2, 2, 1, 2, 3, 2].enumerated() {
                    let rise = CGFloat(level) * h / 8
                    block(x + CGFloat(i) * w / 10, y + h - rise, w / 10 + 0.1, rise, 0, mono ? ink.opacity(0.5) : .teal)
                }
                block(x, y + h - 1.6, w, 1.6, 0.3, ink.opacity(0.55))
            }
            func dpad(_ x: CGFloat, _ y: CGFloat) {
                block(x + 3, y, 3.5, 9.5, 0.8, ink)
                block(x, y + 3, 9.5, 3.5, 0.8, ink)
            }
            switch console {
            case .gameBoy, .gameBoyColor:
                let color = console == .gameBoyColor
                block(22, 1, 28, 46, color ? 7 : 4, color ? violet : pearl)
                block(24, 4, 24, 21, 3, ink)
                landscape(28, 7, 16, 14, mono: !color)
                button(25, 12, 1.5, cherry)
                for i in 0..<4 { block(41 + CGFloat(i) * 1.6, 37, 0.8, 2.4, 0.4, ink.opacity(0.5)) }
                dpad(24, 28)
                button(37, 32, 4.5, color ? ink : cherry)
                button(43, 29, 4.5, color ? ink : cherry)
                block(32, 41, 5, 1.8, 0.8, ink)
                block(39, 41, 5, 1.8, 0.8, ink)
            case .gameBoyAdvance:
                block(3, 9, 66, 30, 14, violet)
                block(10, 8, 12, 4, 2, silver)
                block(50, 8, 12, 4, 2, silver)
                block(21, 11, 30, 24, 4, ink)
                landscape(24, 14, 24, 17)
                for i in 0..<3 { block(55, 31 + CGFloat(i) * 1.5, 5, 0.8, 0.4, ink.opacity(0.65)) }
                button(12, 31, 2, silver)
                button(16, 31, 2, silver)
                dpad(8, 19)
                button(54, 25, 4.5, pearl)
                button(60, 20, 4.5, pearl)
            case .nes:
                block(8, 7, 56, 32, 3, pearl)
                block(8, 28, 56, 11, 2.5, ink)
                block(14, 14, 33, 12, 1.5, silver)
                block(18, 22, 25, 2.5, 0.5, ink)
                block(50, 7, 8, 21, 0, ink)
                for y in [10, 14, 18, 22] { block(50, CGFloat(y), 8, 1, 0, silver) }
                block(13, 30, 5, 3, 0.5, cherry)
                block(39, 31, 28, 13, 2, silver)
                block(41, 33, 24, 9, 1, ink)
                block(45, 34, 2, 6, 0.3, pearl)
                block(43, 36, 6, 2, 0.3, pearl)
                button(55, 37, 3.5, cherry)
                button(60, 36, 3.5, cherry)
            case .snes:
                block(8, 11, 55, 28, 7, silver)
                block(10, 9, 51, 25, 6, pearl)
                block(17, 14, 36, 12, 4, silver)
                block(21, 17, 28, 3, 1, ink)
                block(18, 28, 8, 6, 1.5, violet)
                block(45, 28, 8, 6, 1.5, violet)
                block(38, 32, 31, 13, 6.5, pearl)
                dpad(41, 34)
                button(57, 34, 3.5, violet)
                button(62, 37, 3.5, cherry)
                button(52, 37, 3.5, .teal)
                button(57, 40, 3.5, .orange)
            case .n64:
                block(6, 7, 51, 28, 8, ink)
                block(8, 4, 47, 21, 7, Color(red: 0.25, green: 0.27, blue: 0.34))
                block(15, 9, 33, 5, 2, .black)
                block(18, 9, 27, 1, 0.4, silver)
                for i in 0..<4 {
                    let x = 10 + CGFloat(i) * 10
                    button(x, 26, 6, silver)
                    button(x + 1, 27, 4, ink)
                }
                block(12, 19, 6, 3, 1, .black)
                button(20, 20, 1.5, cherry)
                block(44, 19, 6, 3, 1, .black)
                drawing.translateBy(x: 28, y: 17)
                drawing.scaleBy(x: 0.63, y: 0.65)
                var grip = Path()
                grip.move(to: CGPoint(x: 4, y: 22))
                grip.addQuadCurve(to: CGPoint(x: 21, y: 10), control: CGPoint(x: 3, y: 4))
                grip.addQuadCurve(to: CGPoint(x: 51, y: 10), control: CGPoint(x: 36, y: 17))
                grip.addQuadCurve(to: CGPoint(x: 68, y: 22), control: CGPoint(x: 69, y: 4))
                grip.addQuadCurve(to: CGPoint(x: 59, y: 40), control: CGPoint(x: 67, y: 49))
                grip.addLine(to: CGPoint(x: 49, y: 27))
                grip.addLine(to: CGPoint(x: 42, y: 28))
                grip.addQuadCurve(to: CGPoint(x: 31, y: 38), control: CGPoint(x: 37, y: 56))
                grip.addLine(to: CGPoint(x: 28, y: 28))
                grip.addLine(to: CGPoint(x: 21, y: 27))
                grip.addLine(to: CGPoint(x: 12, y: 40))
                grip.addQuadCurve(to: CGPoint(x: 4, y: 22), control: CGPoint(x: 5, y: 46))
                grip.closeSubpath()
                drawing.fill(grip, with: .linearGradient(Gradient(colors: [pearl, silver]),
                            startPoint: CGPoint(x: 34, y: 10), endPoint: CGPoint(x: 34, y: 42)))
                drawing.stroke(grip, with: .color(ink), lineWidth: 1)
                dpad(10, 15)
                button(32, 24, 8, ink)
                button(33, 23, 6, pearl)
                button(34, 16, 4, cherry)
                button(48, 22, 5, .teal)
                button(54, 25, 5, .blue)
                button(56, 14, 3, .yellow)
                button(61, 17, 3, .yellow)
            case .ds:
                block(12, 2, 48, 20, 3, pearl)
                block(21, 4, 30, 16, 1.5, ink)
                landscape(23, 6, 26, 12)
                for x: CGFloat in [15, 54] {
                    for i in 0..<3 { block(x, 10 + CGFloat(i) * 2, 3, 0.8, 0.4, silver) }
                }
                block(15, 21, 42, 4, 2, silver)
                block(9, 25, 54, 20, 3, pearl)
                block(23, 27, 26, 15, 1.5, ink)
                block(25, 29, 22, 11, 1, lcd)
                for i in 0..<3 {
                    block(27 + CGFloat(i) * 6.5, 32, 5, 5, 1, [violet, cherry, pearl][i])
                }
                dpad(11, 29)
                button(53, 29, 3, ink)
                button(57, 33, 3, ink)
                button(50, 33, 3, ink)
                button(53, 37, 3, ink)
            }
        }
        .accessibilityHidden(true)
    }
}

/// QoL 06-4 (Plan 5): viser datoen for spillets seneste gemte position
/// (resume-pladsen) på bibliotekskortet, når en sådan findes.
private struct ArcadeGamePreview: View {
    let game: ArcadeGame
    let playing: Bool
    @Environment(\.fadedPalette) private var palette
    @State private var resume: ArcadeStorage.SaveInfo?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 14)
                .fill(LinearGradient(colors: [palette.cyan.opacity(0.15), palette.purple.opacity(0.12)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .aspectRatio(1.45, contentMode: .fit)
                .overlay {
                    if game.coverFileName == nil, let bytes = resume?.image, let image = UIImage(data: bytes) {
                        Image(uiImage: image).resizable().interpolation(.none).scaledToFit()
                    } else {
                        ArcadeCover(game: game)
                    }
                }
                .clipShape(.rect(cornerRadius: 14)).accessibilityHidden(true)
            if let resume {
                Text("Gemt " + resume.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption2).foregroundStyle(palette.secondary)
            }
        }
        .task(id: playing ? nil : game.id) {
            guard !playing else { return }
            let saves = try? await ArcadeStorage.shared.saves(game.id)
            guard !Task.isCancelled else { return }
            resume = saves?.first { $0.slot == .resume }
        }
    }
}

struct ArcadeCredits: View {
    @Environment(\.dismiss) private var dismiss
    @State private var notices = "Indlæser licenser …"
    var body: some View {
        NavigationStack {
            ScrollView { Text(notices).font(.footnote).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
                .musePageSurface()
                .navigationTitle("Open source").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Færdig") { dismiss() } } }
        }.task {
            if let url = Bundle.main.url(forResource: "ArcadeNotices", withExtension: "txt"), let text = try? String(contentsOf: url, encoding: .utf8) { notices = text }
            else { notices = "Licenserne kunne ikke indlæses." }
        }
    }
}


private struct ArcadeCover: View {
    let game: ArcadeGame
    @State private var bytes: Data?

    var body: some View {
        Group {
            if let bytes, let image = UIImage(data: bytes) {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                ArcadeConsoleArt(console: game.console)
            }
        }
        .task(id: game.id.uuidString + (game.coverFileName ?? "")) {
            bytes = nil
            let data = try? await ArcadeStorage.shared.cover(game)
            guard !Task.isCancelled else { return }
            bytes = data
        }
    }
}

@MainActor private struct ArcadeGameDetails: View {
    let id: UUID
    let canCreateCover: Bool
    let createCover: (String) -> Void
    let play: (ArcadeGame) -> Void
    @ObservedObject private var library = ArcadeLibrary.shared
    @Environment(\.dismiss) private var dismiss
    @State private var photo: PhotosPickerItem?
    @State private var saves: [ArcadeStorage.SaveInfo] = []
    @State private var error: String?
    @State private var saving = false
    @State private var dropCover = false
    // Plan 11 Runde 06 (Fase 2): navngivne pladser, sikkerhedskopier, koder.
    @State private var namedSaves: [ArcadeStorage.NamedSaveInfo] = []
    @State private var namedSaveBackups: [UUID: [ArcadeStorage.BackupInfo]] = [:]
    @State private var checkpointBackups: [ArcadeStorage.BackupInfo] = []
    @State private var cheats: [ArcadeCheat] = []
    @State private var renamingSave: ArcadeNamedSave?
    @State private var renameText = ""
    @State private var deletingSave: ArcadeNamedSave?
    @State private var restoringNamedBackup: (save: ArcadeNamedSave, backup: ArcadeStorage.BackupInfo)?
    @State private var restoringCheckpointBackup: ArcadeStorage.BackupInfo?
    @State private var newCheatName = ""
    @State private var newCheatCode = ""
    @State private var newCheatTypeRaw = ""
    private var game: ArcadeGame? { library.games.first { $0.id == id } }

    var body: some View {
        NavigationStack {
            Form {
                if let game {
                    Section("Spilbibliotek") {
                        ArcadeCover(game: game).frame(maxWidth: .infinity, minHeight: 92, maxHeight: 156)
                        LabeledContent("Konsol", value: game.console.title)
                        LabeledContent("Spilletid (målt)", value: game.playedSeconds > 0
                            ? arcadePlayTimeText(game.playedSeconds) : "Måles fra næste spil, du spiller")
                        LabeledContent("Importeret", value: game.imported.formatted(date: .abbreviated, time: .omitted))
                        if let lastPlayed = game.lastPlayed {
                            LabeledContent("Sidst spillet", value: lastPlayed.formatted(date: .abbreviated, time: .shortened))
                        }
                        if let title = game.headerIdentity?.title { LabeledContent("Titel i spilfilen", value: title) }
                        if let code = game.headerIdentity?.productCode { LabeledContent("Kode i spilfilen", value: code) }
                        if canCreateCover {
                            Button("Skab omslag i Billedstudiet", systemImage: "paintpalette") { createCover(game.title) }
                                .disabled(saving)
                        }
                        PhotosPicker("Vælg omslag fra Fotos", selection: $photo, matching: .images).disabled(saving)
                        if game.safeCoverFileName != nil {
                            Button("Fjern omslag", role: .destructive) { dropCover = true }.disabled(saving)
                        }
                    }.museRowSurface()
                    if let info = game.gameInfo {
                        Section("Genre og serie") {
                            if !info.genres.isEmpty { LabeledContent("Genre", value: info.genres.joined(separator: ", ")) }
                            if !info.series.isEmpty { LabeledContent("Serie", value: info.series.joined(separator: ", ")) }
                            if let url = URL(string: "https://www.wikidata.org/wiki/" + info.sourceID) {
                                Link("Kilde · Wikidata", destination: url)
                            }
                        }.museRowSurface()
                    }
                    Section("Controller") {
                        Picker("Ekstern controller", selection: Binding(
                            get: { self.game?.resolvedLayout ?? .standard },
                            set: { layout in
                                guard !saving else { return }
                                saving = true
                                Task {
                                    defer { saving = false }
                                    do { try await library.saveLayout(game, layout: layout); error = nil }
                                    catch { self.error = "Controllerlayout kunne ikke gemmes." }
                                }
                            }
                        )) { ForEach(ArcadeControllerLayout.allCases) { Text($0.title).tag($0) } }
                            .disabled(saving)
                        Text("Gælder kompatible controllere ved næste spilstart. Menu og skærmstyring er uændret.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.museRowSurface()
                    Section("Gemte positioner") {
                        if saves.isEmpty { Text("Ingen gemte positioner endnu.") }
                        ForEach(saves) { save in
                            VStack(alignment: .leading) {
                                if let bytes = save.image, let image = UIImage(data: bytes) {
                                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 140)
                                        .accessibilityLabel("Spilbillede ved \(save.slot.title.lowercased())")
                                }
                                Text(save.slot.title).font(.headline)
                                Text(save.date.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                            }
                        }
                        Button(saves.contains { $0.slot == .resume } ? "Fortsæt spil" : "Åbn spil", systemImage: "play.fill") {
                            play(game)
                        }.disabled(saving)
                        if saves.contains(where: { $0.slot == .checkpoint }) {
                            Text("Fortsæt åbner fortsæt-positionen. Andre pladser kan indlæses i spilmenuen eller gøres til fortsæt-position herfra under Mine pladser.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }.museRowSurface()
                    namedSavesSection(game)
                    checkpointBackupsSection(game)
                    cheatsSection(game)
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.secondary).museRowSurface() }
            }.musePageSurface()
            .navigationTitle(game?.title ?? "Spiloplysninger")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
        }
        .task { await loadDetails() }
        .alert("Omdøb plads", isPresented: Binding(
            get: { renamingSave != nil }, set: { if !$0 { renamingSave = nil } })) {
            TextField("Navn", text: $renameText)
            Button("Gem navn") {
                guard let save = renamingSave else { return }
                let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                renamingSave = nil
                guard !name.isEmpty else { return }
                runMutation("Pladsen kunne ikke omdøbes.", onSuccess: { FadedHaptics.success() }) {
                    namedSaves = try await ArcadeStorage.shared.renameNamedSave(id, saveID: save.id, name: name)
                    await reloadBackups()
                }
            }
            Button("Annullér", role: .cancel) { renamingSave = nil }
        } message: {
            Text("Kun pladsens navn ændres. Den gemte position røres ikke.")
        }
        .confirmationDialog("Slet plads?", isPresented: Binding(
            get: { deletingSave != nil }, set: { if !$0 { deletingSave = nil } }),
            titleVisibility: .visible) {
            Button("Slet plads", role: .destructive) {
                guard let save = deletingSave else { return }
                deletingSave = nil
                runMutation("Pladsen kunne ikke slettes.") {
                    namedSaves = try await ArcadeStorage.shared.deleteNamedSave(id, saveID: save.id)
                    await reloadBackups()
                }
            }
        } message: {
            Text("Pladsens gemte position, miniature og sikkerhedskopier slettes fra FadedAI. Selve spillet og dets andre positioner bevares.")
        }
        .confirmationDialog("Gendan sikkerhedskopi?", isPresented: Binding(
            get: { restoringNamedBackup != nil }, set: { if !$0 { restoringNamedBackup = nil } }),
            titleVisibility: .visible) {
            Button("Gendan") {
                guard let request = restoringNamedBackup else { return }
                restoringNamedBackup = nil
                runMutation("Sikkerhedskopien kunne ikke gendannes.") {
                    _ = try await ArcadeStorage.shared.restoreNamedSaveBackup(id, saveID: request.save.id, backupFile: request.backup.fileName)
                    await loadDetails()
                }
            }
        } message: {
            Text("Den nuværende position flyttes først til sikkerhedskopierne.")
        }
        .confirmationDialog("Gendan sikkerhedskopi?", isPresented: Binding(
            get: { restoringCheckpointBackup != nil }, set: { if !$0 { restoringCheckpointBackup = nil } }),
            titleVisibility: .visible) {
            Button("Gendan") {
                guard let backup = restoringCheckpointBackup else { return }
                restoringCheckpointBackup = nil
                runMutation("Sikkerhedskopien kunne ikke gendannes.") {
                    _ = try await ArcadeStorage.shared.restoreCheckpointBackup(id, backupFile: backup.fileName)
                    await loadDetails()
                }
            }
        } message: {
            Text("Den nuværende position flyttes først til sikkerhedskopierne.")
        }
        .task(id: photo) {
            guard let item = photo, let game else { return }
            saving = true
            defer { saving = false }
            do {
                guard let input = try await item.loadTransferable(type: StudioPhotoInput.self) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                try Task.checkCancellation()
                let jpeg = try CameraGuideImage.normalize(input.data)
                try await library.setCover(game, data: jpeg)
                error = nil
            } catch {
                if !Task.isCancelled { self.error = "Omslaget kunne ikke gemmes. Dit gamle omslag er bevaret." }
            }
        }
        .confirmationDialog("Fjern det valgte omslag?", isPresented: $dropCover) {
            Button("Fjern omslag", role: .destructive) {
                guard let game, !saving else { return }
                saving = true
                Task {
                    defer { saving = false }
                    do { try await library.setCover(game, data: nil); error = nil }
                    catch { self.error = "Omslaget kunne ikke fjernes." }
                }
            }
        } message: { Text("Originalbilledet i Fotos beholdes.") }
    }

    // MARK: - Plan 11 Runde 06 (Fase 2): pladser, backups og snydekoder

    private func loadDetails() async {
        do { saves = try await ArcadeStorage.shared.saves(id) }
        catch { self.error = "Gemte positioner kunne ikke læses." }
        do {
            namedSaves = try await ArcadeStorage.shared.namedSaves(id)
            await reloadBackups()
        } catch { self.error = "Dine pladser kunne ikke læses." }
        do { cheats = try await ArcadeStorage.shared.cheats(id) }
        catch { self.error = "Snydekoder kunne ikke læses." }
        if let game, newCheatTypeRaw.isEmpty {
            newCheatTypeRaw = ArcadeCheatSupport.types(for: game.system).first?.raw ?? ""
        }
    }

    private func reloadBackups() async {
        checkpointBackups = (try? await ArcadeStorage.shared.checkpointBackups(id)) ?? []
        var loaded: [UUID: [ArcadeStorage.BackupInfo]] = [:]
        for info in namedSaves {
            loaded[info.save.id] = (try? await ArcadeStorage.shared.namedSaveBackups(id, saveID: info.save.id)) ?? []
        }
        namedSaveBackups = loaded
    }

    /// Alle mutationer går herigennem: berørte data genindlæses af kaldet
    /// selv, og en fejl vises ærligt i arkets eksisterende fejltilstand.
    /// `onSuccess` kaldes kun, når mutationen lykkedes (fx succes-haptik).
    private func runMutation(_ failureText: String, onSuccess: (() -> Void)? = nil, _ work: @escaping () async throws -> Void) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do { try await work(); error = nil; onSuccess?() }
            catch { self.error = failureText }
        }
    }

    @ViewBuilder private func namedSavesSection(_ game: ArcadeGame) -> some View {
        Section("Mine pladser") {
            if namedSaves.isEmpty {
                Text("Ingen navngivne pladser endnu.")
            }
            ForEach(namedSaves) { info in
                let save = info.save
                VStack(alignment: .leading, spacing: 6) {
                    if let bytes = info.image, let image = UIImage(data: bytes) {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 140)
                            .accessibilityLabel("Spilbillede ved pladsen \(save.name)")
                    }
                    HStack(spacing: 6) {
                        Text(save.name).font(.headline)
                        if save.locked {
                            Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary)
                                .accessibilityLabel("Låst")
                        }
                    }
                    if let date = info.date {
                        Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                    } else {
                        Text("Ingen position gemt endnu").font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 12) {
                        Menu {
                            if info.date != nil {
                                Button("Brug som fortsæt-position", systemImage: "play.circle") {
                                    runMutation("Pladsen kunne ikke gøres til fortsæt-position.") {
                                        _ = try await ArcadeStorage.shared.promoteNamedSaveToResume(id, saveID: save.id)
                                        await loadDetails()
                                    }
                                }
                            }
                            Button(save.locked ? "Lås op" : "Lås", systemImage: save.locked ? "lock.open" : "lock") {
                                runMutation("Pladsens lås kunne ikke ændres.", onSuccess: { FadedHaptics.success() }) {
                                    namedSaves = try await ArcadeStorage.shared.setNamedSaveLocked(id, saveID: save.id, locked: !save.locked)
                                    await reloadBackups()
                                }
                            }
                            Button("Omdøb", systemImage: "pencil") {
                                renameText = save.name
                                renamingSave = save
                            }
                            Button("Slet plads", systemImage: "trash", role: .destructive) { deletingSave = save }
                                .disabled(save.locked)
                        } label: {
                            Label("Handlinger", systemImage: "ellipsis.circle")
                        }
                        .disabled(saving)
                    }
                    if let backups = namedSaveBackups[save.id], !backups.isEmpty {
                        Text("Sikkerhedskopier").font(.subheadline.weight(.semibold))
                        ForEach(backups, id: \.fileName) { backup in
                            HStack {
                                Text(backup.date.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                                Spacer(minLength: 0)
                                Button("Gendan") { restoringNamedBackup = (save, backup) }
                                    .disabled(saving || save.locked)
                            }
                        }
                    }
                }
            }
            Text("Fortsæt-positionen er den, 'Fortsæt spil' åbner.")
                .font(.footnote).foregroundStyle(.secondary)
        }.museRowSurface()
    }

    @ViewBuilder private func checkpointBackupsSection(_ game: ArcadeGame) -> some View {
        Section("Sikkerhedskopier af checkpoint") {
            if checkpointBackups.isEmpty {
                Text("Ingen sikkerhedskopier af checkpoint endnu.")
            }
            ForEach(checkpointBackups, id: \.fileName) { backup in
                HStack {
                    Text(backup.date.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                    Spacer(minLength: 0)
                    Button("Gendan") { restoringCheckpointBackup = backup }
                        .disabled(saving)
                }
            }
        }.museRowSurface()
    }

    @ViewBuilder private func cheatsSection(_ game: ArcadeGame) -> some View {
        let types = ArcadeCheatSupport.types(for: game.system)
        Section("Snydekoder") {
            if cheats.isEmpty {
                Text("Ingen snydekoder endnu.")
            }
            ForEach(cheats) { cheat in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(cheat.name).font(.subheadline.weight(.semibold))
                        Text(cheat.code).font(.caption.monospaced())
                        Text(types.first { $0.raw == cheat.typeRaw }?.title ?? cheat.typeRaw)
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Toggle("Slået til", isOn: Binding(
                        get: { cheats.first { $0.id == cheat.id }?.isEnabled ?? cheat.isEnabled },
                        set: { enabled in
                            guard var updated = cheats.first(where: { $0.id == cheat.id }) else { return }
                            updated.isEnabled = enabled
                            persistCheats(replacing: updated, failure: "Snydekodens tilstand kunne ikke gemmes.")
                        }
                    ))
                    .labelsHidden()
                    .disabled(saving)
                    Button("Slet snydekode", systemImage: "trash", role: .destructive) {
                        persistCheats(removing: cheat, failure: "Snydekoden kunne ikke slettes.")
                    }
                    .labelStyle(.iconOnly)
                    .disabled(saving)
                    .accessibilityLabel("Slet snydekoden \(cheat.name)")
                }
            }
            if types.isEmpty {
                Text("Der er ingen verificerede snydekodetyper til denne konsol, så der kan ikke tilføjes koder her.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                TextField("Navn på snydekode", text: $newCheatName)
                TextField("Kode", text: $newCheatCode)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                Picker("Type", selection: Binding(
                    get: { types.contains { $0.raw == newCheatTypeRaw } ? newCheatTypeRaw : (types.first?.raw ?? "") },
                    set: { newCheatTypeRaw = $0 }
                )) { ForEach(types, id: \.raw) { Text($0.title).tag($0.raw) } }
                Button("Tilføj snydekode", systemImage: "plus") {
                    let code = newCheatCode.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !code.isEmpty else { error = "Skriv selve koden, før du tilføjer den."; return }
                    let name = newCheatName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let typeRaw = types.contains { $0.raw == newCheatTypeRaw } ? newCheatTypeRaw : (types.first?.raw ?? "")
                    let cheat = ArcadeCheat(id: UUID(),
                                            name: name.isEmpty ? "Snydekode" : name,
                                            code: code, typeRaw: typeRaw, isEnabled: true)
                    newCheatName = ""
                    newCheatCode = ""
                    persistCheats(appending: cheat, failure: "Snydekoden kunne ikke tilføjes.")
                }
                .disabled(saving || newCheatCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text("Koder slået til aktiveres, når spillet starter. Kernen afviser ugyldige koder — så får du besked i spillet.")
                .font(.footnote).foregroundStyle(.secondary)
        }.museRowSurface()
    }

    private func persistCheats(appending cheat: ArcadeCheat? = nil, replacing updated: ArcadeCheat? = nil,
                               removing removed: ArcadeCheat? = nil, failure: String) {
        var next = cheats
        if let cheat { next.append(cheat) }
        if let updated, let index = next.firstIndex(where: { $0.id == updated.id }) { next[index] = updated }
        if let removed { next.removeAll { $0.id == removed.id } }
        runMutation(failure) {
            cheats = try await ArcadeStorage.shared.setCheats(id, next)
        }
    }
}
