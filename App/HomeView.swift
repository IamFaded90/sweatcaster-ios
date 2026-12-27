// Hovedvisningen ejer appens tilstand, faner og navigation.

import SwiftUI
import UIKit
import Combine
import CastBrowserFeature
import PhoneAgentCore

struct Home: View {
    enum InitialScreen: Hashable { case landing, dashboard, dashboardActivity, videoClips, videoFolders, videoFolderClips }

    let onScreenAppeared: ((InitialScreen) -> Void)?
    let onVideoFoldersAppeared: ((String) -> Bool)?
    let onDashboardAppeared: ((@escaping () -> Void) -> Void)?

    @MainActor init(model: Model? = nil, onVideoFoldersAppeared: ((String) -> Bool)? = nil,
                    onDashboardAppeared: ((@escaping () -> Void) -> Void)? = nil,
                    onScreenAppeared: ((InitialScreen) -> Void)? = nil) {
        _model = State(initialValue: model ?? Model())
        self.onScreenAppeared = onScreenAppeared
        self.onVideoFoldersAppeared = onVideoFoldersAppeared
        self.onDashboardAppeared = onDashboardAppeared
    }

    enum SettingsCategory: String, CaseIterable, Hashable, Sendable {
        case connection = "Forbindelse", models = "AI-modeller", appearance = "Udseende", diagnostics = "Fejlfinding"

        var icon: String {
            switch self {
            case .connection: "network"
            case .models: "cpu"
            case .appearance: "paintpalette"
            case .diagnostics: "stethoscope"
            }
        }

        var detail: String {
            switch self {
            case .connection: "PC, netværk og dine tilsluttede konti"
            case .models: "Telefonmodeller, hentning og AI på nettet"
            case .appearance: "Tema, tekst, stemmer og lyd"
            case .diagnostics: "Ping, log og lokale data"
            }
        }

        var searchKeywords: String {
            switch self {
            case .connection: "netværk forbindelse IP QR Hjem Tailscale Composio Gmail konti mobildata"
            case .models: "model download hentning lagerplads offline Core ML Apple Foundation Ollama Grok automatisk"
            case .appearance: "baggrund tapet Ink Smoke blå røg uden bevægelse skærm tema Muse mørk lys OLED skrifttype tekststørrelse animation haptik stemmer tale lyd"
            case .diagnostics: "ping fejllog eksport ressourcer notifikationer Live Activity ryd"
            }
        }
    }
    struct StudioToast: Identifiable {
        let id = UUID()
        let text: String
    }
    struct DashboardJob: Codable {
        let id: String
        let mood: Mood
        let status: Stage
        let progress: Double

        init(_ job: Job) {
            id = job.id
            mood = job.mood
            status = job.status
            progress = job.progress
        }
    }
    struct SearchBot: Identifiable {
        enum Entry { case profile, chat(VillageBot), harperSetup }
        let id: UUID
        var entry = Entry.profile
        var opensAction: UUID? = nil
    }
    struct DashboardApproval: Identifiable {
        let id: String
        let api: LiveAPI
    }
    enum SettingsFollowup { case login, models, privateChat, bots, code, export, navigation }
    enum Space: String, CaseIterable, Identifiable {
        case brain = "Brain", notes = "Notes", gallery = "Gallery", tasks = "Tasks", library = "Library"
        case entertainment = "Entertainment", music = "Music"
        case resume = "Continue"
        case privateChat = "PrivateChat"
        case village = "Village"
        case arcade = "Arcade", clips = "GamingClips"
        var id: Self { self }
    }
    private enum TabDestination: Equatable {
        case fixed(Space)
        case video(VideoPage)
        case module(selection: String, targetID: String)
        case codeBot(UUID)
    }
    private enum PrivateTabExit {
        case destination(TabDestination)
        case back
    }
    enum VideoPage: String, CaseIterable, Identifiable {
        case clips = "Klip", recipe = "Opskrift", jobs = "Jobs"
        var id: Self { self }
    }

    @Environment(\.scenePhase) var phase
    @State var model: Model
    @State var showLogin = false
    @State var showDashboardActivity = false
    @State var showAgentAssistant = false
    @State var showMorningOverview = false
    @State var showEvening = false
    @State var showCreativeHub = false
    @State var showPersonalSearch = false
    @State var personalSearchAdvanced = false
    @State var showMoreDestinations = false
    @State var chooseDockTabs = false
    @AppStorage("fadedai.home.nextEvent") var includeNextEventOnHome = false
    @AppStorage("fadedai.home.reminders") var includeHomeReminders = false
    @State var showCreativeStudioShortcut = false
    @State var showFadedCamera = false
    @State var showProjects = false
    @State var showHoldchatFromMore = false
    @State var showBackupFromMore = false
    @AppStorage(AppStorageKeys.appearanceLookPreset) var v0LookPresetID = ""
    @State var moreSnapshot: MoreSnapshot?
    @State var enteredWithoutPC = false
    @State var showSettings = false
    @State var showClaudeFunctions = false
    @State var showPages = false
    @State var showPCStatus = false
    @State var showCodeAddOns = false
    @State var showingBackupTools = false
    @State var settingsPath: [SettingsCategory] = []
    @State var showConnections = false
    @State var pairAfterConnections = false
    @State var showTeam = false
    @State var teamSidebarCompact = false
    @State var dashboardApproval: DashboardApproval?
    @State var showAttentionQueue = false
    @AppStorage("faded.home.weather.v1") var dashboardWeather = false
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    var teamPinned: Bool { UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular }
    @State var settingsFollowup: SettingsFollowup?
    @State var recentChats: [ChatTurn] = []
    var dashboardChatPreviews: Data { MigratedAppData.shared.dashboardPreviews }
    @State var dashboardRefresh: Task<Void, Never>?
    @State var cachedJobs: [DashboardJob] = []
    @State var cachedJobAddress = ""
    @State var showSearch = false
    @State var searchRecords: [FadedSearchRecord] = []
    @State var searchLoad: Task<Void, Never>?
    @State var searchDestination: FadedSearchDestination?
    @State var searchBot: SearchBot?
    @State var searchChatQuery = ""
    @State var recentChatTurnID: UUID?
    @State var searchVideoJobID: String?
    @State var searchCodePath: String?
    @State var showNotes = false
    @State var queuedChatCount = 0
    @State var chatReviewCount = 0
    @State var pingResult: String?
    @State var pinging = false
    @AppStorage(AppStorageKeys.studioImagesAutoSavePhotos) var saveImagesToPhotos = false
    @AppStorage(AppStorageKeys.appearanceTheme) var theme = FadedTheme.faded
    @AppStorage(AppStorageKeys.appearanceMode) var appearanceMode = FadedAppearance.system
    @AppStorage(AppStorageKeys.chatAutoModelRouter) var autoModelRouter = false
    @Environment(\.colorScheme) private var systemScheme
    @AppStorage(AppStorageKeys.chatVoiceMode) var readChatAloud = false
    @AppStorage(AppStorageKeys.aiShowTools) var showChatTools = true
    @AppStorage(AppStorageKeys.liveActivityEnabled) var liveActivityEnabled = true
    @State var diagnosticsExport: DiagnosticsExport?
    @State var diagnosticsError = false
    @State var media: Media?
    @State var showChat = false
    @State var newChatRequest: UUID?
    @State var homeChatFocus = false
    @State var homeEntry = HomeChatEntry()
    @State var demoEntry = HomeChatEntry()
    @State var showHomeGuide = false
    @State var showHomeCheck = false
    @AppStorage(HomeGuide.seenKey) var hasSeenHomeGuide = false
    @State var preferPhoneInChat = false
    private struct TabStep {
        let destination: TabDestination
        let menu: MoreSnapshot?
    }
    @State private var tabHistory: [TabStep] = []
    @State private var appliedVideoPage: VideoPage?
    @State private var restoredNavigation = false
    @State var errorDetails = false
    @AccessibilityFocusState var errorFocus: Bool
    @AccessibilityFocusState var jobsFocus: Bool
    @State var showJobs = 0
    @State var space: Space = .brain
    @State var moduleTabs: [ModuleTab] = []
    @State private var moduleAddress: String?
    @State private var moduleTargetID: String?
    @State var selectedModuleTab: String?
    @State private var codeBotTabLibrary = CodeBotTabLibrary.shared
    @State private var selectedCodeBotTabID: UUID?
    @State var showHelp = false
    @State var showCodeWorkspace = false
    @State var showPhoneModels = false
    @State private var finishPrivateTab: (() -> Bool)?
    private var privateTabUnlocked: Bool { finishPrivateTab != nil }
    @AppStorage(PrivateStudioArchive.autoClearKey) private var privateAutoClear = true
    @State private var pendingPrivateTabExit: PrivateTabExit?
    @State var showOfflineStudio = false
    @State var showBots = false
    @State var showNewBot = false
    @State var studioPage: OfflineStudio.Page = .chat
    @State var studioImagePrompt = ""
    @State var imagePromptAfterChat: String?
    @State var privateStudioAfterChat = false
    @State var agentsAfterChat = false
    @State var studioToast: StudioToast?
    @State var nsfwSessionUnlocked = false
    @State var showSavedVideos = false
    @State var savedVideos: [URL] = []
    @State var savedVideoEntries: [SavedVideoEntry] = []
    @State var savedVideoContinue: SavedVideoContinue?
    @State var libraryNotice: String?
    @State var pendingLocalDeletion: URL?
    @State var localDeletionError = false
    @State var pcDeletion: (id: String, api: LiveAPI)?
    @State var failedJobDeletion: (id: String, api: LiveAPI)?
    @State var unavailableJobDeletion: (ids: [String], api: LiveAPI)?
    @State var deletingPCVideo = false
    @AppStorage(AppStorageKeys.appTextScale) var textScale = 0.0
    @Environment(\.dynamicTypeSize) var videoTypeSize
    @State var videoPage: VideoPage = .clips
    @State var videoQualityTarget: String?
    @State var videoQualityNotice: String?
    @State var clipGame = ""
    @State var shortClips = false
    @State var recentJobsFirst = false
    @State var clipDateRange = 0
    @State var selectedGameFolder: String?
    @State var clipRoots: [V2ClipRoots.Root] = []
    @State var folderPages: [String: [Clip]] = [:]
    @State var folderPageNotices: [String: String] = [:]
    @State var folderNotice: String?
    @State var videoFolderServer: String?
    @State var legacyClipCatalog = false
    @State var catalogLoading: UUID?
    @State var pageLoading: UUID?
    @State var videoStartNotice: String?
    @State var handledVideoJobRequest: Int?
    @State var saveVideoNotice: String?
    @State var hiddenJobs = Set<String>()
    @AppStorage(AppStorageKeys.videoHiddenUnavailableJobs) var archivedVideoJobsData = Data()
    @AppStorage(AppStorageKeys.spacesOnboarded) var onboarded = false
    @AppStorage(AppStorageKeys.spacesFont) var font = "Standard"
    @AppStorage(FadedSmokeStyle.key) var smokeStyle = FadedSmokeStyle.ink
    @AppStorage(AppStorageKeys.spacesMotion) var motion = true
    @AppStorage(AppStorageKeys.spacesShortcut) var shortcut = ""
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @AppStorage(AppStorageKeys.videoLastMood) var selectedVideoMood: Mood = .hype
    @State var jobFilter = 0
    @AppStorage(AppStorageKeys.qolConfirmVideo) var confirmVideoStart = true
    @AppStorage(AppStorageKeys.qolCompactClips) var compactClipCards = false
    @AppStorage(AppStorageKeys.qolShowDurations) var showClipDurations = true
    @AppStorage(AppStorageKeys.qolJobDetails) var showJobDetails = false
    @AppStorage(AppStorageKeys.qolKeepAwake) var keepScreenAwake = false
    @AppStorage(AppStorageKeys.qolHaptics) var appHaptics = true
    @AppStorage(AppStorageKeys.qolReduceMotion) var calmMotion = false
    @AppStorage(AppStorageKeys.qolRememberSpace) var rememberLastSpace = true
    @AppStorage(AppStorageKeys.qolAutoRefreshTabs) var autoRefreshTabs = true
    @AppStorage(AppStorageKeys.qolConnectionBanner) var showConnectionBanner = true
    @AppStorage(AppStorageKeys.qolLastSpace) private var lastSpace = Space.brain.rawValue
    @State var pendingVideoMood: Mood?

    var palette: FadedPalette {
        FadedPalette(theme: appearanceMode.resolve(theme: theme, system: systemScheme))
    }

    @State var shareResult: Media?

    var privateStudioPresented: Bool { space == .privateChat || (showOfflineStudio && studioPage == .chat) }

    var codeBotTabs: [CodeBotTab] { model.isDemo ? [] : codeBotTabLibrary.tabs }

    var selectedCodeBotWheelID: String? {
        codeBotTabs.first { $0.id == selectedCodeBotTabID }?.wheelID
    }

    var visibleModuleTarget: String? {
        guard !privateStudioPresented, !model.isDemo, moduleAddress == model.address,
              let live = model.api as? LiveAPI, moduleTargetID == live.queueTargetID else { return nil }
        return live.queueTargetID
    }

    private var currentDestination: TabDestination {
        if let id = selectedCodeBotTabID, selectedCodeBotWheelID != nil { return .codeBot(id) }
        if let selection = selectedModuleTab, let targetID = visibleModuleTarget {
            return .module(selection: selection, targetID: targetID)
        }
        return space == .gallery ? .video(videoPage) : .fixed(space)
    }

    var homeContent: some View {
        // Reserve actual layout space outside TabView's UIKit navigation hosts.
        // An outer safeAreaInset can leave their bottom composers under the dock.
        // Intrinsic dock height also accounts for the player and larger text.
        VStack(spacing: 0) {
            if !privateStudioPresented && !model.isDemo && !showChat && space != .notes && space != .privateChat {
                MuseActivityStrip(connected: model.connected,
                                  hasPC: !model.needsPairing && !model.address.isEmpty,
                                  videoStamp: model.connected && model.jobs.contains { $0.status.active && $0.status != .queued }
                                      ? LiveObservation.stamp(model.jobsObservationWindow) : nil,
                                  codeStamp: model.connected && model.observedCodeJobs.contains { $0.status == "running" }
                                      ? LiveObservation.stamp(model.codeJobsObservationWindow) : nil,
                                  showPC: space == .library || space == .tasks)
            }
            EntertainmentView(isSelected: selectedHomeTab == Space.entertainment.rawValue,
                              background: AnyView(homeBackground),
                              showsPlaybackControls: !privateStudioPresented,
                              api: model.isDemo ? nil : model.api as? LiveAPI,
                              savedHomeAddress: model.savedAddresses[.home],
                              onOpen: { selectTab(.entertainment) }, onBack: goBack) {
                homeTabs
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            let showsDock = space != .village && (space != .privateChat || !privateTabUnlocked)
            Group {
                if showsDock {
                    spacesBar.modifier(FadedDockKeyboardVisibility())
                        .transition(FadedMotion.appear(reduceMotion: reduceMotion || calmMotion))
                }
            }
            .animation(FadedMotion.navigationAnimation(reduceMotion: reduceMotion || calmMotion), value: showsDock)
        }
        .accessibilityHidden(showMoreDestinations)
        .overlay {
            if showMoreDestinations {
                moreLayer.transition(FadedMotion.appear(reduceMotion: reduceMotion || calmMotion))
            }
        }
        .animation(FadedMotion.navigationAnimation(reduceMotion: reduceMotion || calmMotion), value: showMoreDestinations)
        .modifier(PhoneAgendaDelivery(api: model.isDemo || privateStudioPresented || !model.connected ? nil : model.api as? LiveAPI))
        .modifier(ArianCaseDelivery(api: model.isDemo || privateStudioPresented || !model.connected ? nil : model.api as? LiveAPI))
        .onChange(of: videoPage) { old, new in
            // Direct picker and recipe changes bypass navigate. Applying an existing
            // history entry must not add the page we just left back to the stack.
            defer { appliedVideoPage = nil }
            guard currentDestination == .video(new), appliedVideoPage != new else { return }
            remember(.video(old), menu: nil)
        }
        .onChange(of: showJobs) {
            navigate(to: .video(.jobs))
        }
        .onChange(of: privateStudioPresented, initial: true) {
            if phase == .active { PCChatBackgroundDelivery.setPrivateSession(privateStudioPresented) }
        }
        .onChange(of: phase) {
            if phase == .active { PCChatBackgroundDelivery.setPrivateSession(privateStudioPresented) }
            if phase == .active, codeBotTabLibrary.loadFailed { codeBotTabLibrary.reload() }
            if phase == .background && !model.isDemo && !privateStudioPresented {
                PCChatBackgroundDelivery.schedule(using: model.api as? LiveAPI)
            }
        }
        .task(id: "\(model.isDemo):\(model.address):\((model.api as? LiveAPI)?.queueTargetID ?? ""):\(model.connected):\(phase == .active && !privateStudioPresented)") {
            if phase == .active && !privateStudioPresented { await loadModuleTabs() }
        }
        .task(id: "watches:\(model.isDemo):\((model.api as? LiveAPI)?.queueTargetID ?? ""):\(phase == .active && !privateStudioPresented)") {
            guard !model.isDemo, phase == .active, !privateStudioPresented else { return }
            while !Task.isCancelled {
                await AssistantWatches.shared.check(api: model.api as? LiveAPI)
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        .task(id: "pages:\(model.isDemo):\(phase == .active && !privateStudioPresented)") {
            guard !model.isDemo, phase == .active, !privateStudioPresented else { return }
            while !Task.isCancelled {
                await AssistantPageUpdates.checkDue()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        .onChange(of: space) { _, value in
            if value == .brain { refreshDashboard() }
            if value != .notes { homeChatFocus = false }
            if rememberLastSpace { lastSpace = resumableSpace(value).rawValue }
            if autoRefreshTabs && !model.isDemo && !privateStudioPresented { Task { await model.refresh() } }
        }
        .onChange(of: rememberLastSpace) { _, remember in
            lastSpace = remember ? resumableSpace(space).rawValue : Space.brain.rawValue
        }
        .onChange(of: codeBotTabs.map(\.id)) { _, ids in
            if let id = selectedCodeBotTabID, !ids.contains(id) { selectedCodeBotTabID = nil }
        }
        .onAppear {
            if !restoredNavigation {
                restoredNavigation = true
                if tabHistory.isEmpty, rememberLastSpace, let saved = Space(rawValue: lastSpace) { space = resumableSpace(saved) }
            }
            refreshDashboard()
        }
    }

    // Shared by the tab selection and the embedded chat focus in HomePresentation.swift.
    var selectedHomeTab: String {
        if let selectedCodeBotWheelID { return selectedCodeBotWheelID }
        if case .module(let selection, _) = currentDestination { return selection }
        // Both entries use one live village engine and preserve its map and selection.
        return (space == .village ? Space.tasks : space).rawValue
    }

    private var homeTabs: some View {
        TabView(selection: Binding(get: { selectedHomeTab }, set: { value in
            guard !privateStudioPresented, value != selectedHomeTab else { return }
            if let fixed = Space(rawValue: value) { selectTab(fixed) }
            else { selectDynamicTab(value) }
        })) {
            DeferredHomeTab(isSelected: selectedHomeTab == Space.brain.rawValue) { AnyView(homeTab) }
                .toolbarVisibility(.hidden, for: .tabBar)
                .tabItem { Label("Hjem", systemImage: "house.fill") }.tag(Space.brain.rawValue)
            DeferredHomeTab(isSelected: selectedHomeTab == Space.notes.rawValue) { AnyView(chatTab) }
                .toolbarVisibility(.hidden, for: .tabBar)
                .tabItem { Label("Chat", systemImage: FadedActionSymbol.chat) }.tag(Space.notes.rawValue)
            DeferredHomeTab(isSelected: selectedHomeTab == Space.privateChat.rawValue, keepAlive: false) {
                AnyView(OfflineStudio(api: nil, sessionUnlocked: $nsfwSessionUnlocked,
                    onPrivateSessionEnded: showPrivateSessionNotice, initialPage: .chat,
                    ephemeralOnly: true, privateImagePC: model.isDemo || model.needsPairing ? nil : model.api as? LiveAPI,
                    onBack: leavePrivateTabAfterLock,
                    onPrivateUnlockChanged: { finishPrivateTab = $0 }))
            }.toolbarVisibility(.hidden, for: .tabBar)
                .tabItem { Label("Privat chat", systemImage: "lock.shield.fill") }.tag(Space.privateChat.rawValue)
            DeferredHomeTab(isSelected: selectedHomeTab == Space.gallery.rawValue, keepAlive: false) {
                AnyView(videoStudio.onAppear { if videoPage == .clips { onScreenAppeared?(.videoClips) } })
            }
            .toolbarVisibility(.hidden, for: .tabBar)
            .tabItem { Label("Video", systemImage: "film.fill") }.tag(Space.gallery.rawValue)
            DeferredHomeTab(isSelected: selectedHomeTab == Space.tasks.rawValue) {
                AnyView(AgentHub(api: studioAPI, isVisible: selectedHomeTab == Space.tasks.rawValue,
                                 studioUnlocked: $nsfwSessionUnlocked,
                                 onPrivateSessionEnded: showPrivateSessionNotice, onBack: goBack,
                                 experimentalWork: experimentalVillageWork, onExperimentalAction: openExperimentalVillageWork,
                                 villageOnly: space == .village)
                    .environment(\.villagePlannerAPI, studioAPI))
            }
                .toolbarVisibility(.hidden, for: .tabBar)
                .tabItem { Label("Agenter", systemImage: "person.2.fill") }.tag(Space.tasks.rawValue)
            DeferredHomeTab(isSelected: selectedHomeTab == Space.library.rawValue) {
                AnyView(CodeWorkspaceView(api: privateStudioPresented ? nil : model.api as? LiveAPI, onBack: goBack,
                                          pcConnected: model.connected, onConnect: { showConnections = true }))
            }
                .toolbarVisibility(.hidden, for: .tabBar)
                .tabItem { Label("Code Bot", systemImage: "chevron.left.forwardslash.chevron.right") }.tag(Space.library.rawValue)
            DeferredHomeTab(isSelected: selectedHomeTab == Space.music.rawValue) {
                AnyView(MusicView(onBack: goBack, api: studioAPI))
            }
                .toolbarVisibility(.hidden, for: .tabBar)
                .tabItem { Label("Musik", systemImage: "music.note") }.tag(Space.music.rawValue)
            DeferredHomeTab(isSelected: selectedHomeTab == Space.resume.rawValue) {
                model.isDemo
                    ? AnyView(ContentUnavailableView("Arbejde i demoen", systemImage: "tray",
                        description: Text("Dine egne opgaver og filer er skjult, indtil du forlader demoen."))
                        .safeAreaInset(edge: .top, alignment: .leading) {
                            Button("Tilbage", systemImage: "chevron.left", action: goBack)
                                .frame(minHeight: 44).padding(.horizontal)
                        })
                    : AnyView(FadedContinueView(api: studioAPI, open: openEvening, onBack: goBack))
            }.toolbarVisibility(.hidden, for: .tabBar)
                .tabItem { Label("Arbejde", systemImage: FadedActionSymbol.work) }.tag(Space.resume.rawValue)
            Color.clear
                .toolbarVisibility(.hidden, for: .tabBar)
                .tabItem { Label("Film", systemImage: "play.tv") }.tag(Space.entertainment.rawValue)
            DeferredHomeTab(isSelected: selectedHomeTab == Space.arcade.rawValue) {
                AnyView(ArcadeView(onBack: goBack, createCover: { openStudio(.images, prompt: $0) }))
            }.toolbarVisibility(.hidden, for: .tabBar)
                .tabItem { Label("Arkade", systemImage: "gamecontroller.fill") }.tag(Space.arcade.rawValue)
            DeferredHomeTab(isSelected: selectedHomeTab == Space.clips.rawValue) {
                AnyView(GamingClipsView(onBack: goBack))
            }.toolbarVisibility(.hidden, for: .tabBar)
                .tabItem { Label("Klip", systemImage: "timeline.selection") }.tag(Space.clips.rawValue)
            ForEach(codeBotTabs) { tab in
                DeferredHomeTab(isSelected: selectedHomeTab == tab.wheelID, keepAlive: false) {
                    AnyView(CodeBotSavedTabScreen(tab: tab, onBack: goBack))
                }
                .toolbarVisibility(.hidden, for: .tabBar)
                .tabItem { Label(tab.page.title, systemImage: "square.stack") }
                .tag(tab.wheelID)
            }
            if visibleModuleTarget != nil, let api = model.api as? LiveAPI {
                ForEach(moduleTabs) { tab in
                    DeferredHomeTab(isSelected: selectedHomeTab == "module:" + tab.id) {
                        AnyView(ModuleTabView(tab: tab, api: api, onBack: goBack))
                    }
                        .id(api.queueTargetID + ":" + tab.id)
                        .toolbarVisibility(.hidden, for: .tabBar)
                        .tabItem { Label(tab.title, systemImage: "info.circle") }
                        .tag("module:" + tab.id)
                }
            }
        }
    }

    private func loadModuleTabs() async {
        guard !privateStudioPresented else { return }
        let address = model.address
        let targetID = (model.api as? LiveAPI)?.queueTargetID
        if moduleAddress != address || moduleTargetID != targetID {
            moduleTabs = []
            selectedModuleTab = nil
        }
        guard !model.isDemo, let api = model.api as? LiveAPI else {
            moduleTabs = []
            selectedModuleTab = nil
            return
        }
        guard model.connected, !Task.isCancelled else { return }
        guard let manifest = try? await api.moduleManifest(), manifest.version == 1,
              !Task.isCancelled, model.connected, !model.isDemo, !privateStudioPresented, model.address == address,
              (model.api as? LiveAPI)?.queueTargetID == api.queueTargetID else { return }
        var seen = Set<String>()
        moduleAddress = address
        moduleTargetID = api.queueTargetID
        moduleTabs = Array(manifest.tabs.filter {
            $0.kind == "information" && $0.supported && seen.insert($0.id).inserted
        }.prefix(8))
        if let selectedModuleTab, !moduleTabs.contains(where: { "module:" + $0.id == selectedModuleTab }) {
            self.selectedModuleTab = nil
        }
    }

    private func tabPage<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.section, content: content)
                .padding(FadedSpacing.edge).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .navigationTitle(title)
        .refreshable { await model.refresh(); await loadModuleTabs() }
    }

    private var homeTab: some View {
        NavigationStack {
            tabPage("") {
                header
            }
            .scrollDismissesKeyboard(.interactively)
            .background { FadedBackground() }
            .onAppear {
                guard selectedHomeTab == Space.brain.rawValue else { return }
                onDashboardAppeared?(openDashboardActivity)
                onScreenAppeared?(.dashboard)
            }
            .navigationDestination(isPresented: $showDashboardActivity) {
                dashboardActivityScreen.onAppear { onScreenAppeared?(.dashboardActivity) }
            }
            .navigationDestination(isPresented: $showAgentAssistant) { AgentAssistantHome(api: studioAPI) }
            .navigationDestination(isPresented: $showHomeCheck) {
                if !model.isDemo {
                    PhoneConnectionDiagnosticsView(api: studioAPI, openPairing: switchDisabled ? nil : {
                        showHomeCheck = false
                        showLogin = true
                    })
                }
            }
            .navigationDestination(isPresented: $showHomeGuide) {
                HomeGuide(demo: model.isDemo, api: studioAPI, openChat: {
                    showHomeGuide = false
                    selectSpace(.notes)
                }, openCreative: {
                    showHomeGuide = false
                    showCreativeHub = true
                })
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: FadedSpacing.xs) {
                        if tabHistory.isEmpty {
                            dashboardWordmark
                        } else {
                            Button("Tilbage", systemImage: "chevron.left", action: goBack)
                                .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                        }
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !model.isDemo && palette.theme != .faded {
                        Button("Afventer dig", systemImage: "bell") { showAttentionQueue = true }
                            .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                    }
                    Button("Søg i FadedAI", systemImage: "magnifyingglass") { showPersonalSearch = true }
                        .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                        .keyboardShortcut("k", modifiers: .command)
                    Menu {
                        Button("Dagens overblik", systemImage: "sunrise") { showMorningOverview = true }
                        Button("Muse-funktioner", systemImage: "sparkles") { showClaudeFunctions = true }
                        Button("Noter", systemImage: "note.text") { showNotes = true }
                        if !teamPinned {
                            Button("Holdet", systemImage: "person.2", action: openTeam)
                        }
                        Button("Indstillinger", systemImage: "gearshape") { showSettings = true }
                        Button("PC-status", systemImage: "stethoscope") { showPCStatus = true }
                        Button("Forbindelser", systemImage: "link") { showConnections = true }
                        Button("Nyt i FadedAI", systemImage: "sparkles") { showHomeGuide = true }
                        if !model.isDemo {
                            Button("Tjek forbindelser", systemImage: "stethoscope") { showHomeCheck = true }
                        }
                        Button("Privat chat", systemImage: "lock.shield") { openStudio(.chat) }
                        Button("iPhone AI", systemImage: "iphone") { showPhoneModels = true }
                        Button("Code Bot", systemImage: "terminal") { selectSpace(.library) }
                        Button("Skift forbindelse", systemImage: "network") { showLogin = true }.disabled(switchDisabled)
                        Button("Hvad kan jeg?", systemImage: "questionmark.circle") { showHelp = true }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: 40, height: 40)
                            .fadedGlassSurface(radius: FadedRadius.small)
                            .frame(minWidth: 44, minHeight: 44)
                    }.accessibilityLabel("Flere muligheder")
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
    }

    private var dashboardWordmark: some View {
        HStack(spacing: FadedSpacing.s) {
            Text("FadedAI").foregroundStyle(palette.text)
                .font(.title3.bold())
                .accessibilityLabel("FadedAI").accessibilityAddTraits(.isHeader)
        }
    }

    private var chatTab: some View {
        chatContent(embedded: true)
    }

    func selectSpace(_ destination: Space) {
        navigate(to: destination == .gallery ? .video(videoPage) : .fixed(destination))
    }

    func openVideoClips() {
        navigate(to: .video(.clips))
    }

    func openVideoJobs() {
        navigate(to: .video(.jobs))
        showJobs += 1
    }

    func selectTab(_ destination: Space) {
        if destination == .gallery, space != .gallery || selectedModuleTab != nil { openVideoClips() }
        else { selectSpace(destination) }
    }

    func selectModule(_ selection: String) {
        guard let targetID = visibleModuleTarget else { return }
        let destination = TabDestination.module(selection: selection, targetID: targetID)
        if canShow(destination) { navigate(to: destination) }
    }

    func selectDynamicTab(_ selection: String) {
        if let tab = codeBotTabs.first(where: { $0.wheelID == selection }) {
            navigate(to: .codeBot(tab.id))
        } else {
            selectModule(selection)
        }
    }

    private func canShow(_ destination: TabDestination) -> Bool {
        switch destination {
        case .module(let selection, let targetID):
            targetID == visibleModuleTarget && moduleTabs.contains { "module:" + $0.id == selection }
        case .codeBot(let id):
            codeBotTabs.contains { $0.id == id }
        default:
            true
        }
    }

    private func remember(_ origin: TabDestination, menu: MoreSnapshot?) {
        tabHistory = tabHistory.filter { canShow($0.destination) }
        guard origin != .fixed(.privateChat), canShow(origin) else { return }
        if tabHistory.count >= 50 { tabHistory.removeFirst() }
        tabHistory.append(TabStep(destination: origin, menu: menu))
    }

    private func navigate(to destination: TabDestination) {
        let origin = currentDestination
        let previousMenu = showMoreDestinations ? moreSnapshot : nil
        if showMoreDestinations { closeMoreLayer() }
        guard origin != destination || previousMenu != nil else { return }
        if origin == .fixed(.privateChat), privateTabUnlocked {
            pendingPrivateTabExit = .destination(destination)
            return
        }
        remember(origin, menu: previousMenu)
        apply(destination)
    }

    func goBackFromChat() { goBack() }

    func goBack() {
        let current = currentDestination
        if current == .fixed(.privateChat), privateTabUnlocked {
            pendingPrivateTabExit = .back
            return
        }
        while let previous = tabHistory.popLast() {
            if (previous.destination != current || previous.menu != nil), canShow(previous.destination) {
                apply(previous.destination)
                if let menu = previous.menu {
                    moreSnapshot = menu
                    showCreativeStudioShortcut = menu.studio
                    showMoreDestinations = true
                }
                return
            }
        }
        apply(.fixed(.brain))
    }

    private func leavePrivateTabAfterLock() {
        finishPrivateTab = nil
        goBack()
    }

    private func confirmPrivateTabExit(_ exit: PrivateTabExit) {
        guard space == .privateChat else { return }
        pendingPrivateTabExit = nil
        guard finishPrivateTab?() != false else { return }
        finishPrivateTab = nil
        switch exit {
        case .destination(let destination): navigate(to: destination)
        case .back: goBack()
        }
    }

    private func resumableSpace(_ value: Space) -> Space {
        value == .privateChat ? .brain : value
    }

    private func apply(_ destination: TabDestination) {
        selectedCodeBotTabID = nil
        switch destination {
        case .fixed(let target):
            selectedModuleTab = nil
            if target == .brain { showSettings = false }
            space = target
        case .video(let page):
            selectedModuleTab = nil
            if videoPage != page { appliedVideoPage = page }
            videoPage = page
            space = .gallery
        case .module(let selection, _):
            selectedModuleTab = selection
        case .codeBot(let id):
            selectedModuleTab = nil
            selectedCodeBotTabID = id
            space = .library
        }
    }

    var homeBackground: some View {
        tabBackground
    }

    var body: some View {
        homeSearchPresentation
            .confirmationDialog("Afslut privat session?", isPresented: Binding(
                get: { pendingPrivateTabExit != nil },
                set: { if !$0 { pendingPrivateTabExit = nil } }),
                titleVisibility: .visible, presenting: pendingPrivateTabExit) { exit in
                    Button(privateAutoClear ? "Ryd og skift fane" : "Lås og skift fane",
                           role: privateAutoClear ? .destructive : nil) { confirmPrivateTabExit(exit) }
                    Button("Bliv i samtalen", role: .cancel) { pendingPrivateTabExit = nil }
                } message: { _ in
                    Text(privateAutoClear ? "Samtalen, kladden og midlertidige billeder ryddes, når du går videre."
                         : "Studiet låses. Lås op igen for at fortsætte på denne iPhone.")
                }
            .fadedWallpaperPaused(media != nil)
            .sheet(item: $media) { Preview(media: $0) }
            .sheet(isPresented: $showChat, onDismiss: refreshAfterChat) { chatSheet }
            .sheet(isPresented: $showClaudeFunctions) { ClaudeFunctionsHubView(api: model.isDemo ? nil : model.api as? LiveAPI) }
            .fontDesign(font == "Afrundet" ? .rounded : font == "Monospace" ? .monospaced : .default)
            .environment(\.fadedPalette, palette)
            .environment(\.fadedLookPreset, palette.theme == .faded ? v0LookPreset : nil)
            .animation(reduceMotion || calmMotion ? nil : .easeInOut(duration: 0.22), value: palette.theme)
            .preferredColorScheme(appearanceMode.preferredScheme(for: theme))
            .tint(palette.theme == .faded ? FadedBoardTheme.accent : palette.lime)
            .foregroundStyle(palette.text)
    }

}

/// A single compact pill above the navigation hosts. Keep playback updates out of
/// Home.body, so player time ticks never invalidate all the tabs.
private struct MuseActivityStrip: View {
    @Environment(\.fadedPalette) private var palette
    let connected: Bool
    let hasPC: Bool
    let videoStamp: Date?
    let codeStamp: Date?
    @State private var lastExpiryCheck: Date = .now

    private var pcWork: Bool {
        let now = max(Date.now, lastExpiryCheck)
        return LiveObservation.fresh(videoStamp, at: now) || LiveObservation.fresh(codeStamp, at: now)
    }
    let showPC: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false
    @ObservedObject private var song = PhoneSongStudio.shared
    @ObservedObject private var songSession = SongStudioSession.shared
    @ObservedObject private var video = PhoneVideoStudio.shared
    @State private var music = MusicPlayer.shared.playing
    @State private var film = CastLibraryBridge.nowPlaying?.playing == true
    @State private var activeID: UUID?
    @State private var awaiting = false
    @State private var readyID: UUID?
    private var status: (String, FadedStatusBubble.Tone) {
        if PublicImageWork.shared.active { return ("Skaber billede", .working) }
        if video.busy { return (video.stopping ? "Stopper video" : "Skaber video", .working) }
        if (song.busy && song.showingSongStatus) || songSession.busy { return ("Skaber sang", .working) }
        if activeID != nil { return ("Arbejder…", .working) }
        if readyID != nil { return ("Færdig", .ready) }
        if pcWork && connected { return ("PC’en arbejder", .pc) }
        if film { return ("Film afspilles", .film) }
        if music { return ("Spiller musik", .music) }
        if awaiting { return ("Venter på dig", .waiting) }
        if showPC && connected { return ("PC forbundet", .pc) }
        if hasPC && !connected { return ("PC offline", .offline) }
        return ("Klar", .waiting)
    }

    var body: some View {
        let current = status
        let expiry = phase == .active ? LiveObservation.nextExpiry([videoStamp, codeStamp], cast: nil, at: .now) : nil
        VStack(spacing: 0) {
            if palette.theme != .faded || current.0 != "Klar" {
                FadedStatusBubble(status: current.0, tone: current.1)
                    .padding(.vertical, 3)
            }
        }
            .task(id: expiry) {
                guard let expiry else { return }
                do { try await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow))) }
                catch { return }
                lastExpiryCheck = .now
            }
            .frame(maxWidth: .infinity)
            .animation(reduceMotion || calm ? nil : .easeInOut(duration: 0.18), value: current.0)
            .onReceive(MusicPlayer.shared.$playing.removeDuplicates()) { music = $0 }
            .onReceive(NotificationCenter.default.publisher(for: CastLibraryBridge.playbackChanged)) { _ in
                film = CastLibraryBridge.nowPlaying?.playing == true
            }
            .onReceive(PhoneAgentCoordinator.shared.$records) { records in
                let main = records.filter { $0.owner == ChatView.mainPreferenceOwnerID }
                let next = main.first { $0.state == .running }?.id
                if next != activeID {
                    if phase == .active, next == nil, let previous = activeID,
                       main.contains(where: { $0.id == previous && $0.resultsChecked }) {
                        readyID = previous
                    } else { readyID = nil }
                    activeID = next
                }
                awaiting = main.contains { $0.state == .awaitingApproval }
            }
            .onChange(of: phase) { _, value in
                if value != .active { readyID = nil }
                else { lastExpiryCheck = .now }
                film = CastLibraryBridge.nowPlaying?.playing == true
                music = MusicPlayer.shared.playing
            }
            .task(id: readyID) {
                guard let id = readyID else { return }
                do { try await Task.sleep(for: .seconds(6)) } catch { return }
                if readyID == id { readyID = nil }
            }
    }
}
