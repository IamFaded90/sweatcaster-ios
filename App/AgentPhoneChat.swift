import AVFAudio
import PhoneAgentCore
import SwiftUI
import UIKit

@MainActor struct AgentPhoneChat: View {
    struct Model: Identifiable {
        let id: String
        let title: String
    }

    struct DraftPreview {
        let text: String
        let save: (String) -> Void
    }

    let bot: VillageBot
    let api: LiveAPI?
    let startsOnPhone: Bool
    let opensAction: UUID?
    let instagramPrompt: String?
    let instagramPhoto: Data?
    struct SharedPhoto {
        let data: Data
        let onUse: () -> Void
    }

    let sharedAttachment: AgentShareAttachment?
    let sharedPhoto: SharedPhoto?
    let draftPreview: DraftPreview?
    enum Source: String, CaseIterable, Identifiable {
        case phone = "iPhone", pc = "PC", composio = "Composio"
        var id: Self { self }
        var title: String { self == .composio ? "AI på nettet" : rawValue }
        var icon: String {
            switch self {
            case .phone: "iphone"
            case .pc: "desktopcomputer"
            case .composio: "cloud"
            }
        }
    }
    enum RoutePreference: String {
        case auto = "Auto", phone = "iPhone", pc = "PC", cloud = "Composio"
        var title: String { self == .cloud ? "AI på nettet" : rawValue }
    }
    @Environment(\.dismiss) var dismiss
    @Environment(\.fadedPalette) var palette
    @Environment(\.dynamicTypeSize) private var greetingSize
    @Environment(\.scenePhase) var phase
    @AppStorage(AppStorageKeys.phoneModel) var preferredModel = "apple"
    @AppStorage var rememberedModel: String
    @AppStorage var rememberedPCModel: String
    @AppStorage var rememberedSource: String
    @AppStorage var voiceOverride: String
    @AppStorage var dictationLanguage: String
    @AppStorage var voicePauseSeconds: Double
    @State var selectedModel = ""
    @State var models: [Model] = []
    @State var pcModels: [Model] = []
    @State var selectedPCModel = ""
    @ObservedObject var composioCloud = ComposioCloudAccount.shared
    @ObservedObject var nvidiaCloud = NvidiaCloudAccount.shared
    @ObservedObject var openRouterCloud = OpenRouterCloudAccount.shared
    @State var selectedComposioModel = "deepseek-chat"
    @State var choseChatRoute = false
    @State var usePhoneOnce = false
    @State var checkingPCModels = false
    @State private var pcCatalogTarget: String?
    @State var activePCReplyTarget: String?
    @State var pcConnectionFailed = false
    @State var pcPhotoNeedsLocal = false
    @State var pcRouteReload = 0
    @State var turns: [PrivateChatTurn] = []
    @State private var transcriptReading = ChatFollowState()
    @State var draft = ""
    @State var dayPlanRequest: DayPlan.Request?
    @State var imageRevision: ChatImageSelection?
    @State var attachedPhoto: Data?
    @State var loadingPhoto = false
    @State var sentPhotos: [UUID: Data] = [:]
    @FocusState var composerFocused: Bool
    @State var showingComposerActions = false
    @State var notice: String?
    @State var running: Task<Void, Never>?
    @State var activePhoneTaskID: UUID?
    @State var activity = "Klargør svaret"
    @State var activityRoute = ""
    @State var pendingPrompt: String?
    @State var showModels = false
    @State var showRouteSettings = false
    @State var showOfflineSetupAfterRouteSettings = false
    @State var showOfflineSetup = false
    @State var showPhoneConnections = false
    @State var startOfflineAfterSetup = false
    @State private var showPreparedResults = false
    @State var showEverydayTools = false
    @State var showAgentShortcuts = false
    @State var selectedAgentShortcut: (() -> Void)?
    @State var interactiveTool: AgentInteractiveTool?
    @State var artifactRevision: AssistantArtifactDestination?
    @State var showTasteChoices = false
    @State private var showPCTools = false
    @State var showDocuments = false
    @State var nextDocument: AgentDocument?
    @State var documentDestination: Source = .phone
    @State var pickingTaskFiles = false
    @State var taskFileImport: Task<Void, Never>?
    @State var showTranscript = false
    let transcriptSessionID: UUID
    @State var transcriptPauseRevision = 0
    @State var showRecordingTranscript = false
    @State var translating: PrivateChatTurn?
    @State var gmailDraft: PrivateChatTurn?
    @State var gmailCheck: AgentGmailCheck.Request?
    @State var openAgentAction: UUID?
    @State var agentActionRefresh = UUID()
    @State var instagramPlanRequest: AgentInstagramPlanChange?
    @State var modelBeforeSettings = ""
    @State var loaded = false
    @State var web = false
    @State var answerAsCard = false
    @State var wakeID = UUID()
    @State var appleDictation = ChatDictation()
    @State var whisper = AgentWhisperCapture()
    @State var showVoice = false
    @State var handsFree = false
    @State var waitingForVoice = false
    @State var handsFreeOffline = false
    @State var voiceSilence: Task<Void, Never>?
    @State var listeningTask: Task<Void, Never>?
    @State var voiceRun = UUID()
    @State var pcVoiceReplyID: UUID?
    // Runde C (03E/03F): fortryd seneste diktering og fortsæt afbrudt oplæsning.
    @State var dictationUndo: AgentDictationUndo?
    @State var voiceResumeTurnID: UUID?
    @State var spokenLanguage = "da-DK"
    @StateObject var speech = SpeechBox()
    @StateObject var kokoro = ChristelPlayer()

    init(bot: VillageBot, api: LiveAPI? = nil, startsOnPhone: Bool = false, opensAction: UUID? = nil,
         instagramPrompt: String? = nil, instagramPhoto: Data? = nil,
         sharedAttachment: AgentShareAttachment? = nil, sharedPhoto: SharedPhoto? = nil, draftPreview: DraftPreview? = nil,
         showsVoiceControls: Bool = false, parentSessionID: UUID? = nil) {
        self.transcriptSessionID = parentSessionID ?? bot.id
        _showingComposerActions = State(initialValue: showsVoiceControls)
        self.bot = bot
        self.api = api
        self.startsOnPhone = startsOnPhone
        self.opensAction = opensAction
        self.instagramPrompt = instagramPrompt
        self.instagramPhoto = instagramPhoto
        self.sharedAttachment = sharedAttachment
        self.sharedPhoto = sharedPhoto
        self.draftPreview = draftPreview
        _attachedPhoto = State(initialValue: sharedPhoto?.data)
        _nextDocument = State(initialValue: sharedAttachment?.document)
        _rememberedModel = AppStorage(wrappedValue: "", PhoneModels.agentModelKey(bot.id))
        _rememberedPCModel = AppStorage(wrappedValue: "", PhoneModels.agentPCModelKey(bot.id))
        _rememberedSource = AppStorage(wrappedValue: Source.phone.rawValue, "agent-chat.source." + bot.id.uuidString.lowercased())
        _voiceOverride = AppStorage(wrappedValue: "", PhoneModels.agentVoiceKey(bot.id))
        _dictationLanguage = AppStorage(wrappedValue: "da-DK", "agent-chat.dictation-language." + bot.id.uuidString.lowercased())
        _voicePauseSeconds = AppStorage(wrappedValue: 2.5, "agent-chat.voice-pause." + bot.id.uuidString.lowercased())
    }

    var keepHistory: Bool { bot.id != VillageBot.lumiID }
    var cleanDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    var draftKey: String { AppStorageKeys.chatSession("agent-phone-\(bot.id.uuidString.lowercased())") }
    var recoverableDraft: String { draft.isEmpty ? pendingPrompt ?? "" : draft }
    var routePreference: RoutePreference {
        guard keepHistory, !startsOnPhone || choseChatRoute else { return .phone }
        return RoutePreference(rawValue: rememberedSource) ?? .phone
    }
    var source: Source {
        if usePhoneOnce || handsFreeOffline { return .phone }
        switch routePreference {
        case .auto: return canUsePCForMessage ? .pc : .phone
        case .phone: return .phone
        case .pc: return .pc
        case .cloud: return .composio
        }
    }
    var pcCatalogReady: Bool {
        guard let api else { return false }
        return pcCatalogTarget == api.queueTargetID && !checkingPCModels && !pcConnectionFailed
    }
    var pcTextReady: Bool { pcCatalogReady && pcModels.contains { $0.id == selectedPCModel } }
    var pcPhotoReady: Bool { pcCatalogReady && !pcPhotoNeedsLocal }
    var canUsePCForMessage: Bool {
        if attachedPhoto != nil { return pcPhotoReady }
        if imageRevision != nil { return api != nil && !pcConnectionFailed }
        return pcTextReady
    }
    var needsPhoneAlternative: Bool {
        routePreference == .pc && !usePhoneOnce && !handsFreeOffline && !canUsePCForMessage
    }
    var canUsePhoneOnce: Bool {
        attachedPhoto != nil || (imageRevision != nil ? StudioImageModel.fluxKlein.isInstalled : !models.isEmpty)
    }
    var currentModel: String {
        source == .phone ? selectedModel : source == .pc ? selectedPCModel : selectedComposioModel
    }

    var cloudModels: [Model] {
        guard keepHistory else { return [] }
        var result: [Model] = []
        if composioCloud.allows("deepseek") { result.append(.init(id: "deepseek-chat", title: "DeepSeek · Composio")) }
        if composioCloud.allows("grok") { result.append(.init(id: "grok-4.7", title: "Grok · Composio")) }
        if nvidiaCloud.enabled {
            result.append(contentsOf: nvidiaCloud.models.map { .init(id: $0, title: NvidiaCloud.title($0)) })
        }
        if openRouterCloud.enabled {
            result.append(contentsOf: openRouterCloud.models.map { .init(id: $0, title: OpenRouterCloud.title($0)) })
        }
        return FadedModelRegistry.unique(result)
    }

    var sourceModels: [Model] { source == .phone ? models : source == .pc ? pcModels : cloudModels }
    var chosenModelReady: Bool {
        if source == .pc { return pcTextReady }
        return sourceModels.contains { $0.id == currentModel }
    }

    var body: some View {
        NavigationStack {
            persistedConversation
        }
        .sheet(item: $artifactRevision) { AssistantArtifactEditor(destination: $0, api: api, model: selectedModel) }
        .onChange(of: nextDocument?.id) { _, _ in
            if keepHistory, let document = nextDocument {
                AssistantContextStore.shared.publish(.init(id: "document:" + document.id.uuidString,
                    kind: .document, title: document.name, fields: [.init(name: "owner", value: bot.id.uuidString)]))
            }
        }
    }

    private var agentWelcomeActions: some View {
        let layout = greetingSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Button { interactiveTool = .dayPlan } label: {
                agentShortcutCover("Min dag", artwork: MuseTool.dawn.artwork)
            }
            Button { interactiveTool = .songStudio(SongDraft()) } label: {
                agentShortcutCover("Lav sang", artwork: MuseTool.mic.artwork)
            }
        }
        .buttonStyle(MusePress()).disabled(running != nil)
    }

    private func agentShortcutCover(_ title: String, artwork: Image?) -> some View {
        VStack(spacing: 0) {
            if let artwork { MuseThumbnail(image: artwork, height: 96, radius: 0) }
            Text(title).font(.headline).foregroundStyle(palette.text)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .background(palette.card)
        .clipShape(.rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(palette.border) }
    }

    private var conversationScroll: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    AgentSpeakingStage(bot: bot, listening: appleDictation.active || whisper.active, thinking: running != nil, api: api)
                    if whisper.active, !whisper.livePreview.isEmpty {
                        Text("Foreløbig tekst · " + whisper.livePreview).font(.callout).foregroundStyle(.secondary)
                    }
                    if keepHistory {
                        AssistantJobsView(owner: bot.id, api: api,
                                          taskID: source == .phone ? turns.last?.phoneTaskID : nil)
                    }
                    if turns.isEmpty && gmailCheck == nil && !composerFocused {
                        VStack(spacing: 12) {
                            VillageBotAvatar(bot: bot, size: 62, radius: 31).accessibilityHidden(true)
                            Text("Tal med " + bot.name).font(.title2.bold())
                            if keepHistory {
                                agentWelcomeActions
                                agentActionShortcuts
                            }
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 16)
                    }
                    if let gmailCheck, gmailCheck.afterTurn == nil { gmailCard(gmailCheck) }
                    journalTurns
                    if !composerFocused {
                        personalFollowUp
                        if keepHistory, phase == .active, source == .phone, routePreference == .phone || usePhoneOnce,
                           running == nil, pendingPrompt == nil, !handsFree, !appleDictation.active, !whisper.active,
                           !web, !answerAsCard, imageRevision == nil, !loadingPhoto, attachedPhoto == nil, interactiveTool == nil {
                            AgentWorkflowSuggestion(owner: bot.id, draft: $draft, limit: 1_200)
                                .id(bot.id)
                        }
                    }
                    if let notice { FadedDetailText(notice) }
                    if needsPhoneAlternative && running == nil && !checkingPCModels && !canUsePhoneOnce {
                        FadedDetailText("Hent en iPhone-model under Modeller og forbindelser for at svare lokalt.")
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(FadedSpacing.edge)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .modifier(ChatTranscriptFollow(reading: $transcriptReading, proxy: scroll, bottom: "end",
                                           session: bot.id, latest: turns.last?.id, reply: turns.last?.reply,
                                           request: 0, jumping: false))
            .onChange(of: gmailCheck?.id) { _, id in
                if id != nil { transcriptReading.receivedContent() }
            }
            .onChange(of: openAgentAction) { _, id in
                if let id {
                    transcriptReading.browseEarlier()
                    scroll.scrollTo(id, anchor: .center)
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: FadedSpacing.xs) {
                    if keepHistory {
                        PhoneAgentLiveControls(id: activePhoneTaskID ?? turns.last?.phoneTaskID, owner: bot.id)
                    }
                    composer
                }
            }
        }
    }

    private var journalTurns: some View {
        let latest = turns.reduce(into: [UUID: UUID]()) { result, turn in
            if keepHistory, let id = turn.phoneTaskID { result[id] = turn.id }
        }
        return ChatJournalRows(latest: latest) { records in
            ForEach(turns) { turn in
                let live = turn.phoneTaskID.flatMap { latest[$0] } == turn.id
                let record = turn.phoneTaskID.flatMap { records[$0] }
                agentChatEntry(presentedTurn(turn, task: live ? record : nil), liveAnswer: live)
                if turn.source == PhoneServiceAccess.statusSource, turn.botID == bot.id, turn.id == turns.last?.id {
                    GmailStatusActions(owner: bot.id)
                }
                if live, let record, record.owner == bot.id, turn.botID == nil || turn.botID == bot.id {
                    PhoneServiceRepairLink(task: record, activeTurn: turn.id == turns.last?.id)
                    AgentConnectPrompt(task: record)
                }
                if let gmailCheck, gmailCheck.afterTurn == turn.id { gmailCard(gmailCheck) }
            }
        }
    }

    private func presentedTurn(_ turn: PrivateChatTurn, task: AgentRecord?) -> PrivateChatTurn {
        guard let task, keepHistory, task.owner == bot.id, task.id == turn.phoneTaskID,
              turn.botID == nil || turn.botID == bot.id else { return turn }
        var display = turn
        display.reply = task.state == .completed ? task.answer : ""
        return display
    }

    private var conversationScreen: some View {
        conversationScroll
            .background { FadedBackground() }
            .foregroundStyle(palette.text)
            .navigationTitle(bot.name + " · Agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { conversationToolbar }
    }

    @ToolbarContentBuilder private var conversationToolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } }
        ToolbarItem(placement: .principal) {
            FadedStatusBubble(status: running != nil ? "Arbejder…" : bot.name,
                              tone: running != nil ? .working : .waiting, bot: bot)
                .lineLimit(1)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("Forberedt til dig", systemImage: "tray.full") { showPreparedResults = true }
            Button("Hverdagsværktøjer", systemImage: "wrench.and.screwdriver") { showEverydayTools = true }
                .disabled(running != nil)
        }
        if keepHistory {
            ToolbarItem(placement: .topBarTrailing) { agentActionShortcuts.labelStyle(.iconOnly) }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Personlighed og privat samtale", systemImage: "person.crop.circle.badge.sparkles") {
                    interactiveTool = .personality
                }
                .disabled(running != nil)
            }
        }
        if api != nil && keepHistory {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Agentens PC-værktøjer", systemImage: "desktopcomputer") { showPCTools = true }
                    .disabled(running != nil)
            }
        }
    }

    private var conversationTools: some View {
        conversationScreen
            .sheet(isPresented: $showAgentShortcuts, onDismiss: runSelectedAgentShortcut) {
                agentShortcutsSheet
            }
            .sheet(isPresented: $showPCTools) {
                if let api { AgentPCToolsView(api: api, botID: bot.id) }
            }
            .sheet(item: $interactiveTool, onDismiss: {
                if keepHistory, running == nil {
                    let savedImages = Set(MigratedAppData.shared.regularStudioTurns()
                        .filter { $0.botID == bot.id && $0.imageName != nil }.map(\.id))
                    turns.removeAll { $0.imageName != nil && !savedImages.contains($0.id) }
                }
            }) { tool in interactiveToolSheet(tool) }
            .confirmationDialog("Hvad skal vi finde til " + bot.name + "?", isPresented: $showTasteChoices,
                                titleVisibility: .visible) {
                tasteChoices
                Button("Annuller", role: .cancel) {}
            }
            .sheet(isPresented: $showPreparedResults) {
                NavigationStack {
                    ClaudePreparedResultsView(chatSession: transcriptSessionID,
                        currentBotProvider: ClaudeChatBotProvider(currentBot: .init(id: bot.id, name: bot.name)),
                        approvalGateway: ClaudeChatReviewGateway(owner:bot.id,session:transcriptSessionID) { id,digest in
                            guard keepHistory, let live = turns.first(where:{ $0.id == id && $0.botID == bot.id }),
                                  let action = live.agentAction, action.receipt == nil,
                                  action.reviewSession == transcriptSessionID, action.reviewDigest == digest,
                                  let saved = MigratedAppData.shared.regularStudioTurns().first(where:{ $0.id == id && $0.botID == bot.id }),
                                  saved.prompt == live.prompt, saved.agentAction?.reviewDigest == digest else { return false }
                            openAgentAction = id
                            showPreparedResults = false
                            return true
                        })
                        .id(transcriptSessionID)
                        .toolbar { Button("Luk") { showPreparedResults = false } }
                }
            }
            .sheet(isPresented: $showEverydayTools) { everydayToolsSheet }
            .sheet(isPresented: $showRouteSettings, onDismiss: {
                if showOfflineSetupAfterRouteSettings {
                    showOfflineSetupAfterRouteSettings = false
                    showOfflineSetup = true
                }
            }) { routeSettings }
            .sheet(isPresented: $showDocuments) {
                AgentDocumentsView(bot: bot, api: api, answersOnPC: source == .pc) { document in
                    nextDocument = document
                    documentDestination = source
                    web = false
                } onRemove: { id in
                    if nextDocument?.includes(id) == true { nextDocument = nil }
                }
            }
            .fileImporter(isPresented: $pickingTaskFiles, allowedContentTypes: AgentDocumentIndex.localTypes,
                          allowsMultipleSelection: true) { importTaskFiles($0) }
    }

    @ViewBuilder private func interactiveToolSheet(_ tool: AgentInteractiveTool) -> some View {
        Group {
        switch tool {
        case .dayPlan: DayPlanView(bot: bot, request: dayPlanRequest).onDisappear { dayPlanRequest = nil }
        case .scanDocument: DocumentScanView(bot: bot, model: selectedModel)
        case .audioJournal: AudioJournalView(bot: bot, model: selectedModel)
        case .capture: CaptureReviewView(bot: bot, model: selectedModel) { receipt in addAgentAction("Fang og følg op", kind: .workflow("Kilde og opfølgning"), receipt: receipt, source: "iPhone") }
        case .memory(let sources): AgentMemoryView(bot: bot, highlighted: sources, sessionID: bot.id, onOpenSource: { turnID in
            // Plan 5 (18B): luk hukommelsesarket og rul til kildeturnen
            // via den eksisterende openAgentAction-rulning i
            // samtalevisningen.
            // Plan 9 (F023): sessionID er samme nøgle (bot.id), som
            // afsendelsesvejen bruger til ThreadPause, så visningen kan
            // vise trådlaget for netop denne samtale.
            interactiveTool = nil
            openAgentAction = turnID
        })
        case .answerBasis(let turnID): AnswerBasisView(
            bot: bot,
            turn: turns.first(where: { $0.id == turnID }),
            onOpenSource: { sourceTurnID in
                // Samme mønster som .memory: luk arket og rul til
                // kildeturnen. Kladden og resten af chatten røres ikke.
                interactiveTool = nil
                openAgentAction = sourceTurnID
            },
            onOpenMemory: { sources in
                interactiveTool = .memory(sources)
            })
        case .linux(let query):
            AgentLocalCodeView(bot: bot, model: selectedModel, initial: query, linux: true) { file in
                addAgentAction("Linux", kind: .workflow("Linux på iPhone"),
                               receipt: file.name + "\n\n" + String(file.text.prefix(6_000)), source: "iPhone")
            }
        case .localCode(let query):
            AgentLocalCodeView(bot: bot, model: selectedModel, initial: query) { file in
                addAgentAction("Lokal kode", kind: .workflow("Lokalt værktøj"),
                               receipt: "Lokal kodekørsel · \(file.name)\n\n" + String(file.text.prefix(6_000)), source: "iPhone")
            }
        case .skills:
            AgentSkillsView(bot: bot, onResult: { receipt in
                addAgentAction("Valgt kontakt", kind: .workflow("Telefonværktøjer"), receipt: receipt, source: "iPhone")
            }, onDraft: { invocation in
                guard pendingPrompt == nil, running == nil else {
                    notice = "Vent til den igangværende opgave er stoppet eller færdig."
                    return
                }
                guard !AgentSkillLibrary.firstLineIsInvocation(draft), !AgentSkillLibrary.Recipe.hasMarker(draft) else {
                    notice = "Der er allerede valgt en arbejdsmetode i kladden."
                    return
                }
                let updated = invocation + "\n" + draft
                guard updated.count <= 1_200 else {
                    notice = "Der er ikke plads til arbejdsmetoden i den nuværende kladde."
                    return
                }
                usePhoneOnce = true
                if AgentSkillLibrary.hasPhoneMethod(invocation) {
                    web = false
                    answerAsCard = false
                }
                draft = updated
            })
        case .contacts(let query):
            AgentContactsView(bot: bot, initialQuery: query) { receipt in addAgentAction("Valgt kontakt", kind: .workflow("Telefonværktøjer"), receipt: receipt, source: "iPhone") }
        case .browser(let task):
            AgentBrowserView(bot: bot, model: selectedModel, initialTask: task) { receipt in
                draft = ""
                addAgentAction("Agentbrowser", kind: .workflow("Arbejde i browseren"), receipt: receipt, source: "iPhone")
            }
        case .cameraGuide(let question, let photo):
            CameraGuideView(bot: bot, api: api, model: selectedModel, initialQuestion: question, initialPhoto: photo) { receipt in
                attachedPhoto = nil; draft = ""
                addAgentAction("Kamerahjælp", kind: .workflow("Kamerahjælp"), receipt: receipt, source: "Foto")
            }
        case .personalSearch(let query): PersonalHubSearchView(bot: bot, model: selectedModel, query: query)
        case .creative(let project): CreativeProjectView(bot: bot, model: selectedModel, initial: project)
        case .taskJourney:
            AgentTaskJourneyView(bot: bot, model: selectedModel, api: api) { receipt, _ in
                addAgentAction("Tag dig af min retursag", kind: .workflow("Retur og opfølgning"), receipt: receipt, source: "iPhone")
            }
        case .personality: AgentPersonalityView(bot: bot)
        case .musicMix: MusicMixView()
        case .ambience: VillageAmbienceView(scene: "village", title: "landsbyen")
        case .caseTracker:
            CaseTrackerView(bot: bot, api: api, model: selectedModel) { receipt in
                addAgentAction("Følg sagen til dørs", kind: .workflow("Sagsopfølgning"), receipt: receipt, source: "iPhone")
            }
        case .songStudio(let initial): SongStudioView(api: api, initial: initial)
        case .productHunt(let query, let photo):
            ProductHuntView(bot: bot, api: api, model: selectedModel, query: query, photo: photo) { receipt in
                attachedPhoto = nil
                addAgentAction("Find fra et billede", kind: .workflow("Produktfund"), receipt: receipt, source: "Web")
            }
        case .evening(let request):
            EveningPlanView(initial: request) { kind in
                interactiveTool = nil; dismiss(); FadedHubRoute.open(kind)
            }
        case .arcade(let command):
            ArcadeView(onBack: { interactiveTool = nil }, initialCommand: command, createCover: { interactiveTool = .images($0, nil) })
        case .images(let prompt, let reference):
            AgentImageWorkbench(bot: bot, api: api, prompt: prompt, reference: reference) { turn in
                turns.append(turn)
                draft = ""
                attachedPhoto = nil
            }
        case .workspace(let kind, let prompt):
            AgentWorkspaceView(bot: bot, api: api, model: selectedModel, initialKind: kind, initialPrompt: prompt,
                               resumeTask: { id in
                interactiveTool = nil
                resumeLocalWorkspaceRun(id)
            }) { document in
                nextDocument = document
                if source == .composio { usePhoneOnce = true }
                documentDestination = source
                interactiveTool = nil
                notice = "Filen er vedhæftet. Skriv, hvad du vil bruge den til."
            }
        case .milestone(let kind, let prompt):
            milestoneSheet(kind, prompt: prompt)
        case .appointmentChange(let prompt):
            AgentAppointmentChange(api: api, prompt: prompt) { receipt, link in
                addAgentAction(prompt, kind: .workflow("Flyttet aftale"), receipt: receipt, link: link)
            }
        case .gmailCleanup(let prompt):
            AgentGmailCleanup(api: api, bot: bot, prompt: prompt) { receipt in
                addAgentAction(prompt, kind: .workflow("Mailoprydning"), receipt: receipt, source: "PC")
            }
        case .pcRepair(let prompt):
            AgentPCRepair(api: api, initialPrompt: prompt) { receipt in
                addAgentAction(prompt, kind: .workflow("Billedmotor på PC"), receipt: receipt, source: "PC")
            }
        case .agentComputer(let goal):
            NavigationStack {
                let roster = (try? MigratedAppData.shared.loadBots().get()) ?? []
                BotComputerView(bot: bot, roster: roster, api: api, initialPrompt: goal)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { interactiveTool = nil } } }
            }
        case .phoneScreen(let prompt):
            AgentScreenShareView(api: api, bot: bot, prompt: prompt) { image, question in
                attachedPhoto = image
                draft = AgentScreenIntent.draftForScreenshot(question, current: draft)
            }
        case .sales(let prompt):
            AgentSalesView(api: api, bot: bot, prompt: prompt)
        case .surprise(let prompt):
            VillageSurprisesView(api: api, bot: bot, prompt: prompt)
        case .builtTools(let prompt):
            if let api {
                NavigationStack {
                    AgentBuiltTools(api: api, initialBrief: prompt, buildsOnOpen: !prompt.isEmpty)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { interactiveTool = nil } } }
                }
            }
            else {
                NavigationStack {
                    ContentUnavailableView("Forbind PC’en", systemImage: "desktopcomputer",
                        description: Text("Værktøjsbyggeren kører på din PC. Dine lokale telefonværktøjer kan stadig bruges."))
                        .toolbar { Button("Luk") { interactiveTool = nil } }
                }
            }
        case .window(let prompt):
            AgentWindowHelp(api: api, botName: bot.name, bot: bot, prompt: prompt) { receipt in
                addAgentAction(prompt, kind: .workflow("PC-opgave"), receipt: receipt, source: "PC")
            }
        case .taste(let target, let kind):
            AgentTasteTest(bot: target, api: api, kind: kind)
        }
        }
        .textFieldStyle(.fadedTask)
        .scrollContentBackground(.hidden)
        .tint(palette.cyan)
        .background { FadedBackground() }
    }

    private var everydayToolsSheet: some View {
        NavigationStack {
            EverydayToolsView(showAppleApps: keepHistory, draftTitle: "Brug i chat") { text in
                guard running == nil, let updated = EverydayDraft.appending(text, to: draft, limit: 1_200) else {
                    return false
                }
                draft = updated
                showEverydayTools = false
                return true
            }
            .safeAreaInset(edge: .bottom) {
                if keepHistory { AssistantCaptureStrip().padding(FadedSpacing.edge) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Luk") { showEverydayTools = false } }
            }
        }
    }

    private var loadedConversation: some View {
        conversationTools
            .onChange(of: source) { if source == .composio { nextDocument = nil } }
            .onChange(of: api?.queueTargetID) { _, target in
                if let activePCReplyTarget, activePCReplyTarget != target {
                    running?.cancel()
                    notice = "PC-forbindelsen blev ændret. Du kan fortsætte med din kladde."
                }
            }
            .onChange(of: rememberedModel) {
                let model = PhoneModels.selectionID(for: rememberedModel)
                if PhoneModels.isReady(model) { selectedModel = model }
            }
            .onChange(of: rememberedPCModel) {
                selectedPCModel = rememberedPCModel.isEmpty ? (pcModels.first?.id ?? "") : rememberedPCModel
            }
            .onChange(of: cloudModels.map(\.id), initial: true) { _, available in
                if !available.contains(selectedComposioModel) { selectedComposioModel = available.first ?? "" }
            }
            .task {
                loadModels()
                if !loaded && keepHistory {
                    turns = MigratedAppData.shared.regularStudioTurns().filter { $0.botID == bot.id }
                    draft = draftPreview?.text ?? MigratedAppData.shared.chatDraft(draftKey)
                    if let opensAction, turns.contains(where: { $0.id == opensAction }) { openAgentAction = opensAction }
                    else if let instagramPrompt {
                        _ = beginInstagram(instagramPrompt, photo: instagramPhoto, fromWorkspace: true)
                    }
                }
                loaded = true
            }
            .task(id: (api?.queueTargetID ?? "") + ":" + String(pcRouteReload)) {
                await loadPCModels()
                await selectRequestedAdamVoiceIfAvailable()
            }
            .task(id: instagramPollingID) { await monitorInstagramReports() }
            .task(id: gmailCheck?.id) { await gmailCheck?.run(bot: bot, api: api) }
    }

    private var observedConversation: some View {
        loadedConversation
            .onChange(of: running != nil, initial: true) {
                ChatScreenWake.hold(wakeID, whileReplying: running != nil && phase == .active)
            }
            .onChange(of: speech.playback) { _, playback in
                if playback == nil, waitingForVoice, handsFree {
                    waitingForVoice = false
                    listenHandsFree()
                }
            }
            .onChange(of: kokoro.playing) { old, playing in
                if old && !playing { finishPCReading() }
            }
            .onChange(of: kokoro.notice) { _, problem in
                if let problem { if handsFree { stopVoice() }; notice = problem }
            }
            .onChange(of: appleDictation.problem) { _, problem in
                if !handsFreeOffline, let problem { stopVoice(); notice = problem }
            }
            .onChange(of: appleDictation.active) { _, active in
                if !active, handsFree, !handsFreeOffline, !waitingForVoice, running == nil, cleanDraft.isEmpty {
                    stopVoice()
                    notice = "Jeg hørte ingen ord. Start mikrofonen igen, når du er klar."
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
                // Runde C (03F): husk beskeden før stop, så oplæsningen kan
                // fortsættes fra sidste sætning, når opkaldet er slut.
                let interruptedTurn = pcVoiceReplyID
                stopVoice()
                if let interruptedTurn, kokoro.hasResumePoint {
                    voiceResumeTurnID = interruptedTurn
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: SwiftletPack.didChange)) { _ in if running == nil { loadModels() } }
        .onReceive(kokoro.$notice) { if let message = $0 { notice = message } }
    }

    private var persistedConversation: some View {
        observedConversation
            .sheet(isPresented: $showOfflineSetup, onDismiss: {
                loadModels()
                if startOfflineAfterSetup {
                    startOfflineAfterSetup = false
                    startHandsFree(offline: true)
                }
            }) {
                OfflineAgentSetup(bot: bot, model: Binding(get: { selectedModel }, set: {
                    selectedModel = $0; rememberedModel = $0
                }), voice: $voiceOverride, language: $dictationLanguage, api: api) { startOfflineAfterSetup = true }
            }
            .sheet(isPresented: $showPhoneConnections) { AgentPhoneConnections(api: api) }
            .sheet(isPresented: $showVoice) { voiceSettings }
            .sheet(isPresented: $showTranscript) { AgentDictationTranscript(segments: whisper.segments) }
            .sheet(isPresented: $showRecordingTranscript) {
                if let api { AgentRecordingTranscript(api: api, language: AgentWhisper.languageCode(dictationLanguage)) }
            }
            .sheet(item: $translating) { AgentTranslationView(original: $0.reply, suggestedModel: selectedModel, allowsCloud: keepHistory) }
            .sheet(item: $gmailDraft) { turn in
                if let api { GmailDraftView(api: api, draft: turn.reply) }
            }
            .task(id: recoverableDraft) {
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                saveDraft()
            }
            .onChange(of: phase) { _, value in
                if value == .active {
                    loadModels()
                    if pcConnectionFailed && api != nil { pcRouteReload += 1 }
                }
                else {
                    ChatScreenWake.hold(wakeID, whileReplying: false)
                    stopVoice()
                    saveDraft()
                    running?.cancel()
                    speech.stop()
                }
            }
            .onDisappear {
                ChatScreenWake.hold(wakeID, whileReplying: false)
                taskFileImport?.cancel()
                stopVoice()
                saveDraft()
                running?.cancel()
                speech.stop()
            }
    }

    func loadPCModels() async {
        guard !Task.isCancelled else { return }
        pcCatalogTarget = nil
        guard let api, keepHistory else {
            pcModels = []
            checkingPCModels = false
            return
        }
        checkingPCModels = true
        do {
            let catalog = try await api.v2Models()
            try Task.checkCancellation()
            pcModels = FadedModelRegistry.unique(PCModelSelection.installed(in: catalog).filter(PCModelSelection.usable))
                .map { Model(id: $0.id, title: $0.label) }
            selectedPCModel = rememberedPCModel.isEmpty ? (pcModels.first?.id ?? "") : rememberedPCModel
            pcCatalogTarget = api.queueTargetID
            pcConnectionFailed = false
            pcPhotoNeedsLocal = PCModelSelection.preferredVision(in: catalog) == nil
        } catch {
            if !Task.isCancelled { pcModels = []; pcConnectionFailed = true }
        }
        if !Task.isCancelled { checkingPCModels = false }
    }

    func edit(_ turn: PrivateChatTurn) {
        guard running == nil else { return }
        let photo = sentPhotos[turn.id]
        guard cleanDraft.isEmpty || cleanDraft == turn.prompt,
              taskFileImport == nil, !loadingPhoto, attachedPhoto == nil || attachedPhoto == photo,
              nextDocument == nil, imageRevision == nil else {
            notice = "Send din nuværende kladde, eller fjern de vedhæftede filer, før du redigerer en tidligere besked."
            return
        }
        draft = turn.prompt
        attachedPhoto = photo
        composerFocused = true
    }

    private var canRetryTurn: Bool {
        running == nil && taskFileImport == nil && cleanDraft.isEmpty && !loadingPhoto && attachedPhoto == nil
            && nextDocument == nil && imageRevision == nil
    }

    private func retry(_ turn: PrivateChatTurn, source: Source, model: String) {
        guard canRetryTurn, turn.imageName == nil, turn.documentSources == nil, sentPhotos[turn.id] == nil else { return }
        send(message: turn.prompt, source: source, model: model)
    }

    @ViewBuilder func retryMenu(_ turn: PrivateChatTurn) -> some View {
        Menu("Prøv med en anden model", systemImage: "arrow.clockwise") {
            Section("iPhone") {
                ForEach(models) { model in
                    Button(model.title) { retry(turn, source: .phone, model: model.id) }
                }
            }
            if pcCatalogReady && !pcModels.isEmpty {
                Section("PC") {
                    ForEach(pcModels) { model in
                        Button(model.title) { retry(turn, source: .pc, model: model.id) }
                    }
                }
            }
        }
        .disabled(!canRetryTurn)
    }

}
