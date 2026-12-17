// OfflineStudio.swift
// Ejer studiets delte tilstand og sammensætter de tre faner.

import LocalAuthentication
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct OfflineStudio: View {
    func selectHistoryImage(_ file: URL) {
        batchImageURLs = []
        batchTurnID = nil
        imageURL = file
    }

    let api: LiveAPI?
    let privateImagePC: LiveAPI?
    @Binding private var regularStudioUnlocked: Bool
    @State private var privateSessionOpen: Bool
    let onPrivateSessionEnded: () -> Void
    private let onPrivateUnlockChanged: (Bool) -> Void
    let ephemeralOnly: Bool
    let imageOnly: Bool
    let openingImageAgent: UUID?
    @State var useAgentImageStyle = true
    @State var studioPage: Page
    @State var imagePrompt: String
    @ObservedObject var studioNvidiaAccount = NvidiaCloudAccount.shared
    @State var studioImageRoute: StudioImageRoute
    @State var pendingBotID: UUID?
    @FocusState var imagePromptFocused: Bool
    @State private(set) var loadingModel = false
    @State var showPromptEditor = false
    @State var editingImagePrompt = false
    @State var importPromptFile = false
    @State var importChatText = false
    @State var privateDeadline: ContinuousClock.Instant?
    @State var sessionPreferences = StudioSessionPreferences()
    @AppStorage(AppStorageKeys.lumiReplyLanguage) var lumiReplyLanguage = "da-DK"
    @State var imageRevision: ChatImageSelection?
    @State var attachedChatPhoto: Data?
    @State var attachedEditingPhoto: StudioEditingPhoto?
    @State var secondChatPhoto: Data?
    @State var loadingSecondChatPhoto = false
    @State var loadingChatPhoto = false
    @State var sentChatPhotos: [UUID: Data] = [:]
    @State var pcImageCatalog = StudioPCImageCatalog.checking
    @State var pcImageRefresh = 0
    @State var showImageDownloads = false
    @State var showPrivateVideo = false
    @State var privateVideoSource: URL?
    @State var privateVideoChatInput: (photo: Data, prompt: String)?
    @State var privateModelDownload: Task<Void, Never>?
    @State var privateModelProgress = 0.0
    @State var privateModelProblem: String?
    @State var confirmPrivateModelRemoval = false
    @State var showSessionNote = false
    @State var showPrivateAttachmentTools = false
    @State var showStudioSettings = false
    @State var confirmNewConversation = false
    @State private var confirmPrivateStudioExit = false
    @State var privateScrollState = ChatFollowState()
    @State var privateScrollTask: Task<Void, Never>?
    @State var privateScrollID: UUID?
    @State var privateSearchJump: UUID?
    @State var sessionNote = ""
    @State var dictation = ChatDictation()
    @State var idleRevision = UUID()
    @State var idleAsleep = false
    @AppStorage(AppStorageKeys.offlineStudioAutoSleepMinutes) var autoSleepMinutes = 5.0
    @State var privateChatEffort: ChatEffort = .automatic
    @AppStorage(AppStorageKeys.offlineStudioPersonalityPreset) var personalityPreset = "bot"
    @AppStorage(AppStorageKeys.offlineStudioVoicePreview) var previewLanguage = "da-DK"
    @AppStorage(AppStorageKeys.offlineStudioVoiceDa) var danishVoiceID = ""
    @AppStorage(AppStorageKeys.offlineStudioVoiceEn) var englishVoiceID = ""
    @AppStorage(AppStorageKeys.offlineStudioChatBackdrop) var backdropData = Data()
    @Environment(\.dismiss) var dismiss
    @Environment(\.fadedPalette) var palette
    @Environment(\.scenePhase) var studioPhase
    @Environment(\.dynamicTypeSize) var studioTypeSize
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @AppStorage(AppStorageKeys.qolHaptics) var studioHaptics = true
    @AppStorage(AppStorageKeys.qolReduceMotion) var calmMotion = false
    @State private var reloadNotice = false
    @AppStorage(AppStorageKeys.offlineStudioEnabled) var enabled = false
    @AppStorage(AppStorageKeys.phoneModel) var textModel = "apple"
    @AppStorage(AppStorageKeys.offlineStudioLora) var loraName = ""
    private var botData: Data { MigratedAppData.shared.villageBots }
    @AppStorage(AppStorageKeys.privateBotId) var privateBotID = ""
    @AppStorage(AppStorageKeys.privateChatPromptsV1) var promptHistoryData = Data()
    @AppStorage(AppStorageKeys.phoneModelLiteBattery) var liteBatteryEnabled = false
    @State var showModels = false
    @State var showBotBuilder = false
    @State var importLoRA = false
    @State var prompt = ""
    @State var answer = ""
    @State var status = ""
    @State var imageURL: URL?
    @State var imageComparisonSource: StudioImageComparisonSource?
    @State var task: Task<Void, Never>?
    @AppStorage(AppStorageKeys.offlineStudioImageModel) var savedImageModel = "sd_v1.5_f16.ckpt"
    @AppStorage(AppStorageKeys.studioImagesAutoSavePhotos) var autoSaveStudioPhotos = false
    @AppStorage(AppStorageKeys.studioImagesAllowPCFallback) var allowPCFallback = true
    @AppStorage(AppStorageKeys.studioImagesLoraLabels) var loraLabelsData = Data()
    @State var negativeImagePrompt = ""
    @State var pendingImages: [StudioImageRequest] = []
    @State var generatingImages = false
    @State var galleryFilter: StudioGalleryFilter = .all
    @State var galleryTag = ""
    @State var cachedFilteredHistory: [URL] = []
    @State var cachedGalleryTags: [String] = []
    @State var selectedGalleryImages: Set<URL> = []
    @State var selectingGalleryImages = false
    @State var confirmGalleryDelete = false
    @State var galleryIndex = StudioGalleryIndex()
    @State var galleryMutation: UInt64 = 0
    @State var galleryLoadID: UUID?
    @State var galleryHasLoaded = false
    @State var galleryError: String?
    @State var transientDetails: [URL: StudioImageDetails] = [:]
    @State var privateImages: [URL: Data] = [:]
    @State var photosSaving: Set<URL> = []
    @State var pendingPrivatePhoto: StudioMultiShare?
    @State var photoAuthentication: LAContext?
    @State var confirmStudioPanic = false
    @State var panicDeletesDownloads = false
    @State var imageDetailsSheet: StudioImageSheet?
    @State var imageViewer: StudioImageSheet?
    @State var studioShareSheet: StudioMultiShare?
    @State var tagsDraft = ""
    @State var loraPreviewSelection: PhotosPickerItem?
    @State var loraPreviewRefresh = 0
    @AppStorage(AppStorageKeys.offlineStudioImageFavorites) var imageFavoritesData = Data()
    @AppStorage(AppStorageKeys.offlineStudioImageBatteryProtection) var imageBatteryProtection = true
    @State var studioSeed: UInt32?
    @State var basePhoto: PhotosPickerItem?
    @State var baseImage: Data?
    @State var baseEditingPhoto: StudioEditingPhoto?
    @State var secondBaseImage: Data?
    @State var loadingSecondBase = false
    @State var referenceMask: StudioReferenceMask?
    @State var showReferenceMaskEditor = false
    @State var loadingBaseImage = false
    @State var batchImageURLs: [URL] = []
    @State var batchTurnID: UUID?
    @State var upscaleProgress: Double?
    @State var imageCooling = false
    @State var imagePhase = StudioImagePhase.ready
    @State var activeImageRequest: StudioImageRequest?
    @State var imageActualRoute = ""
    @State var temporaryImagesID = UUID()
    @StateObject var conversationSearch = PrivateConversationSearch()
    @State var useLoRA = false
    @State var authenticating = false
    @State var studioAuthentication: LAContext?
    @State var turns: [PrivateChatTurn] = []
    @State var privateReplyIssues: [UUID: String] = [:]
    @State var loaded = false
    @State var chatWorkID: UUID?
    @State var textContextLimit = 2048
    @State var privateBatteryLevel: Float = -1
    @StateObject var speech = SpeechBox()
    @StateObject var studioPCSpeech = ChristelPlayer()
    @State var studioPCSlot: SpeechBox.Playback?
    @State var lumiQuickSpeech = false
    @State var lumiReplyTiming: LumiReplyTiming?
    @State var pendingImageDeletion: URL?
    @State var pendingLoRADeletion: String?
    @FocusState var promptFocused: Bool

    enum Page: String, CaseIterable, Identifiable {
        case chat = "Chat", images = "Billeder", gallery = "Galleri og indstillinger"
        var id: Self { self }
        var title: String { self == .gallery ? "Galleri" : rawValue }
    }

    init(api: LiveAPI?, sessionUnlocked: Binding<Bool>, onPrivateSessionEnded: @escaping () -> Void = {},
         initialPage: Page? = nil, initialImagePrompt: String = "", initialBotID: UUID? = nil,
         ephemeralOnly: Bool = false, imageOnly: Bool = false, privateImagePC: LiveAPI? = nil,
         onBack: (() -> Void)? = nil, onPrivateUnlockChanged: @escaping (Bool) -> Void = { _ in }) {
        self.onBack = onBack
        self.onPrivateUnlockChanged = onPrivateUnlockChanged
        self.api = ephemeralOnly ? nil : api
        self.privateImagePC = ephemeralOnly ? (privateImagePC ?? api) : nil
        _regularStudioUnlocked = sessionUnlocked
        _privateSessionOpen = State(initialValue: imageOnly)
        self.onPrivateSessionEnded = onPrivateSessionEnded
        self.ephemeralOnly = ephemeralOnly
        let presentsOnlyImages = imageOnly
        self.imageOnly = presentsOnlyImages
        self.openingImageAgent = initialBotID
        _studioPage = State(initialValue: presentsOnlyImages ? .images : initialPage ?? .chat)
        _studioImageRoute = State(initialValue: presentsOnlyImages && api != nil ? .pc : .automatic)
        _imagePrompt = State(initialValue: String(initialImagePrompt.prefix(2_000)))
        _pendingBotID = State(initialValue: initialBotID)
    }

    var privateSession: Bool { ephemeralOnly }
    private let onBack: (() -> Void)?
    var agentImageStyle: AgentImageTasteStyle? {
        guard let openingImageAgent else { return nil }
        let owner = selectedPrivateBot?.id ?? openingImageAgent
        return AgentImageTasteStyle.selected(for: owner)
    }
    var agentImagePrompt: String {
        let text = imagePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return useAgentImageStyle ? agentImageStyle?.applying(to: text) ?? text : text
    }
    var sessionUnlocked: Bool {
        get { privateSession ? privateSessionOpen : imageOnly || regularStudioUnlocked }
        nonmutating set {
            if privateSession {
                guard privateSessionOpen != newValue else { return }
                privateSessionOpen = newValue
                onPrivateUnlockChanged(newValue)
            }
            else if !imageOnly { regularStudioUnlocked = newValue }
        }
    }
    var studioEnabled: Bool { privateSession || imageOnly || enabled }
    var imageModel: String { privateSession ? sessionPreferences.imageModel : savedImageModel }
    var sessionExpired: Bool { privateDeadline.map { $0 <= .now } ?? false }

    var privateReferenceOptions: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(referenceMask == nil ? "Markér det, du vil ændre" : "Ret markeringen",
                   systemImage: "paintbrush.pointed") {
                imagePromptFocused = false
                showReferenceMaskEditor = true
            }.frame(minHeight: 44)
            if sessionPreferences.imageRoute != .pc || !sessionPreferences.pcImageModel.isFlux {
                Picker("Hvor meget må billedet ændres?", selection: $sessionPreferences.referenceMode) {
                    ForEach(StudioReferenceMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.menu)
            }
            if sessionPreferences.imageRoute == .phone, referenceMask != nil,
               let size = baseEditingPhoto?.geometry {
                Label("PNG · \(size.width) × \(size.height) px", systemImage: "photo")
                    .font(.subheadline.weight(.semibold))
                FadedDetailText("Kun markeringen udskiftes. Resten hentes fra originalen på din iPhone. Modellen arbejder på en mindre kopi.")
            } else {
                FadedDetailText("Markér hele området, du vil ændre, og beskriv resultatet. Prøv fx “en blå jakke med hvide knapper”.")
            }
        }
    }

    func setReferenceImage(_ data: Data?, editingPhoto: StudioEditingPhoto? = nil) {
        if !generatingImages, activeImageRequest?.maskPhoto != nil {
            activeImageRequest = nil
            imagePhase = .ready
        }
        baseImage = data
        baseEditingPhoto = privateSession && editingPhoto?.preview == data ? editingPhoto : nil
        if data == nil { secondBaseImage = nil; loadingSecondBase = false }
        referenceMask = nil
        showReferenceMaskEditor = false
    }

    var historyFolder: URL { StudioImageFiles.library }
    var privateImageFolder: URL {
        URL(string: "fadedai-private://studio/\(temporaryImagesID.uuidString)")!
    }
    var privateBots: [VillageBot] { VillageBot.list(from: botData) }
    var selectedPrivateBot: VillageBot? {
        if ephemeralOnly || imageOnly { return nil }
        return privateBots.first { $0.id.uuidString == privateBotID } ?? privateBots.first
    }
    var configuredPrivateBot: VillageBot? {
        if ephemeralOnly { return privateBots.first { $0.id == VillageBot.lumiID } ?? .lumi() }
        return selectedPrivateBot
    }
    var usesLumiReplyLanguage: Bool {
        privateSession && (ephemeralOnly || selectedPrivateBot?.id == VillageBot.lumiID)
    }

    var currentBotTurns: [PrivateChatTurn] { turns.filter(belongsToCurrentBot) }

    func belongsToCurrentBot(_ turn: PrivateChatTurn) -> Bool {
        if ephemeralOnly { return turn.botID == nil }
        let botID = selectedPrivateBot?.id
        if let owner = turn.botID { return owner == botID }
        return botID == privateBots.first?.id
    }
    var history: [URL] {
        if privateSession { return privateImages.keys.sorted { $0.lastPathComponent > $1.lastPathComponent } }
        return galleryIndex.files
    }

    var body: some View {
        NavigationStack { studioNavigation }
            .navigationBarBackButtonHidden(true)
            .interactiveDismissDisabled(privateSession && !imageOnly && sessionUnlocked)
            .task {
                if privateSession && !imageOnly { authenticate() }
            }
    }

    private var studioChrome: some View {
        // Keep concrete view types shallow at presentation boundaries. Building the
        // full nested type here exhausted the Swift runtime stack on iPhone.
        AnyView(studioContent)
            .navigationBarBackButtonHidden(true)
            .background { FadedBackground(variant: privateSession ? .privateChat : .standard) }
            .navigationTitle(ephemeralOnly ? (imageOnly ? "Lumi · iPhone" : "Privat chat") : (sessionUnlocked ? studioPage.title : "Privat område"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .overlay(alignment: .top) {
                if reloadNotice && sessionUnlocked {
                    Text("Lokal model genindlæst for at spare hukommelse")
                        .font(.callout).padding(12)
                            .foregroundStyle(palette.text)
                            .background(palette.card, in: RoundedRectangle(cornerRadius: 14))
                        .padding(.top, 8)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .localModelReloaded)) { _ in reloadNotice = true }
            .task(id: reloadNotice) {
                guard reloadNotice else { return }
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                reloadNotice = false
            }
            .task(id: sessionUnlocked && task != nil && studioHaptics && studioPhase == .active) {
                guard sessionUnlocked, task != nil, studioHaptics, studioPhase == .active else { return }
                let feedback = UIImpactFeedbackGenerator(style: .soft)
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                    if LocalCompute.isRunning && !imageCooling { feedback.impactOccurred(intensity: 0.30) }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !showStudioSettings {
                    if privateSession && !imageOnly {
                        ToolbarItem(placement: .principal) {
                            HStack(spacing: 7) {
                                Image(systemName: "lock").foregroundStyle(palette.iris).accessibilityHidden(true)
                                Text("Privat chat").font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.75)
                            }
                            .accessibilityAddTraits(.isHeader)
                        }
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Tilbage", systemImage: "chevron.left") {
                            if privateSession && !imageOnly && sessionUnlocked {
                                confirmPrivateStudioExit = true
                            } else {
                                leaveStudio()
                            }
                        }
                    }
                    if sessionUnlocked && studioPage == .chat {
                        ToolbarItem(placement: .topBarTrailing) {
                            HStack(spacing: 8) {
                                Menu("Samtale og indstillinger", systemImage: "slider.horizontal.3") {
                                    if privateSession, !imageOnly {
                                        Button("Søg i samtalen", systemImage: "magnifyingglass") {
                                            if canShowStudio { conversationSearch.presented = true }
                                        }.disabled(currentBotTurns.isEmpty || task != nil)
                                    }
                                    Button("Ny samtale", systemImage: "square.and.pencil") {
                                        if !hasConversationToClear { newPrivateConversation() }
                                        else { confirmNewConversation = true }
                                    }
                                    Button("Indstillinger", systemImage: "slider.horizontal.3") { showStudioSettings = true }
                                    if privateSession {
                                        Divider()
                                        Button("Afslut privat session", systemImage: "lock", role: .destructive) {
                                            panicDeletesDownloads = false
                                            confirmStudioPanic = true
                                        }
                                    }
                                }.disabled(task != nil)
                            }
                        }
                    } else if sessionUnlocked {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Indstillinger", systemImage: "slider.horizontal.3") { showStudioSettings = true }
                        }
                    }
                }
            }
    }

    private func leaveStudio() {
        stopStudioImageQueue()
        closeChatSession()
        if let onBack { onBack() } else { dismiss() }
    }

    private var studioPresentations: some View {
        AnyView(studioChrome)
            .sheet(isPresented: $showModels, onDismiss: {
                if privateSession, !textReady {
                    sessionPreferences.textModel = privateDefaultTextModel
                }
                textContextLimit = contextWindow(for: effectiveTextModel)
            }) {
                if privateSession {
                    PhoneModelsView(allowsImageDownloads: false, privateSessionModel: sessionPreferences.textModel) { id in
                        guard canShowStudio, task == nil else { return }
                        sessionPreferences.textModel = id
                        resetIdleTimer()
                        showModels = false
                    }
                } else {
                    PhoneModelsView()
                }
            }
            .sheet(isPresented: $showImageDownloads) {
                PhoneModelsView(initialImages: true)
            }
            .sheet(isPresented: $showPrivateVideo, onDismiss: {
                privateVideoSource = nil
                privateVideoChatInput = nil
                resetIdleTimer()
            }) {
                LumiStudio(api: privateImagePC, videoOnly: true,
                           initialVideoReference: privateVideoChatInput?.photo ?? privateVideoSource.flatMap { privateImages[$0] },
                           initialVideoPrompt: privateVideoChatInput?.prompt ?? "",
                           onVideoActivity: { resetIdleTimer() })
                    .accessibilityHidden(!canShowStudio)
                    .overlay {
                        if !canShowStudio { palette.background.ignoresSafeArea() }
                    }
            }
            .sheet(isPresented: $showBotBuilder) {
                VillageBotBuilder(api: privateSession ? nil : api, bot: selectedPrivateBot,
                                  onBack: { showBotBuilder = false })
            }
            .fullScreenCover(isPresented: $showPromptEditor) { studioPromptEditor }
            .sheet(isPresented: $showReferenceMaskEditor) {
                if canShowStudio, let baseImage, let photo = UIImage(data: baseImage) {
                    StudioReferenceMaskEditor(photo: photo, mask: referenceMask, onActivity: { resetIdleTimer() }) { chosen in
                        if canShowStudio && self.baseImage == baseImage {
                            referenceMask = chosen
                            resetIdleTimer()
                        }
                    }
                }
            }
            .sheet(item: $imageDetailsSheet) { item in
                if canShowStudio { imageDetailsView(item.url) }
            }
            .sheet(item: $studioShareSheet) { item in
                if canShowStudio { StudioImageShareController(files: item.files) }
            }
            .fullScreenCover(item: $imageViewer) { item in
                if canShowStudio {
                    let files = filteredImageHistory.contains(item.url) ? filteredImageHistory : batchImageURLs
                    StudioImageViewer(files: files.contains(item.url) ? files : [item.url], selected: item.url,
                                      privateImages: privateSession ? privateImages : [:])
                }
            }
            .confirmationDialog("Slet de valgte billeder?", isPresented: $confirmGalleryDelete) {
                Button("Slet valgte billeder", role: .destructive) {
                    for file in filteredImageHistory where selectedGalleryImages.contains(file) { deleteImage(file) }
                    selectedGalleryImages.removeAll()
                    selectingGalleryImages = false
                }
            }
            .fileImporter(isPresented: $importLoRA, allowedContentTypes: [.data]) { result in
                if case .success(let url) = result { loadLoRA(url) }
            }
            .confirmationDialog("Slet dette billede permanent?", isPresented: Binding(
                get: { pendingImageDeletion != nil }, set: { if !$0 { pendingImageDeletion = nil } }
            ), presenting: pendingImageDeletion) { file in
                Button("Slet billede", role: .destructive) { deleteImage(file) }
            }
            .confirmationDialog("Slet den importerede LoRA fra FadedAI?", isPresented: Binding(
                get: { pendingLoRADeletion != nil }, set: { if !$0 { pendingLoRADeletion = nil } }
            ), presenting: pendingLoRADeletion) { name in
                Button("Slet LoRA", role: .destructive) { removeImportedLoRA(name) }
            }
    }

    private var studioPrivacyControls: some View {
        AnyView(studioPresentations)
            .sheet(isPresented: $conversationSearch.presented, onDismiss: { conversationSearch.close() }) {
                if privateSession && !imageOnly && canShowStudio {
                    PrivateConversationSearchSheet(search: conversationSearch, turns: currentBotTurns) { id in
                        privateSearchJump = id
                    }
                }
            }
            .navigationDestination(isPresented: $showStudioSettings) { studioSettingsPage }
            .alert("Forlad Privat chat?", isPresented: $confirmPrivateStudioExit) {
                Button("Bliv i chatten", role: .cancel) { }
                Button("Forlad og ryd session", role: .destructive, action: leaveStudio)
            } message: {
                Text("Samtalen, sessionsnoter og midlertidige billeder ryddes.")
            }
            .confirmationDialog("Start en ny samtale?", isPresented: $confirmNewConversation, titleVisibility: .visible) {
                Button("Start ny samtale", role: .destructive) { newPrivateConversation() }
            } message: {
                Text(privateSession ? "Denne samtale, sessionsnoter og midlertidige billeder ryddes. Downloadede modeller bevares."
                                    : "Samtalen med den valgte bot ryddes. De andre samtaler bevares.")
            }
            .sheet(isPresented: $showSessionNote) { sessionNoteSheet }
            .fileImporter(isPresented: $importChatText, allowedContentTypes: [.plainText]) { result in
                if case .success(let url) = result { loadPromptFile(url, intoImages: false) }
            }
            .confirmationDialog("Gem private billeder i Fotos?", isPresented: Binding(
                get: { pendingPrivatePhoto != nil }, set: { if !$0 { pendingPrivatePhoto = nil } }
            ), titleVisibility: .visible, presenting: pendingPrivatePhoto) { item in
                Button("Gem i Fotos") { exportPrivatePhotos(item.files) }
                Button("Annuller", role: .cancel) { }
            } message: { _ in
                Text("Kopier bliver i Fotos efter sessionen og kan synkroniseres med iCloud.")
            }
            .confirmationDialog(panicDeletesDownloads ? "Slet studiets indhold og lokale modeller?" : "Ryd denne private session?",
                                isPresented: $confirmStudioPanic, titleVisibility: .visible) {
                Button(privateSession ? "Ryd og afslut session" : "Ryd og lås", role: .destructive) {
                    clearStudioContent(includingModels: panicDeletesDownloads)
                }
            } message: {
                Text(panicDeletesDownloads ? "Studiets gemte samtaler og billeder slettes også uden for den private session. Downloadede tekst- og billedmodeller samt LoRA fjernes. Kopier i Fotos og Apples systemmodel bevares."
                                          : "Samtaler, noter og billeder fra sessionen forsvinder. Modeller på telefonen og kopier i Fotos bliver liggende.")
            }
    }

    private var studioSessionLifecycle: some View {
        AnyView(studioPrivacyControls)
            .onAppear {
                if privateSession { onPrivateUnlockChanged(sessionUnlocked) }
                activateChatIfNeeded(); resetIdleTimer()
            }
            .onChange(of: sessionUnlocked) { _, unlocked in
                if unlocked { activateChatIfNeeded() }
                else {
                    confirmPrivateStudioExit = false
                    if loaded || authenticating {
                        stopStudioImageQueue()
                        closeChatSession()
                    }
                }
                resetIdleTimer()
            }
            .onChange(of: studioPage) { _, page in
                if page != .chat {
                    if lumiQuickSpeech { stopStudioSpeech(); lumiQuickSpeech = false }
                    lumiReplyTiming = nil
                    promptFocused = false
                    dictation.stop()
                }
                if page != .images { imagePromptFocused = false }
                resetIdleTimer()
            }
            .onChange(of: showStudioSettings) { _, _ in resetIdleTimer() }
            .onChange(of: conversationSearch.presented) { _, visible in
                if visible { privateSearchJump = nil }
            }
            .onChange(of: studioPhase) { _, phase in handleStudioPhase(phase) }
            .onChange(of: privateBotID) {
                lumiQuickSpeech = false
                lumiReplyTiming = nil
                imageRevision = nil; conversationSearch.close(); stopStudioSpeech()
            }
            .onReceive(speech.$isSpeaking) { speaking in
                if speaking { markLumiPlayback(speech.playback) }
            }
            .onReceive(studioPCSpeech.$playing) { playing in
                if playing { markLumiPlayback(studioPCSlot) }
            }
            .onChange(of: studioPCSpeech.notice) { _, message in
                if let message, canShowStudio { status = message }
            }
            .onChange(of: history, initial: true) { rebuildGalleryCache() }
            .onChange(of: galleryFilter) { rebuildGalleryCache() }
            .onChange(of: galleryTag) { rebuildGalleryCache() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                rebuildGalleryCache()
            }
            .task(id: sessionUnlocked && !privateSession && studioPhase == .active) {
                guard sessionUnlocked, !privateSession, studioPhase == .active else { return }
                await refreshPublicGallery()
            }
            .task(id: privateDeadline) { await awaitPrivateExpiry() }
    }

    private var studioNavigation: some View {
        AnyView(studioSessionLifecycle)
            .onChange(of: task != nil) { _, _ in resetIdleTimer(extendPrivacy: false) }
            .onChange(of: autoSleepMinutes) { _, _ in resetIdleTimer() }
            .onChange(of: sessionPreferences.idleMinutes) { _, _ in resetIdleTimer() }
            .onChange(of: sessionPreferences.modelTimeoutMinutes) { _, _ in resetIdleTimer() }
            .onChange(of: imagePrompt) { _, _ in resetIdleTimer() }
            .onChange(of: prompt) { _, text in
                resetIdleTimer()
                guard loaded, sessionUnlocked, !privateSession, !imageOnly else { return }
                do { try MigratedAppData.shared.saveRegularStudioDraft(text) }
                catch { AppDiagnostics.record(error); status = "Kladde kunne ikke gemmes." }
            }
            .task(id: idleRevision) { await sleepStudioWhenIdle() }
            .onReceive(NotificationCenter.default.publisher(for: .localModelLoadState)) { _ in
                loadingModel = LocalCompute.isLoadingModel
            }
            .task(id: effectiveTextModel) { textContextLimit = contextWindow(for: effectiveTextModel) }
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in
                privateBatteryLevel = UIDevice.current.batteryLevel
            }
            .onDisappear {
                guard !conversationSearch.presented, !showStudioSettings, !showModels, !showImageDownloads, !showPrivateVideo, !showBotBuilder, !showPromptEditor, !showSessionNote,
                      !showReferenceMaskEditor, !importPromptFile, !importChatText, !importLoRA, imageViewer == nil,
                      imageDetailsSheet == nil, studioShareSheet == nil else { return }
                stopStudioImageQueue()
                closeChatSession()
            }
    }

    @ViewBuilder private var studioContent: some View {
        if studioPhase != .active {
            FadedBackground(variant: privateSession ? .privateChat : .standard)
        } else if canShowStudio {
            VStack(spacing: 0) {
                if privateSession {
                    if studioPage != .chat || !promptFocused { privateStudioRail }
                } else {
                    Group {
                        if studioTypeSize.isAccessibilitySize { studioPicker.pickerStyle(.menu) }
                        else { studioPicker.pickerStyle(.segmented) }
                    }
                    .frame(minHeight: 44)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                }
                if !privateSession || studioPage == .gallery { studioOperationStatus }
                studioPageContent
            }
            .padding(.top, privateSession ? 4 : 0)
            .simultaneousGesture(TapGesture().onEnded { _ in resetIdleTimer() })
        } else if privateSession && imageOnly {
            VStack(spacing: 18) {
                Image(systemName: "lock.shield").font(.largeTitle).foregroundStyle(palette.purple)
                    .accessibilityHidden(true)
                Text(status.isEmpty ? "Privat session afsluttet." : status)
                    .font(.callout).multilineTextAlignment(.center).foregroundStyle(palette.secondary)
                FadedPrimaryButton("Start ny privat session", icon: "lock.open") { sessionUnlocked = true }
            }.padding(24)
        } else {
            privateLockScreen
        }
    }

    private var privateStudioRail: some View {
        VStack(spacing: 5) {
            if studioPage == .chat {
                // Private text never goes to the PC. This shortcut opens only
                // the existing image setup, without copying any chat material.
                HStack(spacing: 0) {
                    Label("iPhone", systemImage: "iphone")
                        .font(.subheadline.bold()).foregroundStyle(palette.onIris)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background { ChatLocationHighlight() }
                        .accessibilityLabel("Privat tekstchat kører på iPhone")
                        .accessibilityAddTraits(.isSelected)
                    Button {
                        guard privateImagePC != nil, task == nil else { return }
                        sessionPreferences.imageRoute = .pc
                        studioPage = .images
                    } label: {
                        Label(privateImagePC == nil ? "PC · offline" : "PC · billeder", systemImage: "desktopcomputer")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityHint("Åbner PC til billeder. Din tekstchat forbliver på iPhone.")
                    .buttonStyle(.plain)
                    .disabled(privateImagePC == nil || task != nil)
                }
                .padding(.horizontal, 3)
                .fadedGlassSurface(radius: 24, tint: palette.iris.opacity(0.14), border: palette.border)
            }
            if studioTypeSize.isAccessibilitySize {
                studioPicker.pickerStyle(.menu).frame(minHeight: 44)
            } else {
                HStack(spacing: 3) {
                    ForEach(Page.allCases.filter { !imageOnly || $0 != .chat }) { page in
                        let selected = page == studioPage
                        Button {
                            studioPage = page
                        } label: {
                            Label(page.title, systemImage: privatePageIcon(page))
                                .font(.subheadline.weight(selected ? .semibold : .medium))
                                .lineLimit(1).minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .padding(.horizontal, 3)
                                .foregroundStyle(selected ? palette.text : palette.secondary)
                                .overlay(alignment: .bottom) {
                                    if selected {
                                        Capsule().fill(palette.iris).frame(height: 2)
                                            .shadow(color: palette.iris.opacity(0.48), radius: 4)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .background(alignment: .bottom) { Rectangle().fill(palette.border).frame(height: 1) }
            }
        }
        .frame(maxWidth: 720)
        .padding(.horizontal, 16)
        .padding(.top, studioPage == .chat ? 0 : 7)
        .padding(.bottom, 8)
    }

    private func privatePageIcon(_ page: Page) -> String {
        switch page {
        case .chat: "bubble"
        case .images: "photo"
        case .gallery: "rectangle.stack"
        }
    }

    private var privateLockScreen: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 38, weight: .medium))
                        .foregroundStyle(palette.isDark ? FadedBrand.sky : palette.text)
                        .frame(width: 84, height: 84)
                        .background { ChatGlassSurface(radius: 27, colors: [FadedBrand.blue, palette.purple]) }
                        .accessibilityHidden(true)
                    VStack(spacing: 9) {
                        Text(privateSession ? "Dit private rum" : "Lås studiet op").font(.largeTitle.bold())
                            .foregroundStyle(palette.text).accessibilityAddTraits(.isHeader)
                        Text(privateSession
                             ? "Lås op med Face ID eller Touch ID. Samtalen ryddes, når sessionen slutter."
                             : "Brug Face ID eller Touch ID til at åbne studiet.")
                            .font(.body).foregroundStyle(palette.secondary)
                    }
                    FadedPrimaryButton(authenticating ? "Låser op…" : "Lås op", icon: "faceid") { authenticate() }
                        .disabled(authenticating || studioPhase != .active)
                    if !status.isEmpty && !sessionUnlocked {
                        Text(status).font(.callout).foregroundStyle(palette.secondary)
                    }
                }
                .padding(24).frame(maxWidth: 440)
                .background { ChatGlassSurface(radius: 32, colors: [FadedBrand.blue, palette.purple]) }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20).padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var studioPageContent: AnyView {
        switch imageOnly && studioPage == .chat ? .images : studioPage {
        case .chat:
            return AnyView(studioChatPage)
        case .images:
            return AnyView(studioImagesPage)
        case .gallery:
            return AnyView(studioGalleryPage.safeAreaInset(edge: .bottom, spacing: 0) {
                if privateSession { privateSessionFooter }
            })
        }
    }

    private var privateSessionFooter: some View {
        FadedSecondaryButton("Ryd session", icon: "trash", role: .destructive) {
            panicDeletesDownloads = false
            confirmStudioPanic = true
        }
        .accessibilityHint("Fjerner denne sessions samtaler, noter og billeder. Bevarer modeller.")
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, FadedSpacing.edge).padding(.vertical, FadedSpacing.s)
        .background(.ultraThinMaterial)
    }

    private var studioPicker: some View {
        Picker(imageOnly ? "Visning i Billeder" : "Visning i Privat Studio", selection: $studioPage) {
            ForEach(Page.allCases.filter { !imageOnly || $0 != .chat }) { page in
                Text(page.title).tag(page)
                    .accessibilityLabel(page.title)
            }
        }
    }

    @ViewBuilder var studioOperationStatus: some View {
        if task != nil && !generatingImages {
            ChatWorkStatus(title: loadingModel ? "Indlæser modellen" : "Arbejder på svaret", detail: status) { task?.cancel() }
        } else if !status.isEmpty && !generatingImages {
            VStack(alignment: .leading, spacing: 4) {
                if loadingModel && task != nil {
                    ProgressView("Indlæser model i hukommelsen…")
                        .progressViewStyle(.linear).tint(palette.cyan)
                }
                if !status.isEmpty { Text(status).font(.callout).foregroundStyle(palette.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, privateSession ? 0 : FadedSpacing.edge)
        }
    }
}
