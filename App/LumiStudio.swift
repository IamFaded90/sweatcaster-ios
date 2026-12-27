import Foundation
import AVKit
import AVFAudio
import PhotosUI
import SwiftUI
import UIKit
/// Lumi's PC studio also links to the existing private on-device chat and image sessions.
@MainActor struct LumiStudio: View {
    enum SceneSheet: String, Identifiable {
        case library, new, edit, saveAs
        var id: String { rawValue }
    }
    let api: LiveAPI?
    let videoOnly: Bool
    let onVideoActivity: () -> Void
    @Environment(\.dismiss) var dismiss
    @Environment(\.fadedPalette) var palette
    @Environment(\.dynamicTypeSize) var lumiTextSize
    @Environment(\.verticalSizeClass) private var studioHeight
    @AppStorage(AppStorageKeys.lumiPendingVideoJob) private var savedVideoJobID = ""
    @State private var privateVideoJobID = ""
    @State var mode = 0
    @State var draft = ""
    @FocusState var composerFocused: Bool
    @State var imageDraft = ""
    @State var useImageTaste = true
    @State var videoDraft = ""
    @AppStorage("lumi.videoEngine") private var videoEngine = "fast"
    @State var language = "da-DK"
    @AppStorage(AppStorageKeys.lumiReplyLanguage) private var defaultReplyLanguage = "da-DK"
    @State var dictation = ChatDictation()
    @StateObject var speech = SpeechBox()
    @StateObject var christel = ChristelPlayer()
    @State var showVoicePicker = false
    @State var voiceLanguage = "da-DK"
    @AppStorage(PhoneModels.agentVoiceKey(VillageBot.lumiID)) var voiceOverride = ""
    @State var showEverydayTools = false
    @State var lumiPCVoiceReady = false
    @Environment(\.scenePhase) var phase
    @State var messages: [LumiSceneMessage] = []
    @State var sceneCard: LumiSceneCard?
    @State var openedSceneExpiry: Date?
    @State var sceneRevision = UUID()
    @State var initiative: LumiInitiative = .together
    @State var portraits = LumiPortraitInitiative()
    @State var scenes: [LumiSavedScene] = []
    @State var saveSceneTemporarily = false
    @State var libraryNotice: String?
    @State var sceneSheet: SceneSheet?
    @State var nextSceneSheet: SceneSheet?
    @State var pendingScene: LumiSavedScene?
    @State var confirmSceneSwitch = false
    @State var picture: Data?
    @State var pictureFile: URL?
    @State var pictureReference: Data?
    // Plan 11 Runde 04 (B): prompt/model for det viste mode 1-billede, så
    // "Gem i galleri" kan skrive ægte sidecar-metadata, og et mærke for at
    // dette billede allerede er gemt, så der ikke laves dubletter ved
    // gentagne tryk.
    @State var picturePrompt = ""
    @State var pictureModelTitle = ""
    @State var pictureSavedToGallery = false
    @State var sceneMedia = LumiSceneMedia()
    @State var attachedPhoto: Data?
    @State var secondChatPhoto: Data?
    @State var loadingSecondChat = false
    @State var loadingChatPhoto = false
    @State var chatImagePending = false
    @State var referenceSelection: PhotosPickerItem?
    @State var imageReference: Data?
    @State var secondImageReference: Data?
    @State var loadingSecondImage = false
    @State var loadingReference = false
    @State private var videoReferenceSelection: PhotosPickerItem?
    @State var videoReference: Data?
    @State var loadingVideoReference = false
    @State private var videoInputToPrepare: Data?
    @State var pcImageModel = StudioPCImageModel.realvis
    @State var pcImageCatalog = StudioPCImageCatalog.checking
    @State private var pcImageRefresh = 0
    @State private var showPhoneImageStudio = false
    @State private var showPhoneVideoStudio = false
    @State private var showPhoneChat = false
    @State var videoPlayer: AVPlayer?
    @State var videoFile: URL?
    @State var videoResultID: UUID?
    @State var videoChain: [LumiVideoClip] = []
    @State var savedStoryboard: [LumiVideoClip] = []
    @State var pcStoryboard: [LumiStoryRecord] = []
    @State var pcStoryTarget: String?
    @State var pcStoryDeletion: LumiStoryRecord?
    @State var storyboardPreview: LumiVideoClip?
    @State var continueDraft = ""
    @State var confirmVideoRemoval = false
    @State var scratchID = UUID()
    @State var studioRevision = UUID()
    @State var busy = false
    @State private var choosingLumiPC = false
    @AppStorage(PhoneModels.agentPCModelKey(VillageBot.lumiID)) private var lumiPCChoice = ""
    @State var notice: String?
    @State private var chatReadState = ChatFollowState()
    @State private var showConversationDetails = false
    init(api: LiveAPI?, videoOnly: Bool = false, initialVideoReference: Data? = nil, initialVideoPrompt: String = "",
         onVideoActivity: @escaping () -> Void = {}) {
        self.api = api
        self.videoOnly = videoOnly
        self.onVideoActivity = onVideoActivity
        _mode = State(initialValue: videoOnly || !initialVideoPrompt.isEmpty ? 2 : 0)
        _videoDraft = State(initialValue: initialVideoPrompt)
        _videoInputToPrepare = State(initialValue: initialVideoReference)
    }
    var canReceivePortrait: Bool {
        !videoOnly && mode == 0 && phase == .active && sceneSheet == nil && !confirmSceneSwitch
            && !showEverydayTools && !showVoicePicker && !showPhoneImageStudio && !showPhoneChat
    }

    var pendingVideoJobID: String {
        get { videoOnly ? privateVideoJobID : savedVideoJobID }
        nonmutating set {
            if videoOnly { privateVideoJobID = newValue }
            else { savedVideoJobID = newValue }
        }
    }

    var body: some View {
        NavigationStack { lifecycleContent }
            .sheet(isPresented: $choosingLumiPC) {
                if let api {
                    LumiPCChoices(api: api, selected: lumiPCChoice, isPrivate: false) { entry in
                        lumiPCChoice = entry?.id ?? ""
                    }
                }
            }
            .tint(palette.cyan)
    }

    private var compactModes: Bool {
        studioHeight == .compact || lumiTextSize.isAccessibilitySize || composerFocused
    }

    @ViewBuilder private var modeControls: some View {
        if compactModes {
            Picker("Vælg funktion", selection: $mode) {
                Text("Samtale").tag(0)
                Text("Billeder").tag(1)
                Text("Video").tag(2)
            }
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        } else {
            HStack(spacing: 8) {
                modeTile(0, "Samtale", "bubble.left.and.bubble.right", .lofi)
                modeTile(1, "Billeder", "photo", .watercolor)
                modeTile(2, "Video", "film", .camera)
            }
        }
    }

    private func modeTile(_ index: Int, _ title: String, _ symbol: String, _ art: MuseTool) -> some View {
        Button { mode = index } label: {
            LumiStudioTile(title: title, symbol: symbol, picture: art.artwork, height: 82, selected: mode == index)
        }.buttonStyle(MusePress())
    }

    private var studioLayout: some View {
        VStack(spacing: 12) {
            if !videoOnly { modeControls }

            ScrollViewReader { scroll in
                ScrollView {
                    studioContent
                }
                .scrollDismissesKeyboard(.interactively)
                .onScrollPhaseChange { _, phase in
                    if videoOnly && phase == .interacting { onVideoActivity() }
                }
                .onChange(of: messages.count) { oldCount, newCount in
                    guard mode == 0 else { return }
                    let added = messages.suffix(max(0, newCount - oldCount))
                    if added.contains(where: { $0.role == .user }) {
                        chatReadState.jumpToLatest(); showConversationDetails = false
                    } else { chatReadState.receivedContent() }
                    if chatReadState.followsLatest { scroll.scrollTo("latest-lumi-message", anchor: .bottom) }
                }
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentSize.height - geometry.visibleRect.maxY < 90
                } action: { _, near in if mode == 0 { chatReadState.measure(nearBottom: near) } }
                .onScrollPhaseChange { _, phase in
                    if mode == 0 { chatReadState.interaction(phase == .tracking || phase == .interacting || phase == .decelerating) }
                }
                .overlay(alignment: .bottom) {
                    if mode == 0, !chatReadState.followsLatest {
                        Button(chatReadState.hasUnread ? "Nyt svar" : "Seneste besked", systemImage: "arrow.down") {
                            chatReadState.jumpToLatest(); scroll.scrollTo("latest-lumi-message", anchor: .bottom)
                        }.buttonStyle(.borderedProminent).tint(palette.iris).foregroundStyle(palette.onIris).clipShape(Capsule()).padding(12)
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { promptComposer }
            }
        }
    }

    private var navigationContent: some View {
        studioLayout
            .padding(16)
            .background { FadedBackground(variant: videoOnly ? .privateChat : .studio) }
            .foregroundStyle(palette.text)
            .navigationTitle(videoOnly ? "Privat video" : "Lumi")
            .navigationBarTitleDisplayMode(.inline)
            .privacySensitive()
            .simultaneousGesture(TapGesture().onEnded { onVideoActivity() },
                                 including: videoOnly ? .all : .subviews)
            .onChange(of: videoDraft) {
                if videoOnly { onVideoActivity() }
            }
            .onChange(of: videoReferenceSelection) {
                if videoOnly { onVideoActivity() }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Luk") { dismiss() }
                }
                if mode == 0 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Lumis PC-model", systemImage: "cpu") { choosingLumiPC = true }
                            .disabled(api == nil || busy || dictation.active)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Hverdagsværktøjer", systemImage: "wrench.and.screwdriver") {
                            composerFocused = false
                            showEverydayTools = true
                        }
                        .disabled(busy || dictation.active)
                    }
                }
            }
    }

    private var presentedContent: some View {
        navigationContent
            .sheet(isPresented: $showEverydayTools) {
                NavigationStack {
                    EverydayToolsView(draftTitle: "Brug i chat") { text in
                        guard !busy, !dictation.active,
                              let updated = EverydayDraft.appending(text, to: draft, limit: 4_000) else { return false }
                        draft = updated
                        showEverydayTools = false
                        return true
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Luk") { showEverydayTools = false } }
                    }
                }
            }
            .sheet(isPresented: $showPhoneImageStudio) {
                OfflineStudio(api: nil, sessionUnlocked: .constant(false), initialPage: .images,
                              initialBotID: VillageBot.lumiID, ephemeralOnly: true, imageOnly: true)
            }
            .sheet(isPresented: $showPhoneChat) {
                OfflineStudio(api: nil, sessionUnlocked: .constant(false), initialPage: .chat,
                              initialBotID: VillageBot.lumiID, ephemeralOnly: true)
            }
            .sheet(item: $sceneSheet, onDismiss: finishSceneSheet, content: sceneSheetContent)
            .alert("Skift scene?", isPresented: $confirmSceneSwitch) {
                Button("Skift uden at gemme", role: .destructive) {
                    if let pendingScene { openScene(pendingScene) }
                }
                Button("Bliv her", role: .cancel) { pendingScene = nil }
            } message: {
                Text("Du har nye beskeder eller ændringer i denne scene. Du kan blive her og gemme dem først.")
            }
    }

    private var taskContent: some View {
        let voiceRefreshID: String = "\(api?.queueTargetID ?? ""):\(phase == .active)"
        let imageRefreshID: String = "\(api?.queueTargetID ?? ""):\(pcImageRefresh)"
        return presentedContent
            .sheet(item: $storyboardPreview) { clip in
                NavigationStack {
                    VideoPlayer(player: AVPlayer(url: clip.file))
                        .navigationTitle("Klip")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Luk") { storyboardPreview = nil }
                            }
                        }
                }
            }
            .task(id: voiceRefreshID) {
                if !videoOnly && phase == .active {
                    let voices = try? await api?.agentPCVoices(for: VillageBot.lumiID)
                    if !Task.isCancelled { lumiPCVoiceReady = voices?.contains(.roestLumi) == true }
                }
            }
            .task {
                if !videoOnly {
                    if sceneCard == nil { language = defaultReplyLanguage }
                    loadScenes()
                }
                if let source = videoInputToPrepare {
                    videoInputToPrepare = nil
                    applyVideoReference(source)
                }
                await resumeVideoIfNeeded()
            }
            .task(id: nextSceneExpiry) { await waitForSceneExpiry() }
            .task(id: imageRefreshID) {
                guard !videoOnly, let api else { return }
                pcImageCatalog = .checking
                let catalog = await StudioPCImageCatalog.inspect(api)
                if !Task.isCancelled { pcImageCatalog = catalog }
            }
            .onChange(of: defaultReplyLanguage) { _, preference in
                if sceneCard == nil { language = preference }
            }
            .sheet(isPresented: $showVoicePicker) {
                AgentVoicePicker(botID: VillageBot.lumiID, name: "Lumi", inheritedVoice: inheritedVoice, rate: 1,
                                 api: api, selection: $voiceOverride, language: $voiceLanguage)
            }
    }

    private var lifecycleContent: some View {
        taskContent
            .onChange(of: mode) {
                portraits.endSession()
                composerFocused = false
                stopAudio()
            }
            .onChange(of: canReceivePortrait) { if !canReceivePortrait { portraits.interrupt() } }
            .onChange(of: api?.queueTargetID) { portraits.endSession() }
            .onChange(of: phase) {
                if phase == .active {
                    if !videoOnly { loadScenes() }
                }
                else {
                    if phase == .background { portraits.setEnabled(false) } else { portraits.interrupt() }
                    stopAudio(cancelDictation: phase == .background)
                }
            }
            .onDisappear { discardStudioSession() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                if !videoOnly { loadScenes() }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in stopAudio() }
    }

    var studioContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if mode == 0 {
                phoneChatEntry
                DisclosureGroup("Lumi, stemme og samtale", isExpanded: $showConversationDetails) {
                    VStack(alignment: .leading, spacing: 14) {
                        AgentSpeakingStage(bot: .lumi(), listening: dictation.active, thinking: busy, api: api)
                        sceneControls
                        voiceControls
                    }.padding(.top, 12)
                }.padding(16).fadedGlassSurface(radius: 22)
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(messages) { item in messageCard(item) }
                }
                Color.clear.frame(height: 1).id("latest-lumi-message")
            } else if mode == 1 {
                lumiImageControls
                if let picture, let image = UIImage(data: picture) {
                    Image(uiImage: image).resizable().scaledToFit()
                        .clipShape(.rect(cornerRadius: 16))
                        .accessibilityLabel("Billede lavet af Lumi")
                    if let pictureFile, let comparison = StudioImageComparisonSource(result: pictureFile, bytes: pictureReference) {
                        StudioImageComparison(source: comparison, result: image).id(pictureFile)
                    }
                }
                if let pictureFile {
                    ShareLink(item: pictureFile) {
                        Label("Gem eller del billede", systemImage: "square.and.arrow.up")
                            .frame(minHeight: 44)
                    }
                    // Plan 11 Runde 04 (B): bevidst "Gem i galleri" — billedet
                    // kopieres til StudioImages-biblioteket med metadata og
                    // bliver i galleriet, til det slettes der. Scratch-kopien
                    // her slettes stadig ved sessionsluk som hidtil.
                    Button(pictureSavedToGallery ? "Gemt i galleri" : "Gem i galleri",
                           systemImage: "photo.on.rectangle.angled") { saveLumiPictureToGallery() }
                        .frame(minHeight: 44)
                        .disabled(busy || pictureSavedToGallery)
                    Text("Billedet ligger i en midlertidig mappe og slettes, når Lumi lukkes — medmindre du gemmer det i galleriet her. En gemt kopi bliver i galleriet, til du sletter den der.")
                        .font(.caption).foregroundStyle(palette.secondary)
                    Button("Slet billede på iPhone", systemImage: "trash", role: .destructive) { deletePreview(isVideo: false) }
                        .frame(minHeight: 44)
                        .disabled(busy)
                }
            } else {
                videoEngineControls
                    .onAppear { if !videoOnly { savedStoryboard = LumiVideoLibrary.clips() } }
                VideoPromptTranslator(text: $videoDraft).disabled(busy)
                if !videoOnly {
                    if api != nil { pcStoryControls }
                    if !videoChain.isEmpty {
                        Button("Gem storyboard på iPhone", systemImage: "square.and.arrow.down") {
                            saveStoryboard()
                        }.disabled(busy || videoChain.allSatisfy { clip in savedStoryboard.contains { $0.id == clip.id } })
                        FadedDetailText("Gemmer klip og beskrivelser i Videostudiet. Slet gemte kopier i biblioteket.")
                    }
                    if !savedStoryboard.isEmpty {
                        storyboardStrip(savedStoryboard, saved: true)
                    }
                }
                if !videoOnly, let api, videoReference == nil, videoInputToPrepare == nil,
                   !loadingVideoReference, pendingVideoJobID.isEmpty {
                    // The private iPhone editor shares videoDraft. Start this separate PC editor empty.
                    PCMediaProfiles(kind: .video, api: api,
                                    scope: PCBotToolScope(owner: VillageBot.lumiID, target: api.queueTargetID),
                                    initialPrompt: "")
                        .disabled(busy)
                }
                Button { showPhoneVideoStudio = true } label: {
                    LumiStudioTile(title: "Lav AI-video på iPhone", symbol: "iphone",
                                   picture: MuseTool.camera.artwork, subtitle: "Uden PC", height: 94)
                }
                    .buttonStyle(MusePress())
                    .frame(minHeight: 44)
                    .sheet(isPresented: $showPhoneVideoStudio) {
                        NavigationStack {
                            ScrollView { PhoneVideoPanel(prompt: $videoDraft, privateSession: true).padding(20) }
                                .background { FadedBackground(variant: .privateChat) }
                                .navigationTitle("Video på iPhone").navigationBarTitleDisplayMode(.inline)
                                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { showPhoneVideoStudio = false } } }
                        }
                    }
                videoReferenceControls
                if let videoPlayer, let videoFile {
                    StudioFittedVideo(player: videoPlayer).id(ObjectIdentifier(videoPlayer))
                        .clipShape(.rect(cornerRadius: FadedRadius.media))
                    StudioFrameTimeline(file: videoFile, player: videoPlayer).id(videoFile)
                    ShareLink(item: videoFile) {
                        Label("Del video", systemImage: "square.and.arrow.up")
                            .frame(minHeight: 44)
                    }
                    Button("Slet midlertidig kopi", systemImage: "trash", role: .destructive) { deletePreview(isVideo: true) }
                        .frame(minHeight: 44)
                        .disabled(busy)
                }
                if videoChain.count >= 2 {
                    storyboardStrip(videoChain, saved: false)
                }
                if videoResultID != nil {
                    Button("Slet video fra PC og iPhone", systemImage: "trash", role: .destructive) {
                        confirmVideoRemoval = true
                    }
                    .frame(minHeight: 44)
                    .disabled(busy || api == nil)
                    .confirmationDialog("Slet videoen?", isPresented: $confirmVideoRemoval) {
                        Button("Slet video", role: .destructive, action: deleteVideoResult)
                    } message: {
                        Text("Det genererede resultat slettes. Kopier i biblioteket og eksporterede filer bliver liggende.")
                    }
                }
                if videoResultID != nil {
                    videoContinueSection
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var videoEngineControls: some View {
        let layout = lumiTextSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 8) {
            Label("Videomotor på PC", systemImage: "desktopcomputer")
                .font(.headline).accessibilityAddTraits(.isHeader)
            layout {
                Button { videoEngine = "fast" } label: {
                    LumiStudioTile(title: "Hurtig", symbol: "bolt", picture: MuseTool.pop.artwork,
                                   subtitle: "LTX 0.9.8", selected: videoEngine != "quality")
                }
                Button { videoEngine = "quality" } label: {
                    LumiStudioTile(title: "Flere detaljer", symbol: "sparkles", picture: MuseTool.dawn.artwork,
                                   subtitle: "Wan 2.2 5B", selected: videoEngine == "quality")
                }.accessibilityHint("Tager længere tid")
            }.buttonStyle(MusePress()).disabled(busy)
        }
    }

    private func storyboardStrip(_ clips: [LumiVideoClip], saved: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(saved ? "Mit storyboard" : "Denne session", systemImage: "film.stack")
                .font(.headline).accessibilityAddTraits(.isHeader)
            FadedDetailText(saved ? "Tryk for at se et gemt klip." : "Midlertidige klip slettes ved lukning.")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(Array(clips.enumerated()), id: \.element.id) { index, clip in
                        let isLatest = index == clips.count - 1
                        VStack(alignment: .leading, spacing: 4) {
                            Button {
                                videoPlayer?.pause()
                                storyboardPreview = clip
                            } label: {
                                LumiVideoClipThumbnail(file: clip.file)
                                .frame(width: 112, height: 84)
                                .clipShape(.rect(cornerRadius: 10))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10)
                                        .strokeBorder(isLatest ? palette.cyan : palette.border,
                                                      lineWidth: isLatest ? 2 : 1)
                                }
                            }
                            .buttonStyle(MusePress())
                            .accessibilityLabel("Afspil klip \(index + 1)")
                            Text(clip.prompt.isEmpty ? "Video" : clip.prompt)
                                .font(.caption).lineLimit(2)
                                .frame(width: 112, alignment: .leading)
                            if isLatest {
                                Text("Nyeste").font(.caption2.weight(.semibold)).foregroundStyle(palette.cyan)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Klip \(index + 1)\(isLatest ? ", nyeste" : ""): \(clip.prompt.isEmpty ? "Video" : clip.prompt)")
                    }
                }
            }
        }
    }

    private var videoContinueSection: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("Forlæng videoen", systemImage: "arrow.right.circle")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                FadedDetailText(videoOnly ? "Din private video kan forlænges i op til fem minutter." : "Fortsæt fra sidste billede, mens klippet er på PC’en.")
                VideoPromptTranslator(text: $continueDraft).disabled(busy)
                TextField("Beskriv fortsættelsen", text: $continueDraft, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                    .frame(minHeight: 44)
                Button("Forlæng videoen", systemImage: "film") { continueVideo() }
                    .frame(minHeight: 44)
                    .disabled(busy || api == nil
                              || !isValidPrompt(continueDraft.trimmingCharacters(in: .whitespacesAndNewlines), for: 2))
            }
        }
    }

    private var phoneChatEntry: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(api == nil ? "PC er ikke valgt" : "PC er valgt", systemImage: "desktopcomputer")
                    .font(.caption.weight(.semibold)).foregroundStyle(palette.secondary)
                Spacer()
                Text("Lumi").font(.headline)
            }
            Button {
                composerFocused = false
                portraits.interrupt()
                stopAudio()
                showPhoneChat = true
            } label: {
                LumiStudioTile(title: "Åbn lokal chat på iPhone", symbol: "iphone", picture: MuseTool.garden.artwork,
                               subtitle: DolphinPhoneRuntime.isInstalled
                               ? "Dolphin er klar · uden PC" : "Hent Dolphin én gang for at chatte uden PC.", height: 98)
            }
            .buttonStyle(MusePress())
            .disabled(busy)
        }
    }

    var promptComposer: some View {
        let currentDraft = promptDraft(for: mode)
        let placeholder = mode == 0 ? "Skriv til Lumi" : mode == 1 ? "Beskriv dit billede" : "Beskriv din video"
        let action = mode == 0 ? "Send" : mode == 1 ? "Lav billede" : "Lav video"
        let icon = mode == 0 ? "arrow.up" : mode == 1 ? "photo" : "film"
        return VStack(alignment: .leading, spacing: 6) {
            if let notice {
                Text(notice).font(.footnote).foregroundStyle(palette.coralText)
                    .accessibilityAddTraits(.updatesFrequently)
            } else if api == nil {
                FadedDetailText(mode == 0 ? "Åbn lokal chat på iPhone, eller forbind din PC."
                    : mode == 1 ? "Forbind PC’en, eller vælg Lav billeder på iPhone." : "Vælg Lav AI-video på iPhone, eller forbind din PC.")
            }
            if busy {
                FadedThinkingIndicator(title: chatImagePending ? "Lumi laver billedet på PC’en…"
                                        : mode == 0 ? "Lumi svarer på PC’en…" : "Arbejder på PC’en…")
            }
            if mode == 0 && !busy {
                ChatPhotoPicker(photo: $attachedPhoto, loading: $loadingChatPhoto, onError: { notice = $0 })
                    .id(sceneRevision)
                    .onChange(of: attachedPhoto == nil) { _, empty in
                        if empty { secondChatPhoto = nil; loadingSecondChat = false }
                    }
                if attachedPhoto != nil {
                    if secondChatPhoto != nil || pcImageCatalog.pairModel(preferred: pcImageModel) != nil {
                        ChatPhotoPicker(photo: $secondChatPhoto, loading: $loadingSecondChat, onError: { notice = $0 },
                                        addTitle: "Tilføj foto 2 til FLUX på PC", replaceTitle: "Skift foto 2")
                    }
                    FadedDetailText(secondChatPhoto == nil ? "Spørg om fotoet, eller skriv fx »Gør baggrunden blå«. Din PC behandler det."
                                    : "Beskriv det fælles billede. Send bruger begge fotos på din parrede PC.")
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(placeholder, text: currentDraft, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(12)
                    .frame(minHeight: 44)
                    .textFieldStyle(.plain)
                    .focused($composerFocused)
                Button(action, systemImage: icon) { send() }
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
                    .buttonStyle(FadedButtonStyle(kind: .primary))
                    .disabled(sendDisabled)
            }
        }
        .padding(14)
        .background { ChatGlassSurface(radius: 22, colors: [palette.cyan, palette.iris]) }
        .fadedWorkingBeam(active: busy, pc: true)
        .padding(.vertical, 6)
    }

    private var sendDisabled: Bool {
        let text = promptDraft(for: mode).wrappedValue
        return busy || (mode == 1 && (loadingReference || loadingSecondImage || !pcImageCatalog.allows(pcImageModel))) ||
            (mode == 2 && loadingVideoReference) || dictation.active || api == nil ||
            (mode == 0 && (loadingChatPhoto || loadingSecondChat ||
                (secondChatPhoto != nil && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))) ||
            (mode == 0 && attachedPhoto != nil
                ? text.count > 1_200
                : !isValidPrompt(text.trimmingCharacters(in: .whitespacesAndNewlines), for: mode))
    }

    private var lumiImageControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let api {
                StudioPCImageModelPicker(selection: $pcImageModel, catalog: pcImageCatalog) {
                    pcImageRefresh += 1
                }
                .disabled(busy)
                if !videoOnly, imageReference == nil, secondImageReference == nil, !loadingReference, !loadingSecondImage {
                    PCMediaProfiles(kind: .image, api: api,
                                    scope: PCBotToolScope(owner: VillageBot.lumiID, target: api.queueTargetID),
                                    initialPrompt: imageDraft)
                        .disabled(busy)
                }
                PCImageEngineStatusRow(api: api, refreshCount: pcImageRefresh)
                if let blocker = pcImageCatalog.blocker(for: pcImageModel) {
                    FadedDetailText(blocker)
                }
                referencePicker
                    .onChange(of: imageReference == nil) { _, empty in
                        if empty { secondImageReference = nil; loadingSecondImage = false }
                    }
                if imageReference != nil && (pcImageModel.isFlux || secondImageReference != nil) {
                    ChatPhotoPicker(photo: $secondImageReference, loading: $loadingSecondImage, onError: { notice = $0 },
                                    addTitle: "Tilføj foto 2", replaceTitle: "Skift foto 2")
                }
                if let style = AgentImageTasteStyle.selected(for: VillageBot.lumiID) {
                    Toggle("Brug min billedstil · " + style.title, isOn: $useImageTaste).disabled(busy)
                }
            }
            Button {
                composerFocused = false
                showPhoneImageStudio = true
            } label: {
                LumiStudioTile(title: "Lav billeder på iPhone", symbol: "iphone",
                               picture: MuseTool.sketch.artwork, subtitle: "Uden PC", height: 94)
            }
            .buttonStyle(MusePress())
            .disabled(busy)
        }
    }

    func messageCard(_ message: LumiSceneMessage) -> some View {
        AgentChatBubble(user: message.role == .user,
                        title: message.role == .user ? "Dig" : "Lumi · PC", pc: true) {
            if let photo = sceneMedia.sentPhotos[message.id] { ChatPhotoPreview(data: photo) }
            ChatTranscriptView(reply: message.text)
            if let file = sceneMedia.pictures[message.id], let image = UIImage(contentsOfFile: file.path) {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(.rect(cornerRadius: 16)).accessibilityLabel("Billede lavet af Lumi")
                ShareLink(item: file) {
                    Label("Gem eller del billede", systemImage: "square.and.arrow.up").frame(minHeight: 44)
                }
                Button("Slet billede", systemImage: "trash", role: .destructive) { deleteChatPicture(message.id) }
                    .frame(minHeight: 44).disabled(busy)
            } else if message.role == .assistant {
                replyAudio(message.text, language: message.language)
            }
        }
    }

    private var videoReferenceControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            FadedDetailText("Ca. 8 sekunders video på PC. Vælg evt. et billede, og beskriv bevægelsen. Det kan tage flere minutter.")
            mediaReferencePicker(selection: $videoReferenceSelection, reference: $videoReference,
                                 loading: $loadingVideoReference, forVideo: true)
            if let picture, videoReference == nil {
                Button {
                    videoReferenceSelection = nil
                    applyVideoReference(picture)
                } label: {
                    LumiStudioTile(title: "Brug Lumis seneste billede", symbol: "photo.badge.plus",
                                   picture: MuseTool.photo.artwork, height: 96)
                }.buttonStyle(MusePress()).disabled(busy)
            }
        }
    }

    private func applyVideoReference(_ source: Data) {
        guard let data = StudioPhotoInput.downsample(source), (1...1_000_000).contains(data.count) else {
            notice = "Billedet til video kunne ikke åbnes."
            return
        }
        videoReference = data
    }

    var referencePicker: some View {
        mediaReferencePicker(selection: $referenceSelection, reference: $imageReference,
                             loading: $loadingReference, forVideo: false)
    }

    private func mediaReferencePicker(selection: Binding<PhotosPickerItem?>, reference: Binding<Data?>,
                                      loading: Binding<Bool>, forVideo: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                if let data = reference.wrappedValue, let preview = UIImage(data: data) {
                    Image(uiImage: preview).resizable().scaledToFill()
                        .frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 8))
                        .accessibilityLabel("Valgt referencebillede")
                }
                PhotosPicker(selection: selection, matching: .images) {
                    Label(reference.wrappedValue == nil ? "Tilføj referencebillede" : "Skift referencebillede",
                          systemImage: "photo.badge.plus").frame(minHeight: 44)
                }
                .disabled(busy)
                if loading.wrappedValue { ProgressView() }
                if reference.wrappedValue != nil || loading.wrappedValue {
                    Button("Fjern referencebillede", systemImage: "xmark") {
                        selection.wrappedValue = nil
                        reference.wrappedValue = nil
                    }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44).disabled(busy)
                }
            }
            if reference.wrappedValue != nil {
                Text(forVideo ? "Referencebilledet sendes til din parrede PC, når du trykker Lav video."
                      : "Referencebilledet sendes til din parrede PC, når du trykker Lav billede.")
                    .font(.caption).foregroundStyle(palette.secondary)
            }
        }
        .task(id: selection.wrappedValue) {
            guard let item = selection.wrappedValue else { loading.wrappedValue = false; return }
            reference.wrappedValue = nil
            loading.wrappedValue = true
            defer { if selection.wrappedValue == item { loading.wrappedValue = false } }
            do {
                guard let input = try await item.loadTransferable(type: StudioPhotoInput.self),
                      (1...1_000_000).contains(input.data.count) else { throw APIError.input }
                try Task.checkCancellation()
                if selection.wrappedValue == item { reference.wrappedValue = input.data }
            } catch {
                if !Task.isCancelled && selection.wrappedValue == item {
                    notice = "Referencebilledet kunne ikke åbnes."
                }
            }
        }
    }

}

/// Live thumbnail for one clip in the session chain, generated from the
/// local file with AVAssetImageGenerator (same pattern as StudioFrameTimeline).
/// Nothing is cached or persisted.
struct LumiVideoClipThumbnail: View {
    let file: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.clear
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            }
        }
        .task(id: file) { await loadThumbnail() }
        .accessibilityHidden(true)
    }

    private func loadThumbnail() async {
        guard file.isFileURL else { return }
        let asset = AVURLAsset(url: file)
        guard let length = try? await asset.load(.duration),
              length.seconds.isFinite, length.seconds > 0, !Task.isCancelled else { return }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 224, height: 168)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
        let time = CMTime(seconds: length.seconds * 0.1, preferredTimescale: 600)
        if let shot = try? await generator.image(at: time), !Task.isCancelled {
            image = UIImage(cgImage: shot.image)
        }
    }
}
