import AVFoundation
import Foundation
import SwiftUI
import UIKit
import PhotosUI
import PhoneAgentCore

struct ChatView: View {
    struct RemovedTurn {
        let turn: ChatTurn
        let index: Int
        let expiresAt: ContinuousClock.Instant
    }

    struct DroppedPhoto: Identifiable {
        let id = UUID()
        let data: Data
        let preview: UIImage
    }

    struct AgentTaskDraft: Identifiable {
        let id = UUID()
        let session: UUID
        let owner: UUID
        let turn: UUID
        let text: String
    }

    struct ResolvedRoute {
        let source: ReplySource
        let modelID: String?
        let automatic: ModelRouter.Selection?
    }

    @Environment(\.fadedPalette) var palette
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.dynamicTypeSize) var chatTypeSize
    let api: (any ChatAPI)?
    let demo: Bool
    let initialDraft: String
    let connection: String
    let storageKey: String
    let onBack: (() -> Void)?
    let openHome: () -> Void
    let openImageStudio: ((String) -> Void)?
    let openPrivateStudio: (() -> Void)?
    let pcTargetAddress: String?
    let pcQueueTargetID: String?
    let pcConnectionError: APIError?
    let reconnectPC: (() -> Void)?
    let initialSearch: String
    let initialTurnID: UUID?
    private let preferPhone: Bool
    private let embedded: Bool
    @Binding private var focusRequest: Bool
    private let homeEntry: HomeChatEntry?
    @State private var confirmHomeDraft = false
    private let newConversationRequest: UUID?
    private let onConsumeNewConversation: (() -> Void)?
    let openBots: (() -> Void)?
    let openDestination: ((ChatHubDestination) -> Void)?
    private let onConsumeSearch: (() -> Void)?
    private let onConsumePhonePreference: (() -> Void)?
    private let onComposerFocusChange: ((Bool) -> Void)?
    @Environment(\.horizontalSizeClass) private var chatSizeClass
    @Environment(\.scenePhase) var chatScenePhase
    @State var showHistory = false
    @State private var confirmsClearChat = false
    @State var agentMode = false
    @State var selectedTaskAgent: UUID?
    @State var needsOwnerChoice = false
    @State var arcadeCommand: String?
    @State var showSongStudio = false
    @State var artifactRevision: AssistantArtifactDestination?
    @State var pendingHubDestination: ChatHubDestination?
    @State var pendingMusic = false
    @State var pickedPhoto: PhotosPickerItem?
    @State var recentPickedPhotos: [DroppedPhoto] = []
    @State var photoImportBusy = false
    @State var pendingCamera = false
    @State var showChatCamera = false
    @State var capturedPhotoData: Data?
    @State var showChatSettings = false
    @State var showServiceCenter = false
    @State var showConversationAgents = false
    @State var requestedVoiceBot: UUID?
    @State var voiceConversationBot: VillageBot?
    @State var showContextBudget = false
    @State var includePCExcerpts = true
    @State var compactLocalHistory = false
    @State var chatShelf: [UUID: ChatShelfMark] = [:]
    @State private var handledNewConversation: UUID?
    @State var sessionID = UUID()
    @State var phonePromptCache = PhonePromptCache()
    @State var draft = ""
    // Plan 4 runde A (02E): kladden gemmes pr. bot og pr. tråd. savedDraft
    // er fortsat den levende spejling i visningen, men den varige kopi
    // nøgles på (ejer, session) i UserDefaults, så et bot- eller trådskift
    // ved en afbrydelse aldrig blander eller mister kladder.
    @State var activeDraftKey = ""
    // Plan 5 (18F): afspejler AgentMemory.ThreadPause for den åbne
    // tråd, så chatmenuens kontakt viser den rigtige tilstand.
    @State var threadMemoryPaused = false
    // Plan 5 (QoL 02.1): sand, når den aktuelle kladdetekst er skrevet
    // til den scoped kladdenøgle af debounce-gemningen herunder.
    @State var draftSavedIndicator = false
    @State var dayPlanRequest: DayPlan.Request?
    @State var instagramRequest: ChatInstagramHandoff?
    @AppStorage var savedDraft: String
    @State var turns: [ChatTurn] = []
    @State var status: String?
    @State var responseDuration: (turnID: UUID, seconds: Int)?
    @State var task: Task<Void, Never>?
    /// Plan 11 (detaljerunden): besked, brugeren har styret ind, mens et
    /// svar kører. Vises som chip over skrivefeltet og sendes automatisk
    /// af vagten i observeChatEvents, så snart `task` er ryddet.
    @State var steeredMessage: String?
    @State var activePhoneTaskID: UUID?
    @State var busyPCTurn: UUID?
    @State var searchSteps: [String] = []
    @State var loaded = false
    @State var chatVisible = false
    var notes: String { MigratedAppData.shared.notes }
    @State var sourceExcerpt: String?
    @State var models: [V2Models.Entry] = []
    @State var pcDefaultModelID = ""
    @State var routeChoice = ChatRouteChoice()
    @State var choosingChatModel = false
    @State var showCloudConnections = false
    @State var inFlightAutoRoute: ModelRouter.Selection?
    @State var cloudKeyAvailable = CloudModelKey.exists()
    @ObservedObject var composioCloud = ComposioCloudAccount.shared
    @ObservedObject var nvidiaCloud = NvidiaCloudAccount.shared
    @ObservedObject var openRouterCloud = OpenRouterCloudAccount.shared
    @ObservedObject var directCloud = DirectCloudAccounts.shared
    @State var modelsLoading = true
    @State var modelsError: String?
    @State var legacyChat = false
    @State var activePCReplyTarget: String?
    @State var pcEngineOffline = false
    @State var completedReplies = 0
    /// Slutgennemgang punkt 4 (R-1): den `completedReplies`-værdi, der senest
    /// udløste den korte "Færdig"-boble. 0 = ingen puls. Nulstilles af
    /// tidsopgaven i `chatStatusBubble`, så boblen ikke bliver stående.
    @State var readyPulse = 0
    @AppStorage(AppStorageKeys.phoneModel) var phoneModel = "apple"
    @State var phoneCatalog = ChatCatalogSnapshot<[ModelRouter.Candidate]>()
    @AppStorage(AppStorageKeys.offlineStudioImageModel) var chatImageModel = StudioImageModel.stableDiffusion.id
    @AppStorage(AppStorageKeys.phoneModelFavorites) var phoneFavorites = ""
    @AppStorage(AppStorageKeys.chatAutoModelRouter) var autoRouterEnabled = false
    @State var phoneBatteryLevel = UIDevice.current.batteryLevel
    @State var dictation = ChatDictation()
    @State private var wakeID = UUID()
    @StateObject var speechBox = SpeechBox()
    @StateObject var chatPCSpeech = ChristelPlayer()
    @State var chatPCPlayback: SpeechBox.Playback?
    @AppStorage(AppStorageKeys.chatVoiceMode) var voiceMode = false
    @AppStorage(AppStorageKeys.chatVoiceBot) var voiceBotID = ""
    @AppStorage(AppStorageKeys.chatVoiceLanguage) var preferredVoiceLanguage = "da-DK"
    @AppStorage(AppStorageKeys.chatVoiceIdentifier) var preferredVoiceID = ""
    @AppStorage(AppStorageKeys.chatVoiceRate) var preferredVoiceRate = 1.0
    @State var availableVoiceRevision = 0
    @FocusState var composerFocused: Bool
    @State var chatSearch = ""
    @State var archivedSessions: [SavedAgentSession] = []
    @State var favoritesOnly = false
    @State var scrollRequest = 0
    @State var messageJump: ChatHistoryMatch.ID?
    @State private var transcriptReading = ChatFollowState()
    @State var showComposerTools = false
    @State var showEverydayTools = false
    @State var agentTaskDraft: AgentTaskDraft?
    @State var showPhoneModelSetup = false
    @State var showPCModelSetup = false
    @State var imageRevision: ChatImageSelection?
    @State var stagedPhoto: DroppedPhoto?
    @State var sentPhotos: [UUID: Data] = [:]
    @State var droppedPhoto: DroppedPhoto?
    @State var choosingNote = false
    @State var newNote = ""
    @State var attachedNote: String?
    @State var attachedQuote: String?
    @State var attachedDocument: AgentDocument?
    @State var documentDestination: ReplySource?
    @State var documentOwnerID: UUID?
    @State var importingChatDocument = false
    @State var documentImportTask: Task<Void, Never>?
    @State var attachedDocumentCount = 0
    @State var noteDestination: ReplySource?
    @State var quoteDestination: ReplySource?
    @State var imageHandoff: String?
    @State var privateHandoff = false
    @State var removedTurns: [RemovedTurn] = []
    @State var outboxEntries: [PCChatOutbox.Entry] = []
    @State var outboxRetryID: UUID?
    @State var activeOutboxIDs = Set<UUID>()
    @State var chatNotice: String?
    @AppStorage(AppStorageKeys.aiTone) var aiTone = "Naturlig"
    @AppStorage(AppStorageKeys.aiLength) var aiLength = "Kort"
    @AppStorage("fadedai.chat.effort.v1") var chatEffort: ChatEffort = .automatic
    @AppStorage(AppStorageKeys.aiLanguage) var aiLanguage = "Dansk"
    @AppStorage(AppStorageKeys.aiCreativity) var aiCreativity = "Balanceret"
    @AppStorage(AppStorageKeys.aiBullets) var aiBullets = false
    @AppStorage(AppStorageKeys.aiExamples) var aiExamples = false
    @AppStorage(AppStorageKeys.aiSummary) var aiSummary = false
    @AppStorage(AppStorageKeys.aiActions) var aiActions = false
    @AppStorage(AppStorageKeys.aiClarify) var aiClarify = true
    @AppStorage(AppStorageKeys.aiSimple) var aiSimple = true
    @AppStorage(AppStorageKeys.aiNoJargon) var aiNoJargon = true
    @AppStorage(AppStorageKeys.aiSteps) var aiSteps = false
    @AppStorage(AppStorageKeys.aiTables) var aiTables = false
    @AppStorage(AppStorageKeys.aiUncertainty) var aiUncertainty = true
    @AppStorage(AppStorageKeys.aiCounterpoint) var aiCounterpoint = false
    @AppStorage(AppStorageKeys.aiAssumptions) var aiAssumptions = false
    @AppStorage(AppStorageKeys.aiSources) var aiSources = false
    @AppStorage(AppStorageKeys.aiCodeComments) var aiCodeComments = true
    @AppStorage(AppStorageKeys.aiPreserveNames) var aiPreserveNames = true
    @AppStorage(AppStorageKeys.aiEmojis) var aiEmojis = false
    @AppStorage(AppStorageKeys.aiHeadings) var aiHeadings = true
    @AppStorage(AppStorageKeys.aiRecapQuestion) var aiRecapQuestion = false
    @AppStorage(AppStorageKeys.aiSuggestions) var aiSuggestions = true
    @AppStorage(AppStorageKeys.aiRisks) var aiRisks = false
    @AppStorage(AppStorageKeys.aiProsCons) var aiProsCons = false
    @AppStorage(AppStorageKeys.aiChecklist) var aiChecklist = false
    @AppStorage(AppStorageKeys.aiTimestamps) var aiTimestamps = false
    @AppStorage(AppStorageKeys.aiWordCount) var aiWordCount = false
    @AppStorage(AppStorageKeys.aiShowTools) var aiShowTools = true
    @AppStorage(AppStorageKeys.qolReduceMotion) var calmMotion = false
    @AppStorage(AppStorageKeys.qolHaptics) private var haptics = true

    /// Én delt aktivitetskilde for chatten: sidemenuens `isBusy` og
    /// statusboblen i overskriften læser præcis dette udtryk, så de aldrig
    /// kan vise hver sin sandhed. Alle veje, der sætter `task`, nulstiller
    /// den igen i en `defer` (send, billedgenerering, fotosvar og
    /// artefaktrevision i ChatTransport/ChatUtilitySheets/
    /// AssistantArtifactChat), og tråd- og botskift er spærret med
    /// `guard task == nil`, så `task` kan ikke blive hængende som aktiv
    /// efter færdig, fejl, annullering eller skift. Diktering er
    /// brugeraktivitet, ikke svararbejde — boblen skelner derfor på
    /// `task` alene for teksten "Arbejder…", se `chatStatusBubble`.
    var chatIsBusy: Bool { task != nil || dictation.active }
    /// Andre bots beholder egen figur. Hovedbotten følger brugerens statusvalg.
    var statusBubbleBot: VillageBot? {
        guard !ownerNeedsSelection,
              let bot = chatOwners.first(where: { $0.id == preferenceOwnerID }),
              bot.id != Self.mainPreferenceOwnerID else { return nil }
        return bot
    }
    /// Statusboblen til overskriften. "Arbejder…" vises KUN, mens en
    /// svartask reelt kører (`task != nil`); diktering alene får sin
    /// egen sandfærdige tekst og aldrig arbejdsteksten. Boblen står
    /// bevidst uden for overskriftens `!composerFocused`-port, så den
    /// ikke forsvinder, når tastaturet åbnes midt i et svar.
    @ViewBuilder var chatStatusBubble: some View {
        Group {
            if task != nil {
                FadedStatusBubble(status: status ?? "Arbejder…", tone: .working, bot: statusBubbleBot, usingHeadsetClip: voiceMode)
            } else if dictation.active {
                FadedStatusBubble(status: "Dikterer…", tone: .waiting, bot: statusBubbleBot)
            } else if readyPulse != 0, readyPulse == completedReplies {
                // Kun et bekræftet svar fra samme samtale giver en kort kvittering.
                FadedStatusBubble(status: "Færdig", tone: .ready, bot: statusBubbleBot)
            } else if routeChoice.location == .pc, api == nil || pcEngineOffline {
                // Offline-tone (Plan 11, chat-runden): brugeren har valgt
                // PC, og kilden er beviseligt utilgængelig — samme betingelse
                // som stedvælgerens "PC · offline" i ChatControls
                // (api == nil eller pcEngineOffline fra hub/transport).
                // Der bruges bevidst IKKE !pcReadyForText alene: den er også
                // falsk, mens modeller blot indlæses eller listen er tom,
                // og det er ikke et offline-signal. Tonen vises kun som
                // tekst i appen; maskottens sovende-tilstand på Dynamic
                // Island kræver et tilstandsfelt i ContentState og er
                // IKKE koblet (Codex-opgave, se Plan11/Chat/08).
                FadedStatusBubble(status: "PC offline", tone: .offline, bot: statusBubbleBot)
            } else if palette.theme != .faded && !composerFocused && !showHistory {
                FadedStatusBubble(status: "Klar", tone: .waiting, bot: statusBubbleBot)
            }
        }
        .onChange(of: sessionID) { _, _ in readyPulse = 0 }
        .onChange(of: preferenceOwnerID) { _, _ in readyPulse = 0 }
        .onChange(of: chatIsBusy) { _, busy in if busy { readyPulse = 0 } }
        .onChange(of: completedReplies) { _, newValue in
            guard newValue > 0 else { return }
            readyPulse = newValue
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(6))
                if readyPulse == newValue { readyPulse = 0 }
            }
        }
    }
    init(api: (any ChatAPI)?, demo: Bool, initialDraft: String, connection: String, storageKey: String,
         onBack: (() -> Void)? = nil, openHome: @escaping () -> Void, openImageStudio: ((String) -> Void)? = nil,
         pcTargetAddress: String? = nil, pcQueueTargetID: String? = nil,
         pcConnectionError: APIError? = nil, reconnectPC: (() -> Void)? = nil,
         initialSearch: String = "", initialTurnID: UUID? = nil, openPrivateStudio: (() -> Void)? = nil, preferPhone: Bool = false,
         embedded: Bool = false, focusRequest: Binding<Bool> = .constant(false),
         homeEntry: HomeChatEntry? = nil,
         newConversationRequest: UUID? = nil, onConsumeNewConversation: (() -> Void)? = nil,
         openBots: (() -> Void)? = nil, onConsumeSearch: (() -> Void)? = nil, onConsumePhonePreference: (() -> Void)? = nil,
         onComposerFocusChange: ((Bool) -> Void)? = nil,
         openDestination: ((ChatHubDestination) -> Void)? = nil) {
        self.api = api
        self.demo = demo
        self.initialDraft = initialDraft
        self.connection = connection
        self.storageKey = storageKey
        self.onBack = onBack
        self.openHome = openHome
        self.openImageStudio = openImageStudio
        self.openPrivateStudio = openPrivateStudio
        self.pcTargetAddress = pcTargetAddress
        self.pcQueueTargetID = pcQueueTargetID
        self.pcConnectionError = pcConnectionError
        self.reconnectPC = reconnectPC
        self.initialTurnID = initialTurnID
        self.initialSearch = FadedSearchIndex.boundedQuery(initialSearch)
        self.preferPhone = preferPhone
        self.embedded = embedded
        _focusRequest = focusRequest
        self.homeEntry = homeEntry
        self.newConversationRequest = newConversationRequest
        self.onConsumeNewConversation = onConsumeNewConversation
        self.openBots = openBots
        self.openDestination = openDestination
        self.onConsumeSearch = onConsumeSearch
        self.onConsumePhonePreference = onConsumePhonePreference
        self.onComposerFocusChange = onComposerFocusChange
        _savedDraft = AppStorage(wrappedValue: "", AppStorageKeys.chatDraft(storageKey))
    }

    var body: some View {
        Group {
            if embedded {
                chatLayout
            } else {
                NavigationStack {
                    chatLayout.toolbar(.hidden, for: .navigationBar)
                }
            }
        }
        .tint(palette.isDark ? palette.lime : palette.text)
        .sheet(isPresented: $showPhoneModelSetup, onDismiss: { phoneCatalog.invalidate() }) { PhoneModelsView() }
        .sheet(item: $dayPlanRequest) { request in
            DayPlanDestination(owner: preferenceOwnerID, request: request)
        }
        .sheet(item: $instagramRequest) { request in
            instagramHandoff(request)
        }
        .sheet(isPresented: $showPCModelSetup, onDismiss: { Task { await loadModels() } }) {
            NavigationStack {
                PCModelsView(api: api as? LiveAPI) { model in
                    models.removeAll { $0.id == model.id }
                    models.append(model)
                    chooseChatModel(.pc, modelID: model.id)
                    showPCModelSetup = false
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Luk") { showPCModelSetup = false }
                    }
                }
            }
        }
        .sheet(isPresented: $showChatSettings) { chatSettingsSheet }
        .sheet(isPresented: $showServiceCenter) {
            NavigationStack {
                ConnectionsView(title: "Forbindelser", showServices: true, pcAPI: api as? LiveAPI)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Luk") { showServiceCenter = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showConversationAgents, onDismiss: openRequestedVoiceChat) { conversationAgentPicker }
        .sheet(item: $voiceConversationBot, onDismiss: {
            threadMemoryPaused = AgentMemory.ThreadPause.isPaused(botID: preferenceOwnerID, sessionID: sessionID)
        }) { bot in
            AgentPhoneChat(bot: bot, api: api as? LiveAPI, startsOnPhone: true, showsVoiceControls: true,
                           parentSessionID: bot.id == preferenceOwnerID ? sessionID : nil)
        }
        .sheet(isPresented: $showContextBudget) { historyBudgetSheet }
        .sheet(isPresented: $showCloudConnections) {
            NavigationStack {
                MobileCloudConnections(api: api as? LiveAPI)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Luk") { showCloudConnections = false } }
                    }
            }
        }
        .sheet(isPresented: Binding(get: { arcadeCommand != nil }, set: { if !$0 { arcadeCommand = nil } })) {
            ArcadeView(onBack: { arcadeCommand = nil }, initialCommand: arcadeCommand,
                       createCover: openImageStudio.map { open in { brief in
                           arcadeCommand = nil
                           open(brief)
                       } })
        }
        .sheet(isPresented: $showSongStudio) { SongStudioView(api: api as? LiveAPI) }
        .sheet(item: $artifactRevision) { AssistantArtifactEditor(destination: $0, api: api as? LiveAPI, model: phoneModel) }
        .fullScreenCover(isPresented: $showChatCamera, onDismiss: {
            if let data = capturedPhotoData { capturedPhotoData = nil; stageChatPhoto(data) }
        }) {
            CameraGuideCapture(captured: { capturedPhotoData = $0 }, failed: { chatNotice = $0 })
                .ignoresSafeArea()
        }
        .sheet(isPresented: $showComposerTools, onDismiss: finishComposerTools) { composerToolsSheet }
        .sheet(item: $agentTaskDraft) { input in
            agentHandoff(input)
        }
        .sheet(isPresented: $showEverydayTools) {
            NavigationStack {
                everydayTools(close: { showEverydayTools = false })
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Luk") { showEverydayTools = false }
                        }
                    }
            }
        }
        .sheet(item: $droppedPhoto) { photo in
            LocalImageAnalysisView(data: photo.data, onChooseNote: attachPhotoExcerpt, api: api as? LiveAPI)
        }
        .onChange(of: sessionID) { instagramRequest = nil; imageRevision = nil; stagedPhoto = nil; sentPhotos = [:]; recentPickedPhotos = [] }
        .onChange(of: stagedPhoto != nil) { _, attached in if attached { imageRevision = nil } }
        .onChange(of: agentMode) { composerFocused = false }
        .task(id: removedTurns.last?.turn.id) { await expireUndo() }
    }
    private var chatLayout: some View {
        GeometryReader { geometry in
            let wide = chatSizeClass == .regular && geometry.size.width >= 740
            let sidebarWidth: CGFloat = 300
            let width = geometry.size.width - (wide ? sidebarWidth : 0)
            ZStack(alignment: .leading) {
              HStack(spacing: 0) {
                if wide {
                    historySidebar.frame(width: sidebarWidth)
                    Divider()
                }
                chatContent(userBubbleWidth: max(1, (width - 32) * 0.8), wide: wide,
                            compactHeight: geometry.size.height < 360)
            }
              .offset(x: showHistory && !wide ? 28 : 0)
              .allowsHitTesting(wide || !showHistory)
              .accessibilityHidden(showHistory && !wide)
              if showHistory && !wide {
                Color.black.opacity(0.35).ignoresSafeArea()
                    .onTapGesture { showHistory = false }
                    .accessibilityLabel("Luk sidemenu").accessibilityAddTraits(.isButton)
                VStack(spacing: 0) {
                    HStack {
                        Text("Samtaler").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("Luk menu", systemImage: "xmark") { showHistory = false }
                            .labelStyle(.iconOnly).frame(width: 44, height: 44)
                    }.padding(.horizontal, 20)
                    historySidebar
                }
                .frame(width: min(360, geometry.size.width * 0.88))
                .background { FadedBackground() }
                .clipShape(.rect(bottomTrailingRadius: 26, topTrailingRadius: 26))
                .shadow(color: .black.opacity(0.2), radius: 24, x: 8)
                .transition(reduceMotion || calmMotion ? .identity : .move(edge: .leading))
                .gesture(DragGesture(minimumDistance: 25).onEnded { value in
                    if value.translation.width < -60 && abs(value.translation.width) > abs(value.translation.height) {
                        showHistory = false
                    }
                })
                .accessibilityAction(.escape) { showHistory = false }
              }
            }
            .animation(reduceMotion || calmMotion ? nil : .easeInOut(duration: 0.25), value: showHistory)
        }
        .background {
            FadedBackground(variant: .conversation)
        }
    }

    private var historySidebar: some View {
        VStack(spacing: 0) {
            if !demo {
                Button {
                    showHistory = false
                    showConversationAgents = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "person.2.fill").foregroundStyle(palette.cyan)
                        Text("Vælg AI").font(.subheadline.weight(.semibold))
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(palette.secondary)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(chatIsBusy || dictation.active)
                .padding(.horizontal, FadedSpacing.m)
                .accessibilityIdentifier("chat.drawer.agents")
            }
            Picker("Historik eller agentopgaver", selection: $agentMode) {
                Text("Historik").tag(false)
                Text("Opgaver").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, FadedSpacing.m)
            .disabled(task != nil || dictation.active)
            .onChange(of: agentMode) { showHistory = false }
            ChatSidebarView(query: $chatSearch, sessions: historySessions, selectedID: sessionID,
                            isBusy: chatIsBusy, owner: preferenceOwnerID,
                            marks: chatShelf, changeMark: changeShelfMark, activeTurns: agentScopedTurns) {
                let previous = sessionID
                newConversation()
                if sessionID != previous { agentMode = false; showHistory = false }
            } select: { session, turnID in
                guard openConversation(session) else { return }
                agentMode = false
                showHistory = false
                if let turnID { jumpToHistoryMessage(turnID) }
            } jumpToTurn: { id in
                jumpToHistoryMessage(id)
            }
            chatSidebarDestinations
        }
    }

    private func jumpToHistoryMessage(_ id: UUID) {
        guard task == nil, turns.contains(where: { $0.id == id }) else { return }
        agentMode = false
        favoritesOnly = false
        showHistory = false
        transcriptReading.browseEarlier()
        messageJump = .init(session: sessionID, turn: id)
    }

    private func chatContent(userBubbleWidth: CGFloat, wide: Bool, compactHeight: Bool) -> some View {
        ScrollViewReader { proxy in
            let column = chatColumn(userBubbleWidth: userBubbleWidth, wide: wide,
                                    compactHeight: compactHeight, proxy: proxy)
            observeChatEvents(column)
        }
    }

    private func transcriptScroll(userBubbleWidth: CGFloat, proxy: ScrollViewProxy) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: FadedSpacing.section) {
                if !outboxEntries.isEmpty { outboxPanel.id("chat-outbox") }
                Group {
                    if turns.isEmpty && task == nil {
                        if !composerFocused {
                            chatWelcome
                                .transition(FadedMotion.appear(reduceMotion: reduceMotion || calmMotion))
                        }
                    } else if favoritesOnly && !turns.contains(where: { $0.favorite == true }) && task == nil {
                        FadedEmptyState(icon: "star", title: "Ingen favoritter i samtalen",
                                        detail: "Markér et svar som favorit via menuen ved svaret.",
                                        actionTitle: "Vis alle beskeder") { favoritesOnly = false }
                            .transition(FadedMotion.appear(reduceMotion: reduceMotion || calmMotion))
                    }
                }
                .animation(FadedMotion.navigationAnimation(reduceMotion: reduceMotion || calmMotion), value: turns.isEmpty)
                transcriptRows(userBubbleWidth: userBubbleWidth)
                if !demo, chatVisible, chatScenePhase == .active, loaded, task == nil, !voiceMode, !dictation.active,
                   !showComposerTools, imageRevision == nil, stagedPhoto == nil, documentImportTask == nil,
                   preferenceOwnerID != VillageBot.lumiID, effectiveReplySource == .phone {
                    AgentWorkflowSuggestion(owner: preferenceOwnerID, draft: $draft, limit: 2_000)
                        .id(preferenceOwnerID)
                }
                // Registered work has its own live journal. A finished request can
                // still be waiting for approval, an answer or a safe restart.
                if activePhoneTaskID == nil && turns.last?.phoneTaskID == nil { chatAgentActivity }
                if let sourceExcerpt {
                    DisclosureGroup("Lokal reference · Notes") {
                        Text(sourceExcerpt)
                        Text("Fundet på telefonen. Referencen blev ikke sendt til PC’en.").font(.caption)
                    }
                }
                if !ownerNeedsSelection { chatSetupNotices }
                Color.clear.frame(height: 1).id("chat-bottom")
            }
            .padding(.horizontal, FadedSpacing.edge).padding(.vertical, FadedSpacing.s)
        }
        .scrollDismissesKeyboard(.interactively)
        .defaultScrollAnchor(palette.theme == .faded && turns.isEmpty && task == nil ? .top : .bottom, for: .initialOffset)
        .defaultScrollAnchor(turns.isEmpty && task == nil ? (palette.theme == .faded ? .top : .center) : .bottom, for: .alignment)
        .modifier(ChatTranscriptFollow(reading: $transcriptReading, proxy: proxy, bottom: "chat-bottom",
                                       session: sessionID, latest: turns.last?.id, reply: turns.last?.reply,
                                       request: scrollRequest, jumping: messageJump != nil,
                                       ids: turns.map(\.id)))
    }

    private func chatColumn(userBubbleWidth: CGFloat, wide: Bool, compactHeight: Bool,
                            proxy: ScrollViewProxy) -> some View {
        let compactEditing = compactHeight && composerFocused
        let column = VStack(spacing: 0) {
            if !compactEditing || (palette.theme == .faded && !demo && !agentMode) {
                chatHeading(wide: wide) {
                    transcriptReading.browseEarlier()
                    withAnimation(reduceMotion || calmMotion ? nil : .easeOut(duration: 0.2)) {
                        proxy.scrollTo("chat-outbox", anchor: .top)
                    }
                }
                .background {
                    if !agentMode && !demo { Rectangle().fill(.ultraThinMaterial) }
                }.zIndex(2)
            } else if chatIsBusy {
                // Kompakt liggende redigering fjerner hele overskriften
                // for at give plads; statusboblen vises alligevel alene,
                // så et kørende svar ikke bliver usynligt, mens tastaturet
                // er åbent. Composerfeltet forbliver nederst i kolonnen.
                chatStatusBubble
                    .accessibilitySortPriority(2)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, FadedSpacing.edge)
                    .padding(.top, FadedSpacing.xs)
            }
            if agentMode {
                chatAgentWorkspace
            } else {
                transcriptScroll(userBubbleWidth: userBubbleWidth, proxy: proxy)
                    // Reserve space at rest, but let messages scroll behind the fixed glass.
                    // Samme inset-adfærd i alle temaer; glasset bruger
                    // temaets egen palet (thinMaterial + palette.cyan).
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if !demo {
                            sourcePicker
                                .frame(maxWidth: 342)
                                .padding(.horizontal, FadedSpacing.edge)
                                .padding(.vertical, FadedSpacing.xs)
                                .frame(maxWidth: .infinity)
                                .background {
                                    Rectangle().fill(.thinMaterial)
                                        .overlay(palette.cyan.opacity(0.055))
                                        .padding(.bottom, -14)
                                        .mask(LinearGradient(stops: [
                                            .init(color: .black, location: 0),
                                            .init(color: .black, location: 0.76),
                                            .init(color: .clear, location: 1)
                                        ], startPoint: .top, endPoint: .bottom))
                                        .allowsHitTesting(false)
                                }
                        }
                    }
                    .clipped()
                if ownerNeedsSelection { chooseChatOwner }
                else {
                    if !demo, let id = activePhoneTaskID ?? turns.last?.phoneTaskID,
                       !favoritesOnly || turns.last?.favorite == true {
                        PhoneAgentLiveControls(id: id, owner: preferenceOwnerID)
                    }
                    // Runde E (20A, kort 008): skrivefeltet står FAST
                    // her — som sidste led i kolonnen og uden for den
                    // eneste ScrollView (transskriptionen ovenfor). Kun
                    // beskederne ruller; feltet kan derfor hverken rulle
                    // væk med indholdet eller blive dækket af det, og
                    // det beholder layoutprioritet over transskriptionen,
                    // når tastaturet åbnes. Selve tastaturadfærden på
                    // enheden (feltet lige over tastaturet) kan først
                    // bekræftes ved iPhone-prøven hos Codex.
                    composer(compact: compactEditing, showHistoryShortcut: !wide).layoutPriority(1)
                }
            }
        }
        return column
            .onChange(of: composerFocused) { _, focused in
                onComposerFocusChange?(focused)
            }
            .task(id: focusRequest && chatVisible && loaded) {
                guard embedded, focusRequest, chatVisible, loaded else { return }
                showHistory = false
                agentMode = false
                await Task.yield()
                guard !Task.isCancelled, focusRequest, chatVisible else { return }
                // Reset only after the final suspension. Resetting earlier cancels this very task.
                focusRequest = false
                if let entry = homeEntry, !entry.text.isEmpty {
                    receiveHomeDraft(entry)
                } else if !ownerNeedsSelection { composerFocused = true }
            }
            .alert("Der er allerede en kladde", isPresented: $confirmHomeDraft) {
                Button("Tilføj under kladden") {
                    if let entry = homeEntry { receiveHomeDraft(entry, append: true) }
                }
                Button("Behold hver for sig", role: .cancel) {}
            } message: {
                Text("Begge tekster bliver i skrivefeltet, indtil du selv sender. Vælger du at holde dem adskilt, bliver den nye tekst på Hjem.")
            }
            .task(id: messageJump) {
                guard let target = messageJump else { return }
                await Task.yield()
                guard !Task.isCancelled, messageJump == target else { return }
                defer { messageJump = nil }
                guard sessionID == target.session, turns.contains(where: { $0.id == target.turn }) else { return }
                withAnimation(reduceMotion || calmMotion ? nil : .easeOut(duration: 0.2)) {
                    proxy.scrollTo(target.turn, anchor: .top)
                }
            }
    }

    private func receiveHomeDraft(_ entry: HomeChatEntry, append: Bool = false) {
        guard embedded, chatVisible, !entry.text.isEmpty, task == nil, !dictation.active,
              !photoImportBusy, documentImportTask == nil, !ownerNeedsSelection,
              preferenceOwnerID == Self.mainPreferenceOwnerID, stagedPhoto == nil, imageRevision == nil,
              attachedNote == nil, attachedQuote == nil, attachedDocument == nil else {
            chatNotice = "Din tekst er stadig på Hjem. Åbn en ledig chat med FadedAI uden bilag, og prøv igen."
            return
        }
        guard let combined = HomeDraftMerge.merge(existing: draft, incoming: entry.text, append: append) else {
            confirmHomeDraft = true
            return
        }
        draft = combined
        entry.text = ""
        composerFocused = true
    }

    private func observeChatEvents<Content: View>(_ content: Content) -> some View {
        let lifecycle = content
            .onChange(of: effectiveReplySource) {
                phonePromptCache = PhonePromptCache()
                if attachedNote != nil && noteDestination != effectiveReplySource {
                    attachedNote = nil
                    chatNotice = "Noten blev fjernet, da du skiftede, hvor svaret skal laves. Du kan vedhæfte den igen."
                }
                if attachedQuote != nil && quoteDestination != effectiveReplySource {
                    attachedQuote = nil
                    chatNotice = "Citatet blev fjernet, da du skiftede, hvor svaret skal laves. Du kan vedhæfte det igen."
                }
            }
            .onChange(of: phoneModel) { phonePromptCache = PhonePromptCache() }
            .onChange(of: task != nil) { _, working in
                // Styret besked: sendes først, når den kørende sti selv
                // har ryddet `task`, så afsendelsen aldrig starter oven
                // i et svar, der stadig er ved at slutte.
                if !working { sendSteeredMessageIfReady() }
            }
            .task(id: draft) { @MainActor in
                guard loaded, draft != savedDraft else { return }
                // QoL 02.1: teksten er endnu ikke gemt, mens der skrives.
                draftSavedIndicator = false
                let pendingDraft = draft
                do { try await Task.sleep(for: .milliseconds(350)) }
                catch { return }
                guard !Task.isCancelled, draft == pendingDraft, savedDraft != pendingDraft else { return }
                savedDraft = pendingDraft
                // 02E: samme kladde gemmes også under den aktive
                // bot+tråd-nøgle, så den kan hentes frem igen efter et
                // skift eller en afbrydelse.
                if !activeDraftKey.isEmpty { UserDefaults.standard.set(pendingDraft, forKey: activeDraftKey) }
                // QoL 02.1: først nu er kladden reelt skrevet.
                draftSavedIndicator = true
            }
            .onChange(of: sessionID) { _, _ in switchDraftScope() }
            .onChange(of: preferenceOwnerID) { _, _ in switchDraftScope() }
            .onAppear {
                chatVisible = true
                ChatScreenWake.hold(wakeID, whileReplying: chatScenePhase == .active && task != nil)
                ChatIslandStatus.shared.setReply(wakeID, active: !demo && chatScenePhase == .active && task != nil)
                prepareConversation()
                activateOutboxOwner()
                consumeEntryRequests()
            }
            .onDisappear {
                if loaded, savedDraft != draft { savedDraft = draft }
                if loaded, !activeDraftKey.isEmpty { UserDefaults.standard.set(draft, forKey: activeDraftKey) }
                chatVisible = false
                documentImportTask?.cancel()
                phonePromptCache = PhonePromptCache()
                ChatScreenWake.hold(wakeID, whileReplying: false)
                ChatIslandStatus.shared.setReply(wakeID, active: false)
                onComposerFocusChange?(false)
                // The main Chat tab remains alive when another tab is selected.
                // Stop only when a standalone chat is actually being dismissed.
                if !embedded { stop() }
                dictation.stop()
                stopChatSpeech()
            }
        let notifications = lifecycle
            .onReceive(chatPCSpeech.$notice.compactMap { $0 }) { chatNotice = $0 }
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in
                phoneBatteryLevel = UIDevice.current.batteryLevel
            }
            .onReceive(NotificationCenter.default.publisher(for: CloudModelKey.didChange)) { _ in
                cloudKeyAvailable = CloudModelKey.exists()
            }
            .onReceive(NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)) { _ in
                Task { @MainActor in availableVoiceRevision += 1 }
            }
            .onChange(of: chatScenePhase) { _, phase in
                phoneCatalog.invalidate()
                ChatScreenWake.hold(wakeID, whileReplying: chatVisible && phase == .active && task != nil)
                ChatIslandStatus.shared.setReply(wakeID, active: !demo && chatVisible && phase == .active && task != nil)
                if phase == .background, loaded, savedDraft != draft { savedDraft = draft }
                if phase == .background, loaded, !activeDraftKey.isEmpty { UserDefaults.standard.set(draft, forKey: activeDraftKey) }
                if phase == .background { phonePromptCache = PhonePromptCache(); dictation.stop(); stopChatSpeech() }
            }
            .onReceive(NotificationCenter.default.publisher(for: SwiftletPack.didChange)) { _ in phoneCatalog.invalidate() }
            .onReceive(NotificationCenter.default.publisher(for: StudioImageFiles.didDelete)) { event in
                guard let name = event.object as? String else { return }
                guard turns.contains(where: { $0.imageName == name }) else { return }
                for index in turns.indices where turns[index].imageName == name { turns[index].imageName = nil }
                save()
            }
            .onReceive(NotificationCenter.default.publisher(for: PCChatOutbox.didChange)) { _ in reloadOutbox() }
        return notifications
            .onChange(of: outboxOwnerID) { activateOutboxOwner() }
            .onChange(of: pcQueueTargetID) { reloadOutbox() }
            .onChange(of: (api as? LiveAPI)?.queueTargetID) { _, target in
                if let activePCReplyTarget, activePCReplyTarget != target {
                    task?.cancel()
                    chatNotice = "PC-forbindelsen blev ændret. Svaret blev stoppet."
                }
            }
            .onChange(of: newConversationRequest) { consumeEntryRequests() }
            .onChange(of: initialSearch) { consumeEntryRequests() }
            .onChange(of: initialTurnID) { if initialTurnID != nil { consumeEntryRequests() } }
            .onChange(of: preferPhone) { consumeEntryRequests() }
            .onChange(of: task != nil) { _, active in
                ChatScreenWake.hold(wakeID, whileReplying: chatVisible && active && chatScenePhase == .active)
                ChatIslandStatus.shared.setReply(wakeID, active: !demo && chatVisible && active && chatScenePhase == .active)
                if !active { reloadOutbox(); consumeEntryRequests() }
            }
            .task(id: (api as? LiveAPI)?.queueTargetID) { await loadModels() }
            .sensoryFeedback(.success, trigger: completedReplies) { _, _ in haptics }
    }

    private func prepareConversation() {
        phoneBatteryLevel = UIDevice.current.batteryLevel
        cloudKeyAvailable = CloudModelKey.exists()
        guard !loaded else { return }
        loaded = true
        UserDefaults.standard.removeObject(forKey: AppStorageKeys.aiPrivate)
        routeChoice = initialRouteChoice
        loadHistory()
        // Selvgennemgang S06 + 02E: der er kun ÉN sandhedskilde pr.
        // bot+tråd — den scoped UserDefaults-nøgle. Findes der ingen
        // scoped kladde, startes med initialDraft, ALDRIG med den gamle
        // fælles savedDraft: den kan stamme fra en anden bot eller tråd
        // med samme storageKey og lækkede tidligere ind i feltet her.
        // savedDraft skrives kun som spejl af den aktive scope (andre
        // ChatView-udvidelser nulstiller draft/savedDraft sammen), den
        // læses ikke længere som startværdi.
        activeDraftKey = Self.draftKey(storageKey: storageKey, owner: preferenceOwnerID, session: sessionID)
        if let scoped = UserDefaults.standard.string(forKey: activeDraftKey) {
            draft = scoped
        } else {
            draft = initialDraft
        }
        savedDraft = draft
        if !draft.isEmpty, !initialDraft.isEmpty, initialDraft != draft {
            attachedQuote = initialDraft
            quoteDestination = effectiveReplySource
        }
        threadMemoryPaused = AgentMemory.ThreadPause.isPaused(botID: preferenceOwnerID, sessionID: sessionID)
        reloadOutbox()
    }

    static func draftKey(storageKey: String, owner: UUID, session: UUID) -> String {
        AppStorageKeys.chatDraft(storageKey) + ".\(owner.uuidString).\(session.uuidString)"
    }

    // Kaldes ved bot- og trådskift: den gamle kladde gemmes under sin egen
    // nøgle, før den nye tråds kladde lægges i feltet. Intet overskrives.
    private func switchDraftScope() {
        guard loaded else { return }
        let next = Self.draftKey(storageKey: storageKey, owner: preferenceOwnerID, session: sessionID)
        guard next != activeDraftKey else { return }
        if !activeDraftKey.isEmpty { UserDefaults.standard.set(draft, forKey: activeDraftKey) }
        activeDraftKey = next
        let stored = UserDefaults.standard.string(forKey: next) ?? ""
        draft = stored
        savedDraft = stored
        // S06: spejlet følger altid den nye scope — aldrig den gamle.
        // 18F: menu-kontakten skal vise den nye tråds pausetilstand.
        threadMemoryPaused = AgentMemory.ThreadPause.isPaused(botID: preferenceOwnerID, sessionID: sessionID)
        draftSavedIndicator = false
    }

    private func consumeEntryRequests() {
        guard loaded else { return }
        if let id = initialTurnID {
            defer { onConsumeSearch?() }
            guard task == nil else { chatNotice = "Vent på det aktuelle svar og åbn samtalen igen."; return }
            if !turns.contains(where: { $0.id == id }) {
                refreshHistorySessions()
                guard let session = archivedSessions.first(where: { $0.turns.contains(where: { $0.id == id }) }),
                      openConversation(session) else {
                    chatNotice = "Samtalen kunne ikke åbnes. Den kan være slettet."
                    return
                }
            }
            guard agentScopedTurns.contains(where: { $0.id == id }) else {
                chatNotice = "Beskeden tilhører en anden AI."
                return
            }
            composerFocused = false
            chatSearch = ""
            jumpToHistoryMessage(id)
            return
        }
        if !initialSearch.isEmpty {
            composerFocused = false
            chatSearch = initialSearch
            refreshHistorySessions()
            showHistory = true
            onConsumeSearch?()
        }
        guard task == nil else { return }
        if let request = newConversationRequest, handledNewConversation != request {
            handledNewConversation = request
            newConversation()
            onConsumeNewConversation?()
        }
        if preferPhone {
            changeLocation(.phone)
            onConsumePhonePreference?()
        }
    }

    private func chatHeading(wide: Bool, revealOutbox: @escaping () -> Void) -> some View {
        // Runde E (20F): ved tilgængelighedsstørrelser er den vandrette
        // overskriftsrække for trang — titlen blev presset mellem to
        // faste 92-punkts grupper og skaleret ned. Derfor stables de tre
        // dele lodret ved stor tekst, så titel og knapper får fuld
        // bredde hver for sig; ved almindelig tekst er rækken uændret.
        let headingLayout = chatTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: FadedSpacing.xs))
            : AnyLayout(HStackLayout(spacing: 0))
        return VStack(alignment: .leading, spacing: 4) {
            if palette.theme == .faded && !agentMode {
                headingLayout {
                    conversationAgentTitle
                    HStack(spacing: 5) {
                        if !demo && !ownerNeedsSelection && !composerFocused {
                            PinnedPhoneResult(owner: preferenceOwnerID, compact: true).id(preferenceOwnerID)
                        }
                        if !wide {
                            headerButton("Åbn sidemenu", icon: "line.3.horizontal", action: openChatHistory)
                                .accessibilityIdentifier("open-chat-history")
                        }
                        headerButton("Ny chat", icon: "plus", action: newConversation)
                            .disabled(task != nil || dictation.active)
                            .foregroundStyle(palette.cyan)
                            .background(palette.cyan.opacity(0.13), in: Circle())
                            .overlay { Circle().strokeBorder(palette.border).allowsHitTesting(false) }
                        conversationMenu
                            .background(palette.card, in: Circle())
                            .overlay { Circle().strokeBorder(palette.border).allowsHitTesting(false) }
                    }
                }
                chatStatusBubble
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilitySortPriority(2)
            } else {
            chatStatusBubble.frame(maxWidth: .infinity).accessibilitySortPriority(2)
            headingLayout {
                HStack(spacing: 4) {
                    if !wide {
                        headerButton("Åbn sidemenu", icon: "line.3.horizontal", action: openChatHistory)
                            .fadedGlassSurface(radius: 22).accessibilityIdentifier("open-chat-history")
                    } else if !agentMode {
                        headerButton("Chatindstillinger", icon: "slider.horizontal.3", action: openComposerSettings)
                            .fadedGlassSurface(radius: 22)
                    }
                    if !demo && !ownerNeedsSelection && !composerFocused {
                        PinnedPhoneResult(owner: preferenceOwnerID, compact: true).id(preferenceOwnerID)
                    }
                }.frame(width: palette.isDark && !agentMode ? nil : 92, alignment: .leading)
                conversationAgentTitle
                HStack(spacing: 0) {
                    if palette.isDark && !agentMode {
                        headerButton("Ny chat", icon: "plus", action: newConversation)
                            .disabled(task != nil || dictation.active)
                            .foregroundStyle(palette.cyan)
                    }
                    if !agentMode, openPrivateStudio != nil {
                        headerButton("Privat chat", icon: "lock", action: goToPrivateStudio)
                            .disabled(task != nil)
                    }
                    if agentMode {
                        headerButton("Chatindstillinger", icon: "slider.horizontal.3", action: openComposerSettings)
                    } else {
                        conversationMenu
                    }
                }
                .fadedGlassSurface(radius: 22, border: palette.border)
                .frame(width: palette.isDark && !agentMode ? nil : 92, alignment: .trailing)
            }
            }
            // QoL 02.1: diskret kvittering for, at kladden er gemt under
            // den aktive bot+tråd-nøgle (sættes kun af debounce-
            // gemningen, når skrivningen er sket).
            if draftSavedIndicator, !draft.isEmpty {
                Text("Kladde gemt")
                    .font(.caption).foregroundStyle(palette.secondary)
                    .accessibilityLabel("Kladden er gemt")
            }
            if !composerFocused {
                if !outboxEntries.isEmpty {
                    Button(action: revealOutbox) {
                        Label("Udbakke · \(outboxEntries.count)", systemImage: "tray")
                            .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, FadedSpacing.edge).padding(.bottom, FadedSpacing.s)
        .foregroundStyle(palette.text)
    }

    private var conversationMenu: some View {
        Menu {
            Button("Ny chat", systemImage: "square.and.pencil", action: newConversation)
                .disabled(task != nil || dictation.active)
            Button("Chatindstillinger", systemImage: "slider.horizontal.3", action: openComposerSettings)
            if palette.theme == .faded && !agentMode && openPrivateStudio != nil {
                Button("Privat chat", systemImage: "lock", action: goToPrivateStudio)
                    .disabled(task != nil)
            }
            if !demo {
                Button("Forbindelser", systemImage: "link") {
                    composerFocused = false
                    showServiceCenter = true
                }
                if effectiveReplySource == .phone && !ownerNeedsSelection {
                    Button("Samtalens kontekst", systemImage: "chart.pie") {
                        composerFocused = false
                        showContextBudget = true
                    }
                }
                Button("AI og håndfri samtale", systemImage: "person.wave.2") {
                    composerFocused = false
                    showConversationAgents = true
                }.disabled(task != nil || dictation.active || photoImportBusy)
                // Plan 5 (18F): pause for hukommelsesbrug i netop denne
                // tråd. Tilstanden bor i AgentMemory.ThreadPause og
                // tjekkes af OrdinaryAgentMemory.context ved hver
                // besked; den globale bot-kontakt i hukommelsesvisningen
                // røres ikke.
                Button(threadMemoryPaused ? "Fortsæt hukommelse for denne tråd" : "Sæt hukommelse på pause for denne tråd",
                       systemImage: threadMemoryPaused ? "brain" : "pause.circle") {
                    threadMemoryPaused.toggle()
                    AgentMemory.ThreadPause.setPaused(threadMemoryPaused, botID: preferenceOwnerID, sessionID: sessionID)
                }
            }
            Divider()
            Button("Ryd chat", systemImage: "trash", role: .destructive) {
                composerFocused = false
                confirmsClearChat = true
            }
            .disabled(task != nil || !outboxEntries.isEmpty || (turns.isEmpty && draft.isEmpty))
        } label: {
            Image(systemName: palette.isDark ? "gearshape" : "square.and.pencil")
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Chatmenu, forbindelser og indstillinger")
        .confirmationDialog("Ryd denne chat?", isPresented: $confirmsClearChat, titleVisibility: .visible) {
            Button("Ryd chat", role: .destructive, action: clearCurrentChat)
            Button("Annuller", role: .cancel) {}
        } message: {
            Text("Beskeder og kladden i denne chat slettes. Andre samtaler, gemte opgaver og modeller bevares.")
        }
    }

    func openChatHistory() {
        composerFocused = false
        refreshHistorySessions()
        showHistory = true
    }

}

/// Share follow intent between the two conversation surfaces. Text changes
/// mark unread replies. Only a layout change or an explicit jump needs a scroll.
@MainActor struct ChatTranscriptFollow: ViewModifier {
    @Binding var reading: ChatFollowState
    let proxy: ScrollViewProxy
    let bottom: String
    let session: UUID
    let latest: UUID?
    let reply: String?
    let request: Int
    let jumping: Bool
    // Plan 4 runde A (02F): alle besked-id'er i visningen, så "første
    // ulæste svar" kan findes præcist i stedet for kun det seneste.
    var ids: [UUID] = []
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @State private var pending: Task<Void, Never>?
    @State private var firstUnreadID: UUID?
    @State private var returnAnchorID: UUID?
    @State private var jumpedToUnread = false

    private struct Metrics: Equatable {
        let near: Bool
        let height: CGFloat
        let viewport: CGFloat
    }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Metrics.self) { geometry in
                Metrics(near: geometry.contentSize.height - geometry.visibleRect.maxY < 90,
                        height: geometry.contentSize.height, viewport: geometry.visibleRect.height)
            } action: { previous, current in
                if previous.near != current.near { reading.measure(nearBottom: current.near) }
                if previous.height != current.height || previous.viewport != current.viewport { schedule() }
            }
            .onScrollPhaseChange { _, phase in
                let touching = phase == .tracking || phase == .interacting || phase == .decelerating
                if touching { cancel() }
                reading.interaction(touching)
            }
            .onChange(of: session) { if !jumping { jump() } }
            .onChange(of: request) { if !jumping { jump() } }
            .onChange(of: latest) {
                if latest == nil { reading.jumpToLatest() }
                else if !jumping {
                    // 02F: husk det første svar, der ankom, mens brugeren
                    // læste længere oppe — det er springmålet, ikke det
                    // seneste svar.
                    if !reading.followsLatest, firstUnreadID == nil { firstUnreadID = latest }
                    reading.receivedContent(); schedule()
                }
            }
            .onChange(of: reading.followsLatest) { _, follows in
                if follows { firstUnreadID = nil; returnAnchorID = nil; jumpedToUnread = false }
            }
            .onChange(of: reply) {
                if !jumping && !reading.followsLatest && !reading.hasUnread { reading.receivedContent() }
            }
            .overlay(alignment: .bottom) {
                if !reading.followsLatest && latest != nil {
                    // Runde E (20F): de tre springknapper side om side er
                    // for trange ved stor tekst og kunne klippe teksten.
                    // Ved tilgængelighedsstørrelser stables de lodret i
                    // stedet, hver med fuld højde og ombrydende tekst.
                    let followLayout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                        : AnyLayout(HStackLayout(spacing: 8))
                    followLayout {
                        // 02F: hop til det første ulæste svar — og tilbage
                        // til læsepositionen bagefter. Læsepositionen er
                        // beskeden lige før det første ulæste svar.
                        if reading.hasUnread, let target = firstUnreadID, ids.contains(target), !jumpedToUnread {
                            Button("Første ulæste svar", systemImage: "envelope.badge") {
                                if let index = ids.firstIndex(of: target), index > 0 { returnAnchorID = ids[index - 1] }
                                jumpedToUnread = true
                                withAnimation(reduceMotion || calmMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(target, anchor: .top) }
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .buttonStyle(.plain)
                            .fadedGlassSurface(radius: 22)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        if jumpedToUnread, let anchor = returnAnchorID {
                            Button("Tilbage til læseposition", systemImage: "arrow.uturn.up") {
                                jumpedToUnread = false
                                withAnimation(reduceMotion || calmMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(anchor, anchor: .top) }
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .buttonStyle(.plain)
                            .fadedGlassSurface(radius: 22)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        Button(reading.hasUnread ? "Nyt svar" : "Seneste besked", systemImage: "arrow.down", action: jump)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .buttonStyle(.plain)
                            .fadedGlassSurface(radius: 22)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                }
            }
            .onDisappear { cancel() }
    }

    private func cancel() {
        pending?.cancel()
        pending = nil
    }

    private func jump() {
        reading.jumpToLatest()
        schedule()
    }

    private func schedule() {
        guard !jumping, latest != nil, reading.permitsAutomaticScroll, pending == nil else { return }
        pending = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(70)) } catch { return }
            guard !Task.isCancelled else { return }
            pending = nil
            guard reading.permitsAutomaticScroll else { return }
            proxy.scrollTo(bottom, anchor: .bottom)
        }
    }
}
