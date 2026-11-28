import SwiftUI
import UIKit

extension Home {
    @ViewBuilder var tabBackground: some View {
        switch space {
        case .music: MusicBackdrop()
        case .entertainment: EntertainmentBackdrop()
        case .privateChat: FadedBackground(variant: .privateChat)
        case .tasks, .village: FadedBackground(variant: .village)
        case .library: FadedBackground(variant: .terminal)
        default: FadedBackground()
        }
    }

    var v0LookPreset: V0LookPreset? {
        V0LookPreset.all.first { $0.id == v0LookPresetID }
    }

    private var lookPresetBinding: Binding<V0LookPreset?> {
        Binding(get: { v0LookPreset }, set: { v0LookPresetID = $0?.id ?? "" })
    }

    var spacesBar: some View {
        VStack(spacing: 6) {
            if !privateStudioPresented { SongActivityLink(api: studioAPI) }
            if space != .music && !privateStudioPresented { MusicMiniPlayer { selectSpace(.music) } }
            tabButtons
            .padding(4)
            .fadedGlassSurface(radius: FadedRadius.media, tint: v0LookPreset?.cardColor(in: palette),
                               border: v0LookPreset?.borderColor(in: palette))
            .shadow(color: .black.opacity(palette.isDark ? 0.14 : 0.06), radius: 18, y: 7)
        }
        .frame(maxWidth: 570)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background { Rectangle().fill(.ultraThinMaterial).mask {
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
        }.ignoresSafeArea(edges: .bottom) }
        .sheet(isPresented: $showMoreDestinations, onDismiss: openMoreDestination) {
            FadedMoreScreen(modules: visibleModuleTarget == nil ? [] : moduleTabs,
                            api: studioAPI, lookPreset: lookPresetBinding,
                            startInStudio: showCreativeStudioShortcut) { destination in
                pendingMoreDestination = destination
                showMoreDestinations = false
            }
        }
    }

    private var dockSpaces: [Space] {
        [.notes, .privateChat, .gallery, .brain, .resume, .tasks, .village, .entertainment, .music, .arcade, .clips, .library]
    }

    private var tabButtons: some View {
        let fixed = dockSpaces.map { FadedWheelItem(id: $0.rawValue, title: spaceTitle($0), icon: spaceIcon($0)) }
        let modules = (visibleModuleTarget == nil ? [] : moduleTabs).map {
            FadedWheelItem(id: "module:" + $0.id, title: $0.title, icon: "info.circle")
        }
        let shortcuts = [
            FadedWheelItem(id: "images", title: "Billeder", icon: "photo.stack"),
            FadedWheelItem(id: "attention", title: "Afventer dig", icon: "tray.full")
        ]
        return FadedNavigationWheel(items: fixed + shortcuts + modules + [.init(id: "more", title: "Mere", icon: "ellipsis")],
                                    selectedID: dockSelection,
                                    reduceMotion: reduceMotion || calmMotion) { id in
            if id == "more" { showMoreDestinations = true }
            else if id == "images" { openStudio(.images) }
            else if id == "attention" { showAttentionQueue = true }
            else if let destination = Space(rawValue: id) { selectTab(destination) }
            else { selectModule(id) }
        }
    }

    private var dockSelection: String {
        if showMoreDestinations { return "more" }
        if showOfflineStudio { return "images" }
        if showAttentionQueue { return "attention" }
        return selectedModuleTab ?? space.rawValue
    }

    private func openMoreDestination() {
        showCreativeStudioShortcut = false
        guard let destination = pendingMoreDestination else { return }
        pendingMoreDestination = nil
        switch destination {
        case .chat: selectSpace(.notes)
        case .code: selectSpace(.library)
        case .entertainment: selectSpace(.entertainment)
        case .village: selectSpace(.village)
        case .video: openVideoClips()
        case .images: openStudio(.images)
        case .imageBrief(let prompt): openStudio(.images, prompt: prompt)
        case .holdchat: showHoldchatFromMore = true
        case .activity:
            selectSpace(.brain)
            openDashboardActivity()
        case .privateStudio: openStudio(.chat)
        case .notes: showNotes = true
        case .projects: showProjects = true
        case .backup: showBackupFromMore = true
        case .savedVideos: reloadSavedVideos(); showSavedVideos = true
        case .team: openTeam()
        case .models:
            settingsPath = [.models]
            showSettings = true
        case .settings: showSettings = true
        case .connections: showConnections = true
        case .pcStatus: showPCStatus = true
        case .codeAddOns: showCodeAddOns = true
        case .search: showPersonalSearch = true
        case .module(let id): selectModule("module:" + id)
        }
    }

    private func spaceTitle(_ item: Space) -> String {
        switch item {
        case .brain: "Hjem"
        case .resume: "Fortsæt"
        case .notes: "Chat"
        case .privateChat: "Privat chat"
        case .gallery: "Video"
        case .tasks: "Agenter"
        case .village: "Landsbyen"
        case .library: "Code Bot"
        case .music: "Musik"
        case .entertainment: "Film"
        case .arcade: "Arkade"
        case .clips: "Klip"
        }
    }

    private func spaceIcon(_ item: Space) -> String {
        switch item {
        case .brain: "house.fill"
        case .resume: "play.circle.fill"
        case .notes: "bubble.left.fill"
        case .privateChat: "lock.shield.fill"
        case .gallery: "play.rectangle.fill"
        case .tasks: "person.2.fill"
        case .village: "house.lodge"
        case .library: "chevron.left.forwardslash.chevron.right"
        case .music: "music.note"
        case .entertainment: "play.tv"
        case .arcade: "gamecontroller.fill"
        case .clips: "timeline.selection"
        }
    }
}

/// Leave the transcript and composer room while the keyboard is open.
struct FadedDockKeyboardVisibility: ViewModifier {
    @State private var typing = false

    func body(content: Content) -> some View {
        content
            .frame(height: typing ? 0 : nil).clipped()
            .allowsHitTesting(!typing)
            .accessibilityHidden(typing)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
    }
}

// Keep tab content out of the root's SwiftUI type until its screen is requested.
struct DeferredHomeTab: View {
    let isSelected: Bool
    let keepAlive: Bool
    let content: () -> AnyView
    @State private var hasOpened = false

    init(isSelected: Bool, keepAlive: Bool = true, content: @escaping () -> AnyView) {
        self.isSelected = isSelected
        self.keepAlive = keepAlive
        self.content = content
    }

    var body: some View {
        Group {
            if isSelected || (keepAlive && hasOpened) {
                content()
            } else {
                Color.clear
            }
        }
        .background { FadedTabOverflowNavigation() }
        .onChange(of: isSelected, initial: true) {
            if isSelected && keepAlive { hasOpened = true }
        }
    }
}

/// The app supplies its own dock. UIKit still wraps tab five and onward in
/// More's navigation controller, even when the native tab bar is hidden.
/// Hide only that outer bar; each page's real NavigationStack keeps its toolbar.
private struct FadedTabOverflowNavigation: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.hideOverflowBar() }

    final class Controller: UIViewController {
        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            hideOverflowBar()
        }
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            hideOverflowBar()
        }
        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            hideOverflowBar()
        }
        func hideOverflowBar() {
            guard let overflow = tabBarController?.moreNavigationController else { return }
            if !overflow.isNavigationBarHidden { overflow.setNavigationBarHidden(true, animated: false) }
            // This outer stack must not swipe back to an invisible More list.
            // Edge-back inside the page's NavigationStack remains available.
            overflow.interactivePopGestureRecognizer?.isEnabled = false
        }
    }
}


enum FadedMoreDestination {
    case chat, code, entertainment, village, codeAddOns
    case holdchat, activity
    case imageBrief(String)
    case video, images, privateStudio, notes, projects, backup, savedVideos, team, models, settings, connections, pcStatus, search
    case module(String)
}

@MainActor enum FadedMoreScreenData {
    static var bots: [VillageBot] {
        VillageBot.list(from: MigratedAppData.shared.villageBots)
    }
}

private struct FadedMoreScreen: View {
    private enum Page: Hashable { case lookbook, powerHub, atlas, help, creativeStudio, memory, safety, vault }

    let modules: [ModuleTab]
    let api: LiveAPI?
    @Binding var lookPreset: V0LookPreset?
    let open: (FadedMoreDestination) -> Void
    @State private var path = NavigationPath()
    @State private var projectExport: FadedProjectExport?
    @State private var exportingProjects = false
    @State private var shortcutError: String?
    @State private var copiedOverview = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette

    init(modules: [ModuleTab], api: LiveAPI?, lookPreset: Binding<V0LookPreset?>, startInStudio: Bool,
         open: @escaping (FadedMoreDestination) -> Void) {
        self.modules = modules
        self.api = api
        _lookPreset = lookPreset
        if startInStudio { _path = State(initialValue: NavigationPath([Page.creativeStudio])) }
        self.open = open
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section("Overblik og kontrol") {
                    row("Indstillinger", "Tilpas ro, tekst og detaljer", "slider.horizontal.3", .settings)
                    row("Forbindelser", "Se dine kilder og forbindelser", "link", .connections)
                    row("PC-status", "Tjek den tilsluttede PC", "stethoscope", .pcStatus)
                    row("Aktivitet", "Se seneste jobs, status og udbakke", "bell", .activity)
                    link("Sikkerhedscentral", "Data, forbindelser og godkendelser", "shield", .safety)
                }
                Section("Hjælp") {
                    link("Hvad kan jeg?", "Find din egen vej ind", "questionmark.circle", .help)
                }
                Section("Genveje") {
                    NavigationLink(value: Page.creativeStudio) {
                        rowLabel("Skab noget", "Dit kreative Studio", "film")
                    }
                    .listRowBackground(lookPreset?.cardColor(in: palette) ?? palette.card)
                    row("Saml idéerne", "Dine projektkladder", "folder", .projects)
                }
                Section("Skab og saml") {
                    row("Holdchat", "Flere perspektiver i én samtale", "bubble.left.and.bubble.right", .holdchat)
                    link("Kreativt Studio", "Klargør en brief, eller åbn video og billeder", "film", .creativeStudio)
                    row("Privat Studio", "Åbn dit private rum", "lock.shield", .privateStudio)
                    row("Noter", "Skriv og genfind noter", "note.text", .notes)
                    row("Projekter", "Find og redigér dine kladder", "folder", .projects)
                    row("Gemte videoer", "Afspil dine færdige videoer", "film.stack", .savedVideos)
                    row("Film", "Browser, videoer og Chromecast", "play.tv", .entertainment)
                }
                Section("Gør det til dit") {
                    link("Fælles Vault", "Gem logins til dig selv og dine agenter", "lock.doc", .vault)
                    link("Hukommelse", "Vælg selv, hvad dine bots skal huske", "brain.head.profile", .memory)
                    row("Holdet", "Se dine AI’er og deres roller", "person.2", .team)
                    row("Modeller", "Administrér modeller på telefon og PC", "sparkles", .models)
                    link("Lookbook", "Skift baggrund, kort og bundmenu", "paintpalette", .lookbook)
                }
                Section("Hurtigt fra Mere") {
                    row("Eksport", "Gem en sikkerhedskopi af dine data", "square.and.arrow.up", .backup)
                    Button {
                        copyOverview()
                    } label: {
                        rowLabel("Kopiér overblik", "Kopiér antal lokale projekter og bots", "doc.on.clipboard")
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(lookPreset?.cardColor(in: palette) ?? palette.card)
                    if copiedOverview {
                        FadedDetailText("Overblik kopieret.")
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    row("Søg med det samme", "Find et område eller en funktion", "magnifyingglass", .search)
                }
                Section("Udvidelser") {
                    row("Code Bot", "Åbn dit kodeværksted", "chevron.left.forwardslash.chevron.right", .code)
                    row("Tilføjelser", "Dine installerede sider og værktøjer fra Code Bot", "square.stack.3d.up", .codeAddOns)
                    ForEach(modules) { tab in
                        row(tab.title, "Åbn på din tilsluttede PC", "square.grid.2x2", .module(tab.id))
                    }
                }
                Section("Opdag mere") {
                    link("Funktionsatlas", "Krav og idéer fra v0-projektet", "map", .atlas)
                    link("50 + 50 + 50", "Genveje, værktøjer og visuelle valg", "square.grid.2x2", .powerHub)
                }
                Section {
                    VStack(spacing: FadedSpacing.s) {
                        Text("fadedai").font(FadedTypography.action).foregroundStyle(palette.text)
                        FadedDetailText("Premium Dark · Supreme Sky · UI-preview")
                        if let url = URL(string: "https://ui.aceternity.com/components") {
                            Link(destination: url) {
                                Label("Lys og detaljer med gratis Aceternity UI", systemImage: "arrow.up.right")
                                    .font(.footnote)
                                    .frame(minHeight: 44)
                            }
                        }
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .background(FadedBackground())
            .navigationTitle("Mere")
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .lookbook: V0LookbookView(selection: $lookPreset)
                case .powerHub:
                    V0PowerHubView(actions: powerActions, openLookbook: { path.append(Page.lookbook) },
                       tryAuroraGlass: { lookPreset = .auroraGlass },
                       resetAppearance: { lookPreset = nil },
                       resolveSourceAction: resolvePowerAction)
                case .atlas: V0FeatureAtlasView()
                case .help: V0HelpView()
                case .creativeStudio:
                    V0CreativeStudioView(openVideo: { open(.video) }, openImages: { open(.imageBrief($0)) }, api: api)
                case .memory: FadedMemoryOverview(bots: FadedMoreScreenData.bots)
                case .vault: PersonalVaultView()
                case .safety:
                    FadedSafetyOverview(openMemory: { path.append(Page.memory) }, open: open)
                }
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { dismiss() } } }
        }
        .fileExporter(isPresented: $exportingProjects, document: projectExport,
                      contentType: FadedProjectExport.format, defaultFilename: "FadedAI-projekter") { result in
            if case .failure(let error) = result {
                AppDiagnostics.record(error)
                shortcutError = "Projekterne kunne ikke eksporteres."
            }
            projectExport = nil
        }
        .alert("Genvejen kunne ikke gennemføres", isPresented: Binding(
            get: { shortcutError != nil }, set: { if !$0 { shortcutError = nil } }
        )) { Button("OK", role: .cancel) {} } message: {
            Text(shortcutError ?? "")
        }
    }

    private func copyOverview() {
        do {
            let count = try FadedProjectStore.load().count
            UIPasteboard.general.string = "FadedAI · \(count) lokale projekter · \(FadedMoreScreenData.bots.count) bots"
            copiedOverview = true
        } catch {
            AppDiagnostics.record(error)
            shortcutError = "Projektoversigten kunne ikke åbnes."
        }
    }

    private func resolvePowerAction(_ id: String) -> (() -> Void)? {
        switch id {
        case "utility-settings": return { open(.settings) }
        case "utility-visuals": return { path.append(Page.lookbook) }
        case "export-projects": return exportProjects
        default: return nil
        }
    }

    private func exportProjects() {
        do {
            let projects = try FadedProjectStore.load()
            guard !projects.isEmpty else {
                shortcutError = "Opret et projekt under Mere → Projekter, og prøv igen."
                return
            }
            projectExport = FadedProjectExport(projects: projects)
            exportingProjects = true
        } catch {
            AppDiagnostics.record(error)
            shortcutError = "Projekterne kunne ikke åbnes."
        }
    }

    private var powerActions: [V0PowerHubView.Action] {
        let destinations: [(String, String, String, FadedMoreDestination)] = [
            ("chat", "Chat", "bubble.left", .chat),
            ("code", "Code Bot", "terminal", .code),
            ("village", "Agenter og landsby", "person.2", .village),
            ("video", "Video Studio", "film", .video),
            ("images", "Billeder", "photo", .images),
            ("private", "Privat Studio", "lock.shield", .privateStudio),
            ("team", "Holdet", "person.2", .team),
            ("notes", "Noter", "note.text", .notes),
            ("projects", "Projekter", "folder", .projects),
            ("saved", "Gemte videoer", "film.stack", .savedVideos),
            ("models", "Modeller på telefon og PC", "sparkles", .models),
            ("status", "PC-status", "stethoscope", .pcStatus),
            ("connections", "Forbindelser", "link", .connections),
            ("search", "Søg i FadedAI", "magnifyingglass", .search),
            ("settings", "Indstillinger", "gearshape", .settings),
            ("backup", "Sikkerhedskopi", "square.and.arrow.up", .backup)
        ]
        return destinations.map { id, title, icon, destination in
            .init(id: id, title: title, icon: icon) { open(destination) }
        }
    }

    private func row(_ title: String, _ detail: String, _ icon: String, _ destination: FadedMoreDestination) -> some View {
        Button { open(destination) } label: { rowLabel(title, detail, icon) }
            .buttonStyle(.plain)
            .listRowBackground(lookPreset?.cardColor(in: palette) ?? palette.card)
    }

    private func link(_ title: String, _ detail: String, _ icon: String, _ page: Page) -> some View {
        NavigationLink(value: page) { rowLabel(title, detail, icon, showsChevron: false) }
            .listRowBackground(lookPreset?.cardColor(in: palette) ?? palette.card)
    }

    private func rowLabel(_ title: String, _ detail: String, _ icon: String, showsChevron: Bool = true) -> some View {
        HStack(spacing: FadedSpacing.m) {
                Image(systemName: icon)
                    .foregroundStyle(palette.cyan)
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                    Text(title).font(.headline).foregroundStyle(palette.text)
                    Text(detail).font(.caption).foregroundStyle(palette.secondary)
                }
                Spacer()
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.secondary)
                        .accessibilityHidden(true)
                }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

private struct FadedMemoryOverview: View {
    let bots: [VillageBot]

    var body: some View {
        List {
            Section {
                FadedDetailText("Vælg en bot for at se og redigere de noter, du selv har gemt til den.")
                if bots.isEmpty {
                    FadedDetailText("Opret en bot i Landsbyen for at gemme hukommelse.")
                }
                ForEach(bots) { bot in
                    NavigationLink(value: bot.id) {
                        Label(bot.name, systemImage: "brain.head.profile")
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(FadedBackground())
        .navigationTitle("Hukommelse")
        .navigationDestination(for: UUID.self) { TeamBotNotebook(botID: $0) }
    }
}

private struct FadedSafetyOverview: View {
    let openMemory: () -> Void
    let open: (FadedMoreDestination) -> Void

    var body: some View {
        List {
            Section("Dine data og godkendelser") {
                FadedDetailText("Kodeforslag kan gennemgås, før du godkender ændringer.")
                FadedDetailText("Privat Studio har sin egen session på telefonen.")
                Button("Hukommelse", systemImage: "brain.head.profile", action: openMemory)
                Button("Åbn Privat Studio", systemImage: "lock.shield") { open(.privateStudio) }
            }
            Section("Administrér") {
                Button("Forbindelser", systemImage: "link") { open(.connections) }
                Button("Sikkerhedskopi og gendannelse", systemImage: "externaldrive") { open(.backup) }
                Button("Indstillinger", systemImage: "gearshape") { open(.settings) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(FadedBackground())
        .navigationTitle("Sikkerhedscentral")
    }
}

struct V0HelpView: View {
    private enum Page: Hashable { case atlas }

    private let topics = [
        ("Hvad virker i FadedAI?", "Du kan chatte, arbejde med projekter og bruge dine lokale modeller. PC-funktioner åbnes via QR-login."),
        ("Hvor gemmes mine kladder?", "Projekter gemmes lokalt på din iPhone. Åbn et projekt fra Mere for at redigere det, eller hold fingeren på det for at dele det som tekst."),
        ("Hvordan bruger jeg Code Bot?", "Forbind PC’en, og åbn Code Bot. Gennemgå kodeforslaget, før du godkender ændringer."),
        ("Hvordan installerer jeg på iPhone?", "Installer FadedAI fra den IPA, du bruger til at teste. Åbn QR-login på forsiden for at parre med PC’en."),
        ("Kan jeg bruge iOS Genveje?", "Find FadedAI i appen Genveje for blandt andet at åbne chat, video og billeder."),
        ("Hvor er overleveringen?", "Funktionsatlas viser idéer og krav fra det købte UI. Det viser også, hvilke dele der stadig afventer tilslutning.")
    ]

    var body: some View {
        List {
            Section {
                Text("Find din egen vej ind.")
                    .font(FadedTypography.title)
                    .accessibilityAddTraits(.isHeader)
                ForEach(topics.indices, id: \.self) { index in
                    DisclosureGroup(topics[index].0) { FadedDetailText(topics[index].1) }
                }
                NavigationLink(value: Page.atlas) {
                    Label("Udforsk Funktionsatlas", systemImage: "map")
                }
            } header: {
                Text("En hjælpende hånd")
            }
        }
        .scrollContentBackground(.hidden)
        .background(FadedBackground())
        .navigationTitle("Hvad kan jeg?")
        .navigationDestination(for: Page.self) { _ in V0FeatureAtlasView() }
    }
}
