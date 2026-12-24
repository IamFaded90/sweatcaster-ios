import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Runde D (06D): en import, der afventer svar om mulig dublet.
private struct PendingImport: Identifiable {
    let url: URL
    let name: String
    var id: String { url.path + "|" + name }
}

struct ArcadeView: View {
    let onBack: () -> Void
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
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
                VStack(alignment: .leading, spacing: FadedSpacing.l) {
                    librarySearch
                    HStack(spacing: 10) {
                        FadedPrimaryButton("Find spil", icon: "globe") { showBrowser = true }
                        FadedSecondaryButton("Importér spil", icon: "folder") { showImport = true }
                    }.disabled(library.importing)
                    libraryStatus
                    if !loadingLibrary && library.games.isEmpty { importInfo }
                    if searchTerm.isEmpty {
                        arcadeHero
                        consoleShelf
                    }
                    gameShelf
                    if !searchTerm.isEmpty { consoleShelf }
                    if let selectedConsole { consoleProfileCard(selectedConsole) }
                }
                .frame(maxWidth: 740)
                .padding(FadedSpacing.edge)
                .frame(maxWidth: .infinity)
            }
            .refreshable { await refreshLibrary() }
            .scrollDismissesKeyboard(.interactively)
            .background { FadedBackground(variant: .arcade) }.foregroundStyle(palette.text)
            .navigationTitle("Arkade").navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true).toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Tilbage", systemImage: "chevron.left", action: onBack) }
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
            case .failure(let error): library.notice = error.localizedDescription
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
        .sheet(item: $details, onDismiss: {
            if let game = playAfterDetails {
                playAfterDetails = nil
                play(game)
            }
        }) { game in
            ArcadeGameDetails(id: game.id) { selected in
                playAfterDetails = selected
                details = nil
            }
        }
        .fullScreenCover(item: $playing) { game in ArcadePlaySession(game: game) { playing = nil } }
    }

    private var arcadeHero: some View {
        VStack(alignment: .leading, spacing: 12) {
            if currentGame != nil { Text("Spil videre").font(.title2.bold()) }
            VStack(alignment: .leading, spacing: 12) {
                if let bytes = resumeInfo?.image, let image = UIImage(data: bytes) {
                    Image(uiImage: image).resizable().interpolation(.none).scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 208)
                        .background(Color.black).clipShape(RoundedRectangle(cornerRadius: 16))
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
                        .fadedGlassSurface(radius: 16)
                    }
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            // UX S10 (Plan 5): hjørneradius som FadedRadius-token i stedet for 24.
            .background(LinearGradient(colors: [palette.iris.opacity(0.32), palette.card, palette.cyan.opacity(0.15)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: FadedRadius.hero))
            .fadedGlassSurface(radius: FadedRadius.hero, border: palette.iris.opacity(0.32))
        }
    }

    private var heroTitle: some View {
        VStack(alignment: .leading, spacing: 6) {
            if currentGame != nil {
                Text("Sidst spillet").font(.caption.weight(.semibold)).foregroundStyle(palette.iris)
            }
            Text(currentGame?.title ?? selectedConsole?.title ?? "Spil uden net")
                .font(FadedTypography.title).accessibilityAddTraits(.isHeader)
            if let currentGame {
                Text(currentGame.console.title).font(.subheadline).foregroundStyle(palette.secondary)
                if let resumeInfo {
                    Label("Gemt " + resumeInfo.date.formatted(date: .abbreviated, time: .shortened), systemImage: "clock")
                        .font(.caption).foregroundStyle(palette.secondary)
                }
            } else {
                Text("Find dine spil, eller importér en spilfil fra Filer.")
                    .font(.subheadline).foregroundStyle(palette.secondary)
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
                    .foregroundStyle(palette.isDark ? FadedBrand.sky : palette.text)
            }
        }
            .frame(width: 76, height: 76)
            .background { ChatGlassSurface(radius: 23, colors: [FadedBrand.blue, palette.purple]) }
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
                Text("Filerne importeres lokalt på din iPhone. Originalfilen i Filer bevares, også hvis du sletter spillet her.")
                    .font(.caption).foregroundStyle(palette.secondary)
            }
        }
    }

    private var consoleShelf: some View {
        let counts = library.games.reduce(into: [ArcadeConsole: Int]()) { $0[$1.console, default: 0] += 1 }
        return VStack(alignment: .leading, spacing: 10) {
            FadedSectionLabel("Spillemaskiner")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 10) {
                ForEach(ArcadeConsole.allCases, id: \.self) { console in
                    consoleButton(console, count: counts[console, default: 0])
                }
                consoleButton(nil, count: library.games.count)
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
            VStack(spacing: 4) {
                Group {
                    if let console { ArcadeConsoleArt(console: console) }
                    else { Image(systemName: "square.grid.2x2.fill").font(.title2) }
                }
                .frame(height: 58).shadow(color: .black.opacity(0.32), radius: 4, y: 4)
                Text(shortName(console)).font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 23, alignment: .top)
                Text("\(count) spil").font(.caption).foregroundStyle(palette.secondary)
            }
            .padding(.horizontal, 4).padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(outline.fill(LinearGradient(colors: [selected ? palette.iris.opacity(0.35) : palette.cyan.opacity(0.15), palette.card], startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(outline.strokeBorder(selected ? palette.cyan : palette.border, lineWidth: selected ? 2 : 1))
            .overlay(alignment: .topTrailing) {
                if selected { Image(systemName: "checkmark.circle.fill").font(.caption2).foregroundStyle(palette.cyan).padding(5) }
            }
            .contentShape(outline)
        }
        .buttonStyle(.plain)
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
                .foregroundStyle(favoritesOnly && palette.isDark ? FadedBrand.sky : palette.text)
                .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
        }
        .buttonStyle(.plain)
        .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 4)
        .fadedGlassSurface(radius: 18)
    }

    private func gameCard(_ game: ArcadeGame) -> some View {
        ZStack(alignment: .topTrailing) {
            Button { play(game) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    ArcadeCover(game: game)
                        .frame(height: 54)
                        .frame(maxWidth: .infinity, minHeight: 74)
                        .background {
                            RoundedRectangle(cornerRadius: 14).fill(LinearGradient(
                                colors: [FadedBrand.blue.opacity(0.26), palette.purple.opacity(0.19)],
                                startPoint: .topLeading, endPoint: .bottomTrailing))
                        }
                        .accessibilityHidden(true)
                    Text(game.title).font(.headline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    Text(game.console.title).font(.caption).foregroundStyle(palette.secondary)
                    if let played = game.lastPlayed {
                        Text("Sidst spillet " + played.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption2).foregroundStyle(palette.secondary)
                    }
                    // QoL 06-4 (Plan 5): dato for seneste gemte position på kortet.
                    ArcadeSaveDateLabel(gameID: game.id)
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
                } catch { library.notice = error.localizedDescription }
            }
            return
        }
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, let size, lacksSpace(bytes: size) {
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
                Text("Nulstilling gælder kun denne konsol. Dine egne profiler på de enkelte spil bevares.")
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
                drawing.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r), with: .color(color))
            }
            func button(_ x: CGFloat, _ y: CGFloat, _ diameter: CGFloat, _ color: Color) {
                drawing.fill(Path(ellipseIn: CGRect(x: x, y: y, width: diameter, height: diameter)), with: .color(color))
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
                block(28, 7, 16, 14, 1, color ? lcd : Color(red: 0.65, green: 0.77, blue: 0.40))
                if color { block(28, 17, 16, 4, 0.5, .teal) }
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
                block(24, 14, 24, 17, 1.5, lcd)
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
                drawing.fill(grip, with: .color(silver))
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
                block(23, 6, 26, 12, 1, lcd)
                block(15, 21, 42, 4, 2, silver)
                block(9, 25, 54, 20, 3, pearl)
                block(23, 27, 26, 15, 1.5, ink)
                block(25, 29, 22, 11, 1, lcd)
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
private struct ArcadeSaveDateLabel: View {
    let gameID: UUID
    @Environment(\.fadedPalette) private var palette
    @State private var savedAt: Date?
    var body: some View {
        Group {
            if let savedAt {
                Text("Seneste position gemt " + savedAt.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption2).foregroundStyle(palette.secondary)
            }
        }
        .task(id: gameID) {
            savedAt = nil
            guard let saves = try? await ArcadeStorage.shared.saves(gameID),
                  let resume = saves.first(where: { $0.slot == .resume }), !Task.isCancelled else { return }
            savedAt = resume.date
        }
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
    let play: (ArcadeGame) -> Void
    @ObservedObject private var library = ArcadeLibrary.shared
    @Environment(\.dismiss) private var dismiss
    @State private var photo: PhotosPickerItem?
    @State private var saves: [ArcadeStorage.SaveInfo] = []
    @State private var error: String?
    @State private var saving = false
    @State private var dropCover = false
    private var game: ArcadeGame? { library.games.first { $0.id == id } }

    var body: some View {
        NavigationStack {
            Form {
                if let game {
                    Section("Spilbibliotek") {
                        ArcadeCover(game: game).frame(maxWidth: .infinity, minHeight: 92, maxHeight: 156)
                        LabeledContent("Konsol", value: game.console.title)
                        if let title = game.headerIdentity?.title { LabeledContent("Titel i spilfilen", value: title) }
                        if let code = game.headerIdentity?.productCode { LabeledContent("Kode i spilfilen", value: code) }
                        PhotosPicker("Vælg omslag fra Fotos", selection: $photo, matching: .images).disabled(saving)
                        if game.safeCoverFileName != nil {
                            Button("Fjern omslag", role: .destructive) { dropCover = true }.disabled(saving)
                        }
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
                        Text("Gælder dette spil, næste gang du åbner det, på understøttede controllere. Skærmstyring og menu ændres ikke.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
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
                            Text("Et checkpoint vælges inde i spilmenuen. Fortsæt spil åbner den seneste position.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle(game?.title ?? "Spiloplysninger")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
        }
        .task {
            do { saves = try await ArcadeStorage.shared.saves(id) }
            catch { self.error = "Gemte positioner kunne ikke læses." }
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
}
