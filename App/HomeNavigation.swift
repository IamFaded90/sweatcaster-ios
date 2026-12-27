import CastBrowserFeature
import SwiftUI
import UIKit
import PhoneAgentCore

extension Home {
    @ViewBuilder var tabBackground: some View {
        switch space {
        case .music: MusicBackdrop()
        case .entertainment: EntertainmentBackdrop()
        case .privateChat: FadedBackground(variant: .privateChat)
        case .tasks: FadedBackground(variant: .agents)
        case .village: FadedBackground(variant: .village)
        case .notes: FadedBackground(variant: .conversation)
        case .gallery: FadedBackground(variant: .studio)
        case .arcade: FadedBackground(variant: .arcade)
        case .clips: FadedBackground(variant: .clips)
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
            // Hold C (Plan 11 Chat): rækken vises også i chat (.notes), så
            // musikafspilleren ikke forsvinder, mens man chatter. Det er
            // sikkert, fordi spacesBar ikke er et overlay: i
            // HomeView.homeContent er den et VStack-led UNDER TabView'en og
            // reserverer sin egen layouthøjde, så chatindhold/composer
            // rykker op i stedet for at blive dækket. Ved åbent tastatur
            // skjuler FadedDockKeyboardVisibility hele bjælken.
            // FadedWorkDockEntry nedenfor er fortsat skjult i chat via sin
            // egen betingelse — chatten har sine egne opgavekontroller.
            if !privateStudioPresented {
                HStack(spacing: 5) {
                    if space != .music { MusicMiniPlayer { selectSpace(.music) } }
                    SongActivityLink(api: studioAPI, compact: true).fixedSize(horizontal: true, vertical: false)
                    // Chat and the agent/village views have their own task controls.
                    if !model.isDemo && space != .notes && space != .tasks && space != .village && space != .resume {
                        FadedWorkDockEntry(compact: true).fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
            tabButtons
        }
        .frame(maxWidth: 570)
        .padding(.horizontal, FadedSpacing.m).padding(.bottom, FadedSpacing.xs)
    }

    // Keep the current menu underneath modal destinations. A tab change instead
    // retains its exact route in Home's own back stack.
    var moreLayer: some View {
        FadedMoreScreen(modules: visibleModuleTarget == nil ? [] : moduleTabs,
                        api: studioAPI, lookPreset: lookPresetBinding,
                        startInStudio: $showCreativeStudioShortcut, demo: model.isDemo,
                        snapshot: moreSnapshot, close: closeMoreLayer) { destination, snapshot in
            moreSnapshot = snapshot
            openMoreDestination(destination)
        }
        .background { FadedBackground() }
        .accessibilityAddTraits(.isModal)
    }

    func closeMoreLayer() {
        showMoreDestinations = false
        showCreativeStudioShortcut = false
        moreSnapshot = nil
    }

    private var dockSpaces: [Space] {
        [.notes, .privateChat, .gallery, .brain, .resume, .tasks, .village, .entertainment, .music, .arcade, .clips, .library]
    }

    var settingsWheelItems: [FadedWheelItem] {
        let fixed = dockSpaces.map {
            FadedWheelItem(id: $0.rawValue, title: spaceTitle($0), icon: spaceIcon($0), canPin: $0 != .brain)
        }
        let modules = (visibleModuleTarget == nil ? [] : moduleTabs).map {
            FadedWheelItem(id: "module:" + $0.id, title: $0.title, icon: "info.circle", canPin: false)
        }
        let personalTabs = codeBotTabs.map {
            FadedWheelItem(id: $0.wheelID, title: $0.page.title, icon: "square.stack")
        }
        let shortcuts = [
            FadedWheelItem(id: "create", title: "Skab", icon: "sparkles", canPin: false),
            FadedWheelItem(id: "song-studio", title: "Sangstudie", icon: "music.mic"),
            FadedWheelItem(id: "images", title: "Billeder", icon: "photo.stack"),
            FadedWheelItem(id: "phone-ai", title: "iPhone AI", icon: "iphone"),
            FadedWheelItem(id: "attention", title: "Afventer dig", icon: "tray.full"),
            FadedWheelItem(id: "pages", title: "Pages", icon: "rectangle.3.group")
        ]
        return fixed + shortcuts + personalTabs + modules + [.init(id: "more", title: "Mere", icon: "ellipsis", canPin: false)]
    }

    private var tabButtons: some View {
        let routes = settingsWheelItems
        return SongDockPresenter(api: studioAPI) { openSong in
            FadedNavigationWheel(items: routes,
                                    selectedID: dockSelection,
                                    homeID: Space.brain.rawValue,
                                    reduceMotion: reduceMotion || calmMotion,
                                    surfaceTint: palette.theme == .faded ? v0LookPreset?.cardColor(in: palette) : nil,
                                    showsTabs: $chooseDockTabs) { id in
                if id == "more" { showMoreDestinations = true }
                else if id == "song-studio" { openSong() }
                else if id == "create" { showCreativeStudioShortcut = true; showMoreDestinations = true }
                else if id == "images" { openStudio(.images) }
                else if id == "phone-ai" { showPhoneModels = true }
                else if id == "attention" { showAttentionQueue = true }
                else if id == "pages" { showPages = true }
                else if let destination = Space(rawValue: id) { selectTab(destination) }
                else { selectDynamicTab(id) }
            }
        }
    }

    private var dockSelection: String {
        if showMoreDestinations { return showCreativeStudioShortcut ? "create" : "more" }
        if showOfflineStudio { return "images" }
        if showPhoneModels { return "phone-ai" }
        if showAttentionQueue { return "attention" }
        if showPages { return "pages" }
        return selectedCodeBotWheelID ?? selectedModuleTab ?? space.rawValue
    }

    private func openMoreDestination(_ destination: FadedMoreDestination) {
        switch destination {
        case .chat: selectSpace(.notes)
        case .code: selectSpace(.library)
        case .entertainment: selectSpace(.entertainment)
        case .music: selectSpace(.music)
        case .allTabs: chooseDockTabs = true
        case .agents: selectSpace(.tasks)
        case .arcade: selectSpace(.arcade)
        case .clips: selectSpace(.clips)
        case .work: selectSpace(.resume)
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
        case .pages: showPages = true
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
        case .resume: "Arbejde"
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
        case .resume: FadedActionSymbol.work
        case .notes: FadedActionSymbol.chat
        case .privateChat: "lock.shield.fill"
        case .gallery: "play.rectangle.fill"
        case .tasks: "person.2.fill"
        case .village: "house.lodge"
        case .library: "chevron.left.forwardslash.chevron.right"
        case .music: "music.note"
        case .entertainment: "film"
        case .arcade: "gamecontroller.fill"
        case .clips: "timeline.selection"
        }
    }
}

private struct SongDockPresenter<Content: View>: View {
    let api: LiveAPI?
    let content: (@escaping () -> Void) -> Content
    @State private var showingSong = false

    var body: some View {
        content { showingSong = true }
            .sheet(isPresented: $showingSong) { SongStudioView(api: api) }
    }
}

@MainActor struct WorkLinks: ViewModifier {
    enum Sheet: Identifiable {
        case tasks, video, studio, song(SongResultSelection), missingSong
        var id: String {
            switch self {
            case .tasks: "tasks"
            case .video: "video"
            case .studio: "studio"
            case .missingSong: "missing-song"
            case .song(let selection): "song-" + selection.id.uuidString
            }
        }
    }

    let open: (URL) -> Sheet?
    let api: LiveAPI?
    @State private var destination: Sheet?
    @State private var videoPrompt = ""

    func body(content: Content) -> some View {
        content
            .onOpenURL { url in
                if let sheet = open(url) { destination = sheet }
            }
            .sheet(item: $destination, onDismiss: { videoPrompt = "" }) { sheet in
                switch sheet {
                case .tasks: FadedWorkDockSheet()
                case .studio: SongStudioView(api: api)
                case .song(let selection):
                    NavigationStack {
                        SongResultView(selection: selection, api: api)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("Tilbage", systemImage: "chevron.left") { destination = nil }
                                }
                            }
                    }
                case .missingSong:
                    NavigationStack {
                        ContentUnavailableView("Sangen er ikke tilgængelig", systemImage: "music.note",
                            description: Text("Tjek forbindelsen til den PC, der lavede sangen. Sangen kan også være slettet."))
                            .toolbar { Button("Tilbage") { destination = nil } }
                    }
                case .video:
                    NavigationStack {
                        ScrollView { PhoneVideoPanel(prompt: $videoPrompt).padding() }
                            .musePageSurface()
                            .navigationTitle("Video på iPhone")
                            .toolbar { Button("Luk") { destination = nil } }
                    }
                }
            }
    }
}

/// A read-only view of the same journal as chat. A queued job is never
/// described as running, and the dock never renders a name or a prompt.
@MainActor struct FadedWorkDockEntry: View {
    var compact = false
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.scenePhase) private var phase
    @State private var showing = false

    static func current(_ task: AgentRecord) -> Bool {
        task.owner != VillageBot.lumiID &&
            (task.state == .running || task.state == .queued || task.state == .awaitingApproval)
    }

    var body: some View {
        ZStack {
            if phase == .active, verticalSize != .compact {
                let totals = agent.records.reduce(into: (waiting: 0, queued: 0, running: 0)) { totals, task in
                    guard Self.current(task) else { return }
                    switch task.state {
                    case .awaitingApproval: totals.waiting += 1
                    case .queued: totals.queued += 1
                    default: totals.running += 1
                    }
                }
                let waiting = totals.waiting
                let queued = totals.queued
                let running = totals.running
                let count = waiting + queued + running
                if count > 0 {
                    let summary = [waiting > 0 ? "\(waiting) afventer dig" : nil,
                                   running > 0 ? "\(running) i gang" : nil,
                                   queued > 0 ? "\(queued) i kø" : nil]
                        .compactMap { $0 }.joined(separator: " · ")
                    Button { showing = true } label: {
                        HStack(spacing: 6) {
                            Image(systemName: waiting > 0 ? "hand.raised.fill" : "list.bullet.rectangle")
                            ViewThatFits(in: .horizontal) {
                                if !compact { Text(summary).fixedSize() }
                                Text("\(count)").monospacedDigit()
                            }
                            if !compact { Image(systemName: "chevron.up").font(.caption2.weight(.bold)) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .fadedGlassSurface(radius: 16)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Åbn opgaver. " + summary)
                }
            }
        }
        // Keep the destination mounted when a task finishes or the user stops it.
        .sheet(isPresented: $showing) { FadedWorkDockSheet() }
    }
}

@MainActor private struct FadedWorkDockSheet: View {
    private struct Target: Hashable {
        let id: UUID
        let owner: UUID
    }
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss

    private var owners: [UUID: String] {
        let bots = VillageBot.list(from: MigratedAppData.shared.villageBots)
        var names = [ChatView.mainPreferenceOwnerID: "FadedAI"]
        for bot in bots where bot.id != VillageBot.lumiID && names[bot.id] == nil {
            names[bot.id] = bot.name
        }
        return names
    }

    var body: some View {
        let tasks = AgentWorkProjection.ordered(agent.records.filter { FadedWorkDockEntry.current($0) })
        let names = owners
        return NavigationStack {
            List {
                if tasks.isEmpty {
                    Text("Der er ingen aktive opgaver lige nu. Du kan finde resultatet i samtalen.")
                }
                ForEach(tasks) { task in
                    if let name = names[task.owner] {
                        NavigationLink(value: Target(id: task.id, owner: task.owner)) {
                            VStack(alignment: .leading, spacing: 5) {
                                let badge = names.values.filter { $0 == name }.count > 1
                                    ? name + " · " + String(task.owner.uuidString.prefix(6)) : name
                                Text(badge + " · " + (task.cloudProvider.map { "Cloud · " + $0 } ?? "iPhone"))
                                    .font(.subheadline.weight(.semibold))
                                Text(verbatim: task.goal).lineLimit(2)
                                Text(status(task) + " · " + task.updated.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(minHeight: 44, alignment: .leading)
                        }
                    } else {
                        Label("Profilen til denne opgave er ikke tilgængelig.", systemImage: "lock")
                    }
                }
            }
            .scrollContentBackground(.hidden).background { FadedBackground() }
            .navigationTitle("Aktive opgaver").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
            .navigationDestination(for: Target.self) { target in
                if names[target.owner] != nil {
                    PhoneAgentTaskDetail(id: target.id, owner: target.owner)
                } else {
                    Label("Profilen er ikke tilgængelig.", systemImage: "lock")
                }
            }
        }
        .privacySensitive()
        .opacity(phase == .active ? 1 : 0)
        .accessibilityHidden(phase != .active)
        .allowsHitTesting(phase == .active)
    }

    private func status(_ task: AgentRecord) -> String {
        switch task.state {
        case .awaitingApproval: "Afventer din godkendelse"
        case .queued: "I kø"
        case .running: "Arbejder"
        case .paused: "På pause"
        case .completed: "Færdig"
        case .needsHelp: "Mangler oplysninger"
        }
    }
}

/// Leave the transcript and composer room only while this window has a docked keyboard.
struct FadedDockKeyboardVisibility: ViewModifier {
    @State private var obscured = false

    func body(content: Content) -> some View {
        content
            .frame(height: obscured ? 0 : nil).clipped()
            .allowsHitTesting(!obscured)
            .accessibilityHidden(obscured)
            .background {
                FadedDockKeyboardProbe { obscured = $0 }
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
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
        .fadedWallpaperPaused(!isSelected)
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
            if let gesture = overflow.interactivePopGestureRecognizer, gesture.isEnabled {
                gesture.isEnabled = false
            }
        }
    }
}


enum FadedMoreDestination {
    case chat, code, entertainment, music, allTabs, work, village, codeAddOns, agents, arcade, clips
    case holdchat, activity, pages
    case imageBrief(String)
    case video, images, privateStudio, notes, projects, backup, savedVideos, team, models, settings, connections, pcStatus, search
    case module(String)
}

@MainActor enum FadedMoreScreenData {
    static var bots: [VillageBot] {
        VillageBot.list(from: MigratedAppData.shared.villageBots)
    }
}

struct MoreSnapshot {
    let path: NavigationPath
    let finder: String
    let studio: Bool
}

private struct FadedMoreScreen: View {
    private enum Page: Hashable { case lookbook, powerHub, atlas, help, creativeStudio, memory, safety, vault, gmail }

    let modules: [ModuleTab]
    let demo: Bool
    let api: LiveAPI?
    @Binding var lookPreset: V0LookPreset?
    private let close: () -> Void
    @Binding private var studioShortcut: Bool
    @State private var startInStudio: Bool
    private let route: (FadedMoreDestination, MoreSnapshot) -> Void
    private var open: (FadedMoreDestination) -> Void {
        { destination in
            route(destination, MoreSnapshot(path: path, finder: finder, studio: startInStudio))
        }
    }
    @State private var path = NavigationPath()
    @State private var projectExport: FadedProjectExport?
    @State private var exportingProjects = false
    @State private var shortcutError: String?
    @State private var copiedOverview = false
    @AppStorage("fadedai.more.compactRows") private var compactRows = false
    @State private var finder = ""
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.fadedPalette) private var palette

    init(modules: [ModuleTab], api: LiveAPI?, lookPreset: Binding<V0LookPreset?>, startInStudio: Binding<Bool>, demo: Bool,
         snapshot: MoreSnapshot?, close: @escaping () -> Void,
         open: @escaping (FadedMoreDestination, MoreSnapshot) -> Void) {
        self.demo = demo
        self.modules = modules
        self.api = api
        _lookPreset = lookPreset
        self.close = close
        _studioShortcut = startInStudio
        _startInStudio = State(initialValue: snapshot?.studio ?? startInStudio.wrappedValue)
        if let snapshot {
            _path = State(initialValue: snapshot.path)
            _finder = State(initialValue: snapshot.finder)
        } else if startInStudio.wrappedValue { _path = State(initialValue: NavigationPath([Page.creativeStudio])) }
        self.route = open
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(palette.secondary)
                        TextField("Find en funktion", text: $finder).autocorrectionDisabled()
                        if !finder.isEmpty {
                            Button("Ryd", systemImage: "xmark.circle.fill") { finder = "" }.labelStyle(.iconOnly)
                        }
                    }.frame(minHeight: 40)
                }.listRowBackground(rowFill)
                if finder.isEmpty {
                    Section("Genveje") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 10)], spacing: 10) {
                            tile("Gmail", "envelope", .red) { path.append(Page.gmail) }
                            tile("Film", "film", .indigo) { open(.entertainment) }
                            tile("Musik", "music.note", .pink) { open(.music) }
                            tile("Pages", "chart.xyaxis.line", .orange) { open(.pages) }
                        }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    }
                }
                Section("Alle funktioner") {
                    row("Arbejde", "Opgaver og gemte resultater", FadedActionSymbol.work, .work)
                    row("Agenter", "Åbn agenternes arbejdsrum", "person.2", .agents)
                    link("Skab", "Billeder, video, musik og klip", "sparkles", .creativeStudio)
                    row("Forbindelser", "Konti, apps og integrationer", "link", .connections)
                    row("Indstillinger", "Udseende, stemme og modeller", "slider.horizontal.3", .settings)
                    row("Alle faner", "Tilpas navigation og fanehjul", "square.grid.2x2", .allTabs)
                    if !finder.isEmpty {
                        link("Gmail", "Mail og indbakke", "envelope", .gmail)
                        row("Film", "TV, Chromecast og baggrund", "film", .entertainment)
                        row("Musik", "Sange og playlister", "music.note", .music)
                        row("Video", "Video Studio", "video", .video)
                        row("Billeder", "Billedstudie", "photo", .images)
                    }
                }
                Section("Mit arbejde") {
                    row("Arkade", "Find spil og åbn dit bibliotek", "gamecontroller", .arcade)
                    row("Klip", "Rediger og eksportér", "scissors", .clips)
                    row("Chat", "Fortsæt samtalen", FadedActionSymbol.chat, .chat)
                    row("Landsbyen", "Besøg dine AI’er", "house.lodge", .village)
                }
                Section("Overblik og kontrol") {
                    row("Søg i FadedAI", "Find dit indhold", "magnifyingglass", .search)
                    row("PC-status", "Tjek den tilsluttede PC", "stethoscope", .pcStatus)
                    row("Aktivitet", "Se seneste jobs, status og udbakke", "bell", .activity)
                    row("Pages", "Åbn dine dashboards", "rectangle.3.group", .pages)
                    link("Sikkerhedscentral", "Data, forbindelser og godkendelser", "shield", .safety)
                }
                Section("Skab og saml") {
                    row("Holdchat", "Flere perspektiver i én samtale", "bubble.left.and.bubble.right", .holdchat)
                    row("Privat chat", "Åbn med Face ID eller Touch ID", "lock.shield", .privateStudio)
                    row("Noter", "Skriv og genfind noter", "note.text", .notes)
                    row("Projekter", "Find og redigér dine kladder", "folder", .projects)
                    row("Gemte videoer", "Afspil dine færdige videoer", "film.stack", .savedVideos)
                }
                Section("Gør det til dit") {
                    link("Fælles Vault", "Gem logins til dig selv og dine agenter", "lock.doc", .vault)
                    link("Hukommelse", "Vælg selv, hvad dine bots skal huske", "brain.head.profile", .memory)
                    row("Holdet", "Se dine AI’er og deres roller", "person.2", .team)
                    row("Modeller", "Administrér modeller på telefon og PC", "sparkles", .models)
                    link("Lookbook", "Skift baggrund, kort og bundmenu", "paintpalette", .lookbook)
                }
                if finder.isEmpty {
                Section("Hurtigt fra Mere") {
                    row("Eksport", "Gem en sikkerhedskopi af dine data", "square.and.arrow.up", .backup)
                    Button {
                        copyOverview()
                    } label: {
                        rowLabel("Kopiér overblik", "Kopiér antal lokale projekter og bots", "doc.on.clipboard")
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(rowFill)
                    if copiedOverview {
                        FadedDetailText("Overblik kopieret.")
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                }
                }
                Section("Udvidelser") {
                    row("Code Bot", "Åbn dit kodeværksted", "chevron.left.forwardslash.chevron.right", .code)
                    row("Tilføjelser", "Dine installerede sider og værktøjer fra Code Bot", "square.stack.3d.up", .codeAddOns)
                    ForEach(modules) { tab in
                        row(tab.title, "Åbn på din tilsluttede PC", "square.grid.2x2", .module(tab.id))
                    }
                }
                Section("Opdag mere") {
                    link("Hvad kan jeg?", "Få hjælp til at bruge FadedAI", "questionmark.circle", .help)
                    link("Funktionsatlas", "Se funktioner og idéer undervejs", "map", .atlas)
                    link("Værktøjskasse", "50 + 50 + 50 · Genveje, værktøjer og visuelle valg", "square.grid.2x2", .powerHub)
                }
                if !finder.isEmpty {
                    Button("Søg i dit indhold") { open(.search) }
                } else {
                Section {
                    VStack(spacing: FadedSpacing.s) {
                        Text("fadedai").font(FadedTypography.action).foregroundStyle(palette.text)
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
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background(FadedBackground())
            .navigationTitle("Mere")
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .gmail:
                    if demo { ContentUnavailableView("Gmail", systemImage: "envelope", description: Text("Åbn din egen profil for at læse mail.")) }
                    else if ComposioPhoneKey.exists() { GmailReadView(api: nil, onUse: nil) }
                    else if let api { GmailReadView(api: api, onUse: nil) }
                    else { PhoneServiceSetup(service: .composio, api: nil) }
                case .lookbook: V0LookbookView(selection: $lookPreset)
                case .powerHub:
                    V0PowerHubView(actions: powerActions, openLookbook: { path.append(Page.lookbook) },
                       tryAuroraGlass: { lookPreset = .auroraGlass },
                       resetAppearance: { lookPreset = nil },
                       resolveSourceAction: resolvePowerAction)
                case .atlas: V0FeatureAtlasView()
                case .help: V0HelpView()
                case .creativeStudio:
                    V0CreativeStudioView(openVideo: { open(.video) }, openImages: { open(.imageBrief($0)) }, api: api, showRecentClips: !demo)
                        .navigationBarBackButtonHidden(startInStudio)
                        .toolbar {
                            if startInStudio {
                                ToolbarItem(placement: .topBarLeading) {
                                    Button("Tilbage", systemImage: "chevron.left", action: close)
                                }
                            }
                        }
                case .memory: FadedMemoryOverview(bots: FadedMoreScreenData.bots)
                case .vault: PersonalVaultView()
                case .safety:
                    FadedSafetyOverview(openMemory: { path.append(Page.memory) }, open: open)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(compactRows ? "Vis detaljer" : "Kort liste") { compactRows.toggle() }
                        .accessibilityValue(compactRows ? "Kort liste" : "Viser beskrivelser")
                }
                ToolbarItem(placement: .confirmationAction) { Button("Tilbage", action: close) }
            }
        }
        // Opening Skab from Mere → Alle faner should pop back to Mere, preserving its search.
        .onChange(of: studioShortcut) { _, requested in
            guard requested, !startInStudio else { return }
            path.append(Page.creativeStudio)
            studioShortcut = false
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
            ("chat", "Chat", FadedActionSymbol.chat, .chat),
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

    private var rowFill: Color {
        contrast == .increased ? palette.card : (lookPreset?.cardColor(in: palette) ?? palette.card)
    }

    private func tile(_ title: String, _ symbol: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                if title == "Gmail" {
                    ZStack {
                        if let picture = MusePlace.buttonImage("envelope", palette: palette) {
                            MuseThumbnail(image: picture, height: 96)
                        }
                        ComposioLogo(slug: "gmail", size: 38).padding(6).background(.white, in: RoundedRectangle(cornerRadius: 12))
                    }.frame(height: 96)
                } else if let picture = MusePlace.buttonImage(symbol, palette: palette) {
                    MuseThumbnail(image: picture, height: 96)
                } else {
                    Image(systemName: symbol).font(.title.bold()).foregroundStyle(.white)
                        .frame(width: 54, height: 54).background(color.gradient, in: RoundedRectangle(cornerRadius: 15))
                }
                Text(title).font(.subheadline.weight(.semibold))
            }.frame(maxWidth: .infinity).padding(6)
                .background(rowFill, in: RoundedRectangle(cornerRadius: 18))
                .contentShape(Rectangle())
        }.buttonStyle(MusePress())
    }

    private func matches(_ title: String, _ detail: String) -> Bool {
        finder.split(whereSeparator: { $0.isWhitespace }).allSatisfy {
            (title + " " + detail).localizedStandardContains(String($0))
        }
    }

    @ViewBuilder private func row(_ title: String, _ detail: String, _ icon: String, _ destination: FadedMoreDestination) -> some View {
        if matches(title, detail) {
            Button { open(destination) } label: { rowLabel(title, detail, icon) }
                .buttonStyle(.plain).listRowBackground(rowFill)
        }
    }

    @ViewBuilder private func link(_ title: String, _ detail: String, _ icon: String, _ page: Page) -> some View {
        if matches(title, detail) {
            NavigationLink(value: page) { rowLabel(title, detail, icon, showsChevron: false) }
                .listRowBackground(rowFill)
        }
    }

    private func rowLabel(_ title: String, _ detail: String, _ icon: String, showsChevron: Bool = true) -> some View {
        FadedNavigationRow(title: title, detail: compactRows ? "" : detail, icon: icon, showsChevron: showsChevron)
            .accessibilityHint(compactRows ? detail : "")
    }
}

private struct FadedMemoryOverview: View {
    let bots: [VillageBot]
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        List {
            Section {
                FadedDetailText("Vælg en bot for at se og redigere de noter, du selv har gemt til den.")
                if bots.isEmpty {
                    FadedDetailText("Opret en bot i Landsbyen for at gemme hukommelse.")
                }
                ForEach(bots) { bot in
                    NavigationLink(value: bot.id) {
                        Label(bot.name, systemImage: "brain.head.profile").frame(minHeight: 44)
                    }
                }
            }.listRowBackground(palette.card)
        }
        .scrollContentBackground(.hidden)
        .background(FadedBackground())
        .navigationTitle("Hukommelse")
        .navigationDestination(for: UUID.self) { TeamBotNotebook(botID: $0) }
    }
}

private struct FadedSafetyOverview: View {
    @Environment(\.fadedPalette) private var palette
    let openMemory: () -> Void
    let open: (FadedMoreDestination) -> Void

    var body: some View {
        List {
            Section("Dine data og godkendelser") {
                FadedDetailText("Kodeforslag kan gennemgås, før du godkender ændringer.")
                FadedDetailText("Privat Studio har sin egen session på telefonen.")
                Button("Hukommelse", systemImage: "brain.head.profile", action: openMemory)
                Button("Åbn Privat Studio", systemImage: "lock.shield") { open(.privateStudio) }
            }.listRowBackground(palette.card)
            Section("Administrér") {
                Button("Forbindelser", systemImage: "link") { open(.connections) }
                Button("Sikkerhedskopi og gendannelse", systemImage: "externaldrive") { open(.backup) }
                Button("Indstillinger", systemImage: "gearshape") { open(.settings) }
            }.listRowBackground(palette.card)
        }
        .scrollContentBackground(.hidden)
        .background(FadedBackground())
        .navigationTitle("Sikkerhedscentral")
    }
}

struct V0HelpView: View {
    @Environment(\.fadedPalette) private var palette
    private enum Page: Hashable { case atlas }

    private let topics = [
        ("Hvad virker i FadedAI?", "Du kan chatte, arbejde med projekter og bruge dine lokale modeller. PC-funktioner åbnes via QR-login."),
        ("Hvor gemmes mine kladder?", "Projekter gemmes lokalt på din iPhone. Åbn et projekt fra Mere for at redigere det, eller hold fingeren på det for at dele det som tekst."),
        ("Hvordan bruger jeg Code Bot?", "Vælg Byg en fane for at afprøve en miniapp på iPhone. Ved ændringer kan du sammenligne med den gemte version. Til filer på PC’en skal du forbinde den først."),
        ("Hvordan installerer jeg på iPhone?", "Installer FadedAI fra den IPA, du bruger til at teste. Åbn QR-login på forsiden for at parre med PC’en."),
        ("Kan jeg bruge iOS Genveje?", "Find FadedAI i appen Genveje for blandt andet at åbne chat, video og billeder."),
        ("Hvad viser Funktionsatlas?", "Her kan du se idéer og hvilke funktioner der stadig mangler at blive tilsluttet.")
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
            .listRowBackground(palette.card)
        }
        .scrollContentBackground(.hidden)
        .background(FadedBackground())
        .navigationTitle("Hvad kan jeg?")
        .navigationDestination(for: Page.self) { _ in V0FeatureAtlasView() }
    }
}
