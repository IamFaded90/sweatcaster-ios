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
    private let onPrivateUnlockChanged: ((() -> Bool)?) -> Void
    let ephemeralOnly: Bool
    let imageOnly: Bool
    let openingImageAgent: UUID?
    @State var useAgentImageStyle = true
    @State var studioPage: Page
    @State var imagePrompt: String
    @ObservedObject var studioNvidiaAccount = NvidiaCloudAccount.shared
    @State var studioCanvas = StudioCanvas.square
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
    enum StudioPanel { case conversation, voice, pictures, storage }
    @State var studioPanel: StudioPanel?
    @Environment(\.accessibilityReduceMotion) var reducePanelMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) var calmPanelMotion = false
    @State var confirmNewConversation = false
    @State private var confirmPrivateStudioExit = false
    @State var privateScrollState = ChatFollowState()
    @State var privateScrollTask: Task<Void, Never>?
    @State var privateScrollID: UUID?
    @State var privateSearchJump: UUID?
    @State var sessionNote = ""
    @AppStorage(PrivateStudioArchive.autoClearKey) var privateAutoClear = true
    @State var privateArchiveIssue: String?
    @State var privateArchiveBlocked = false
    @State var privateImageIDs: [String: UUID] = [:]
    @State var privatePhotoIDs: [UUID: UUID] = [:]
    @State var privateSaveRevision = UUID()
    @State var confirmAutoClear = false
    @State var confirmKeepPrivate = false
    @State var sessionScene: LumiSceneCard?
    @State var showRoleplayEditor = false
    @Namespace private var privateTabSelection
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
    @Environment(\.verticalSizeClass) var studioHeightClass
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
    @State var studioBatchSize = 1
    // Session only. Never copy images, prompts, masks or private drafts between models.
    struct PhoneImageOptions {
        var format: StudioCanvas = .square
        var seed: UInt32?
        var enhance = false
        var adapter: String?
    }
    @State var phoneImageOptions: [String: PhoneImageOptions] = [:]
    @State var imageComparisonSource: StudioImageComparisonSource?
    @State var task: Task<Void, Never>?
    @AppStorage(AppStorageKeys.offlineStudioImageModel) var savedImageModel = "sd_v1.5_f16.ckpt"
    @AppStorage(AppStorageKeys.studioImagesAutoSavePhotos) var autoSaveStudioPhotos = false
    @AppStorage(AppStorageKeys.studioImagesAllowPCFallback) var allowPCFallback = true
    @AppStorage(AppStorageKeys.studioImagesLoraLabels) var loraLabelsData = Data()
    @State var negativeImagePrompt = ""
    @State var pendingImages: [StudioImageRequest] = []
    @State var generatingImages = false
    @State var chatImageTask: Task<Void, Never>?
    @State var choosingPrivatePC = false
    @State var privateTextPC: V2Models.Entry?
    @State var chatImageTurn: UUID?
    @State var speechTurnGeneration = UUID()
    @State var galleryFilter: StudioGalleryFilter = .all
    @State var galleryTag = ""
    @State var galleryQuery = StudioGalleryQuery()
    @State var galleryFolder = ""
    @State var galleryFolders: [String] = []
    @State var galleryFolderDraft = ""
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
    @Namespace var imageZoom
    @State var imageViewer: StudioImageSheet?
    @State var studioShareSheet: StudioMultiShare?
    @State var tagsDraft = ""
    @State var loraPreviewSelection: PhotosPickerItem?
    @State var loraPreviewRefresh = 0
    @AppStorage(AppStorageKeys.offlineStudioImageFavorites) var imageFavoritesData = Data()
    @AppStorage(AppStorageKeys.offlineStudioImageBatteryProtection) var imageBatteryProtection = true
    /// Plan 11 (Billede F#18): automatisk oprydning af gamle ikke-favoritter.
    /// Standard er slået FRA — sletning sker kun, når brugeren slår den til.
    @AppStorage(AppStorageKeys.studioImagesAutoDeleteOld) var autoDeleteOldImages = false
    @State var studioSeed: UInt32?
    @State var basePhoto: PhotosPickerItem?
    @State var homeReferenceItem: PhotosPickerItem?
    @State var museSecondPhoto: PhotosPickerItem?
    @State var museShareOptions = false
    @State var importReferenceFile = false
    @State var loadingHomeReference = false
    @AppStorage("fadedai.studio.customStyles.v1") var customStylesData = Data()
    @State var customStyleName = ""
    @State var customStyleAddition = ""
    @State var builderMotif = ""
    @State var builderLight = ""
    @State var builderAngle = ""
    @State var baseImage: Data?
    @State var baseEditingPhoto: StudioEditingPhoto?
    @State var secondBaseImage: Data?
    @State var loadingSecondBase = false
    @State var referenceMask: StudioReferenceMask?
    @State var showReferenceMaskEditor = false
    @State var loadingBaseImage = false
    @State var batchImageURLs: [URL] = []
    @State var batchTurnID: UUID?
    @State var imageStepProgress: Double?
    @State var imageStepID: UUID?
    @State var enhanceModel: String?
    @State var stylePreviewCache: [String: UIImage] = [:]
    @State var upscaleProgress: Double?
    @State var imageCooling = false
    @State var imagePhase = StudioImagePhase.ready
    @State var currentImageResults: Set<URL> = []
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
         onBack: (() -> Void)? = nil, onPrivateUnlockChanged: @escaping ((() -> Bool)?) -> Void = { _ in }) {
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
                onPrivateUnlockChanged(newValue ? finishForNavigation : nil)
            }
            else if !imageOnly { regularStudioUnlocked = newValue }
        }
    }
    var studioEnabled: Bool { privateSession || imageOnly || enabled }
    var imageModel: String { privateSession ? sessionPreferences.imageModel : savedImageModel }
    var sessionExpired: Bool { privateDeadline.map { $0 <= .now } ?? false }

    var privateReferenceOptions: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                imagePromptFocused = false
                showReferenceMaskEditor = true
            } label: {
                LumiStudioTile(title: referenceMask == nil ? "Markér det, du vil ændre" : "Ret markeringen",
                               symbol: "paintbrush.pointed", picture: MuseTool.sketch.artwork, height: 84)
            }.buttonStyle(MusePress())
            if sessionPreferences.imageRoute != .pc || !sessionPreferences.pcImageModel.isFlux {
                Text("Hvor meget må billedet ændres?").font(.headline).padding(.top, 8)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: studioTypeSize.isAccessibilitySize ? 210 : 102))]) {
                    ForEach(StudioReferenceMode.allCases) { choice in
                        let art: MuseTool = choice == .preserve ? .photo : choice == .edit ? .watercolor : .pop
                        Button { sessionPreferences.referenceMode = choice } label: {
                            LumiStudioTile(title: choice.rawValue, symbol: "photo.on.rectangle",
                                           picture: art.artwork, height: 96, selected: sessionPreferences.referenceMode == choice)
                        }.buttonStyle(MusePress())
                    }
                }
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
        // The regular PC route cannot consume a reference. Keep new photos on device.
        if data != nil && !privateSession { studioImageRoute = .phone }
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

    private var studioScreenTitle: String {
        if usesMuseImageBoard { return "" }
        if ephemeralOnly { return imageOnly ? "Lumi · iPhone" : "Privat chat" }
        return sessionUnlocked ? studioPage.title : "Privat område"
    }

    private var studioNavigationSurface: some View {
        // Keep concrete view types shallow at presentation boundaries. Building the
        // full nested type here exhausted the Swift runtime stack on iPhone.
        AnyView(studioContent)
            .navigationBarBackButtonHidden(true)
            .background {
                if palette.theme == .faded && !privateSession && studioPage != .chat { StudioMuseBoard.background.ignoresSafeArea() }
                else { FadedBackground(variant: privateSession ? .privateChat : .studio) }
            }
            .navigationTitle(studioScreenTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
    }

    private var studioReloadFeedback: some View {
        studioNavigationSurface
            .overlay(alignment: .top) {
                if reloadNotice && sessionUnlocked {
                    Text("Lokal model genindlæst for at spare hukommelse")
                        .font(.callout).padding(12)
                            .foregroundStyle(palette.text)
                            .background(palette.card, in: RoundedRectangle(cornerRadius: 14))
                        .padding(.top, 8)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: StudioImageFiles.didDelete)) { event in
                guard let name = event.object as? String else { return }
                if !privateSession { turns.detachImage(named: name) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .localModelReloaded)) { _ in reloadNotice = true }
            .task(id: reloadNotice) {
                guard reloadNotice else { return }
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                reloadNotice = false
            }
    }

    private var studioHapticFeedback: some View {
        studioReloadFeedback
            .task(id: sessionUnlocked && task != nil && studioHaptics && studioPhase == .active) {
                guard sessionUnlocked, task != nil, studioHaptics, studioPhase == .active else { return }
                let feedback = UIImpactFeedbackGenerator(style: .soft)
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                    if LocalCompute.isRunning && !imageCooling { feedback.impactOccurred(intensity: 0.30) }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
    }

    private var studioChrome: some View {
        studioHapticFeedback
            .toolbar { studioToolbar }
    }

    @ToolbarContentBuilder
    private var studioToolbar: some ToolbarContent {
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
                            }.disabled(task != nil || privateArchiveBlocked)
                            Button("Indstillinger", systemImage: "slider.horizontal.3") { showStudioSettings = true }
                            if privateSession {
                                Divider()
                                Button("Ryd session", systemImage: "trash", role: .destructive) {
                                    panicDeletesDownloads = false
                                    confirmStudioPanic = true
                                }
                            }
                        }.disabled(task != nil)
                    }
                }
            } else if usesMuseImageBoard {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Galleri", systemImage: "photo.stack") { studioPage = .gallery }
                }
            } else if sessionUnlocked {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Indstillinger", systemImage: "slider.horizontal.3") { showStudioSettings = true }
                }
            }
        }
    }

    // Both the Home wheel and the studio's own back button must finish saving
    // before navigation removes this tab. The idle lock always takes precedence.
    private func finishForNavigation() -> Bool {
        if keepsPrivateSession && !privateArchiveBlocked && !savePrivateContinuation() { return false }
        stopStudioImageQueue()
        closeChatSession(save: false)
        return true
    }

    private func leaveStudio() {
        guard finishForNavigation() else { return }
        if let onBack { onBack() } else { dismiss() }
    }

    private var studioPresentations: some View {
        AnyView(studioChrome)
            .environment(\.mediaCardLoadingVisible, canShowStudio && !privateSession &&
                         imageViewer == nil && imageDetailsSheet == nil && studioShareSheet == nil &&
                         !showPrivateVideo && !showPromptEditor && !showModels && !showImageDownloads &&
                         !showReferenceMaskEditor && !showStudioSettings && !showBotBuilder)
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
            .fullScreenCover(item: $imageViewer, onDismiss: {
                if !privateSession { Task { await refreshPublicGallery() } }
            }) { item in
                if canShowStudio {
                    let files = filteredImageHistory.contains(item.url) ? filteredImageHistory : batchImageURLs
                    StudioImageViewer(files: files.contains(item.url) ? files : [item.url], selected: item.url,
                                      privateImages: privateSession ? privateImages : [:],
                                      library: history,
                                      metadata: privateSession ? transientDetails : galleryIndex.details)
                        .modifier(MediaCardZoom(source: privateSession ? nil : item.origin, namespace: imageZoom))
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
            .fileImporter(isPresented: $importReferenceFile, allowedContentTypes: [.image]) { result in
                if case .success(let url) = result { loadReferenceFile(url) }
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
                if keepsPrivateSession {
                    Button("Lås og luk", action: leaveStudio)
                } else {
                    Button("Forlad og ryd session", role: .destructive, action: leaveStudio)
                }
            } message: {
                Text(privateArchiveIssue ?? privateRetentionHint)
            }
            .confirmationDialog("Start en ny samtale?", isPresented: $confirmNewConversation, titleVisibility: .visible) {
                Button("Start ny samtale", role: .destructive) { newPrivateConversation() }
            } message: {
                Text(privateSession ? "Samtale, kladder, scene, note, billeder og en eventuel gemt kopi slettes. Downloadede modeller bevares."
                                    : "Samtalen med den valgte bot ryddes. De andre samtaler bevares.")
            }
            .sheet(isPresented: $showSessionNote) { sessionNoteSheet }
            .sheet(isPresented: $showRoleplayEditor) {
                if privateSession && !imageOnly && canShowStudio {
                    LumiSceneCardEditor(card: sessionScene ?? LumiSceneCard(), actionTitle: "Brug i chat", localOnly: true,
                                        onActivity: { resetIdleTimer() }) { card in
                        guard canShowStudio, task == nil else { return }
                        sessionScene = card
                        resetIdleTimer()
                    }
                    .simultaneousGesture(TapGesture().onEnded { _ in resetIdleTimer() })
                }
            }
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
            .confirmationDialog(!privateSession && panicDeletesDownloads ? "Slet studiets indhold og lokale modeller?" : "Ryd denne private session?",
                                isPresented: $confirmStudioPanic, titleVisibility: .visible) {
                Button(privateSession ? "Ryd og afslut session" : "Slet indhold og modeller", role: .destructive) {
                    clearStudioContent(includingModels: !privateSession && panicDeletesDownloads)
                }
            } message: {
                Text(!privateSession && panicDeletesDownloads ? "Studiets gemte samtaler og billeder slettes også uden for den private session. Downloadede tekst- og billedmodeller samt LoRA fjernes. Kopier i Fotos og Apples systemmodel bevares."
                                          : "Samtalen, scenen, noter og billeder fra sessionen forsvinder. Modeller på telefonen og kopier i Fotos bliver liggende.")
            }
    }

    private var studioUnlockLifecycle: some View {
        AnyView(studioPrivacyControls)
            .onAppear {
                if privateSession { onPrivateUnlockChanged(sessionUnlocked ? finishForNavigation : nil) }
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
    }

    private var studioPCSelectionLifecycle: some View {
        studioUnlockLifecycle
            .sheet(isPresented: $choosingPrivatePC) {
                if let pc = privateImagePC {
                    LumiPCChoices(api: pc, selected: privateTextPC?.id, isPrivate: true) { entry in
                        privateTextPC = entry
                    }
                }
            }
            .onChange(of: privateImagePC?.queueTargetID) { _, _ in
                choosingPrivatePC = false
                if privateTextPC != nil { stopPrivateChatReply(); privateTextPC = nil }
                if chatImageTurn != nil, activeImageRequest?.route == .pc {
                    cancelChatImage()
                    status = "PC-forbindelsen skiftede. Billedet blev ikke hentet."
                }
            }
    }

    private var studioPageLifecycle: some View {
        studioPCSelectionLifecycle
            .onChange(of: studioPage) { _, page in
                if page != .chat {
                    if privateSession || lumiQuickSpeech { stopStudioSpeech(); lumiQuickSpeech = false }
                    lumiReplyTiming = nil
                    promptFocused = false
                    dictation.stop()
                }
                if page != .images { imagePromptFocused = false }
                resetIdleTimer()
            }
            .onChange(of: showStudioSettings) { _, opened in
                if !opened {
                    studioPanel = nil
                    if isStudioReading(.preview) { stopStudioSpeech() }
                }
                resetIdleTimer()
            }
            .onChange(of: conversationSearch.presented) { _, visible in
                if visible { privateSearchJump = nil }
            }
    }

    private var studioSpeechLifecycle: some View {
        studioPageLifecycle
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
    }

    private var studioSessionLifecycle: some View {
        studioSpeechLifecycle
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

    private var privateDraftSaving: some View {
        AnyView(studioSessionLifecycle)
            .onChange(of: prompt) { _, _ in schedulePrivateSave() }
            .onChange(of: imagePrompt) { _, _ in schedulePrivateSave() }
            .onChange(of: negativeImagePrompt) { _, _ in schedulePrivateSave() }
            .onChange(of: sessionNote) { _, _ in schedulePrivateSave() }
            .onChange(of: sessionScene) { _, _ in schedulePrivateSave() }
            .onChange(of: history) { _, _ in schedulePrivateSave() }
            .task(id: privateSaveRevision) {
                guard keepsPrivateSession, loaded, sessionUnlocked else { return }
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                guard !Task.isCancelled, canShowStudio else { return }
                savePrivateContinuation()
            }
    }

    private var studioNavigation: some View {
        AnyView(privateDraftSaving)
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
                guard !conversationSearch.presented, !showStudioSettings, !showModels, !showImageDownloads, !showPrivateVideo, !showBotBuilder, !showPromptEditor, !showSessionNote, !showRoleplayEditor,
                      !showReferenceMaskEditor, !importPromptFile, !importChatText, !importLoRA, imageViewer == nil,
                      imageDetailsSheet == nil, studioShareSheet == nil else { return }
                stopStudioImageQueue()
                closeChatSession()
            }
    }

    @ViewBuilder private var studioContent: some View {
        if studioPhase != .active {
            FadedBackground(variant: privateSession ? .privateChat : .studio)
        } else if canShowStudio {
            VStack(spacing: 0) {
                if privateSession {
                    if studioPage != .chat || !promptFocused { privateStudioRail }
                    if let privateArchiveIssue, !imageOnly {
                        Label(privateArchiveIssue, systemImage: "exclamationmark.triangle")
                            .font(.callout).padding(10).fadedGlassSurface(radius: 16).padding(.horizontal)
                    }
                } else if !usesMuseImageBoard {
                    Group {
                        if studioTypeSize.isAccessibilitySize { studioPicker.pickerStyle(.menu) }
                        else { studioPicker.pickerStyle(.segmented) }
                    }
                    .frame(minHeight: 44)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                }
                if !privateSession || studioPage == .gallery { studioOperationStatus }
                if privateArchiveBlocked {
                    privateSessionFooter
                    Spacer()
                } else {
                    studioPageContent
                }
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
                                .foregroundStyle(selected ? palette.onIris : palette.text)
                                .background {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .fill(palette.isDark ? palette.cyan : palette.iris)
                                            .matchedGeometryEffect(id: "private-page", in: privateTabSelection)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(4)
                .fadedGlassSurface(radius: 17, tint: palette.iris.opacity(0.12), border: palette.border)
                .animation(reduceMotion || calmMotion ? nil : .easeInOut(duration: 0.21), value: studioPage)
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
                    Text(privateSession ? "Dit private rum" : "Lås studiet op").font(.largeTitle.bold())
                        .foregroundStyle(palette.text).accessibilityAddTraits(.isHeader)
                    Button { authenticate() } label: {
                        LumiStudioTile(title: authenticating ? "Låser op…" : "Lås op", symbol: "faceid",
                                       picture: MuseTool.lofi.artwork, subtitle: "Face ID, Touch ID eller kode", height: 170)
                    }.buttonStyle(MusePress()).disabled(authenticating || studioPhase != .active)
                    if privateSession {
                        Label(privateRetentionHint, systemImage: "lock.shield")
                            .font(.subheadline).foregroundStyle(palette.secondary)
                    }
                    if !status.isEmpty && !sessionUnlocked {
                        Text(status).font(.callout).foregroundStyle(palette.secondary)
                    }
                }
                .padding(24).frame(maxWidth: 440)
                .background { ChatGlassSurface(radius: 32, colors: [palette.cyan, palette.purple]) }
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
