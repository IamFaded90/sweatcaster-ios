import SwiftUI
import UIKit

extension AgentPhoneChat {
    var routeChip: some View {
        Menu {
            if keepHistory {
                routeOption(.auto)
                routeOption(.phone)
                routeOption(.pc)
                if !cloudModels.isEmpty || routePreference == .cloud { routeOption(.cloud) }
                if routePreference == .pc && !usePhoneOnce {
                    Button("Brug iPhone denne gang", systemImage: "iphone") { choosePhoneOnce() }
                        .disabled(!canUsePhoneOnce)
                } else if usePhoneOnce {
                    Button("Annuller midlertidigt valg", systemImage: "xmark.circle") { usePhoneOnce = false }
                }
                if api != nil && (needsPhoneAlternative || (routePreference == .auto && pcConnectionFailed)) {
                    Button("Tjek PC igen", systemImage: "arrow.clockwise") { pcRouteReload += 1 }
                        .disabled(checkingPCModels)
                }
            }
            Button("Modeller og forbindelser", systemImage: "slider.horizontal.3") {
                composerFocused = false
                showRouteSettings = true
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: source.icon)
                Text(routeChipTitle).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .padding(.horizontal, 12)
            .foregroundStyle(palette.text)
            .fadedGlassSurface(radius: FadedRadius.card, interactive: true)
        }
        .accessibilityLabel("Vælg hvor \(bot.name) svarer")
        .accessibilityValue(routeChipTitle)
        .disabled(running != nil)
    }

    private var routeChipTitle: String {
        if usePhoneOnce { return "iPhone denne besked" }
        if handsFreeOffline { return "iPhone · offline samtale" }
        let destination: String
        switch source {
        case .pc: destination = checkingPCModels ? "PC · tjekker" : canUsePCForMessage ? "PC · klar" : "PC · utilgængelig"
        case .phone:
            destination = attachedPhoto != nil || chosenModelReady ? (web ? "iPhone · med netsøgning" : "iPhone · lokalt") : "iPhone · vælg model"
        case .composio: destination = chosenModelReady ? "AI på nettet" : "AI på nettet · utilgængelig"
        }
        return routePreference == .auto ? "Auto · " + destination : destination
    }

    private func routeOption(_ route: RoutePreference) -> some View {
        Button {
            if handsFree { stopVoice() }
            choseChatRoute = true
            rememberedSource = route.rawValue
            usePhoneOnce = false
            notice = nil
        } label: {
            if route == routePreference { Label(route.title, systemImage: "checkmark") }
            else { Text(route.title) }
        }
    }

    private func choosePhoneOnce() {
        if handsFree { stopVoice() }
        usePhoneOnce = true
        notice = nil
    }

    var routeSettings: some View {
        NavigationStack {
            ScrollView { modelCard.padding(FadedSpacing.edge) }
                .background { FadedBackground() }
                .navigationTitle("Modeller og forbindelser")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Luk") { showRouteSettings = false } }
        }
        .sheet(isPresented: $showModels, onDismiss: {
            loadModels(preferSetting: preferredModel != modelBeforeSettings)
        }) { PhoneModelsView() }
    }

    var modelCard: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 8) {
                if routePreference == .auto {
                    FadedDetailText("Auto bruger PC’en, når den valgte model er klar, og ellers iPhone.")
                }
                if routePreference == .cloud {
                    Picker("Cloudmodel", selection: $selectedComposioModel) {
                        ForEach(cloudModels) { Text($0.title).tag($0.id) }
                    }.disabled(running != nil)
                    if let detail = NvidiaCloud.modelDetail(selectedComposioModel) { FadedDetailText(detail) }
                    FadedDetailText("Virker over internet med PC’en slukket. Forbrug afhænger af kontoen.")
                }
                if routePreference == .pc || routePreference == .auto {
                    Picker("PC-model", selection: Binding(get: { selectedPCModel }, set: { id in
                        selectedPCModel = id
                        rememberedPCModel = id
                        notice = nil
                    })) {
                        if pcModels.isEmpty && selectedPCModel.isEmpty { Text("Ingen PC-model klar").tag("") }
                        if !selectedPCModel.isEmpty, !pcModels.contains(where: { $0.id == selectedPCModel }) {
                            Text(selectedPCModel + " · ikke tilgængelig").tag(selectedPCModel)
                        }
                        ForEach(pcModels) { model in Text(model.title).tag(model.id) }
                    }
                    .disabled(running != nil || !pcCatalogReady || pcModels.isEmpty)
                }
                if routePreference != .cloud {
                    if models.isEmpty {
                        FadedDetailText("Vælg eller hent en telefonmodel, før du chatter offline.")
                    } else {
                        Picker("Telefonmodel", selection: Binding(get: { selectedModel }, set: { id in
                            selectedModel = id
                            rememberedModel = id
                        })) {
                            ForEach(models) { model in Text(model.title).tag(model.id) }
                        }.disabled(running != nil)
                    }
                }
                Button {
                    modelBeforeSettings = preferredModel
                    showModels = true
                } label: {
                    MuseControlLabel(title: "Lokale modeller", icon: "cpu")
                }.buttonStyle(MusePress())
                    .disabled(running != nil)
                Button {
                    stopVoice()
                    showOfflineSetupAfterRouteSettings = true
                    showRouteSettings = false
                } label: {
                    MuseControlLabel(title: "Klargør chat, billeder og lyd uden PC", icon: "headphones")
                }.buttonStyle(MusePress()).disabled(running != nil)
                if keepHistory {
                    ComposioCloudSetup(api: api).disabled(running != nil)
                    NvidiaCloudSetup(api: api).disabled(running != nil)
                    OpenRouterCloudSetup(api: api).disabled(running != nil)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    func turnCard(_ turn: PrivateChatTurn, liveAnswer: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            AgentChatBubble(user: true, title: "Dig", pc: false) {
                if let photo = sentPhotos[turn.id] { ChatPhotoPreview(data: photo) }
                Text(turn.prompt).textSelection(.enabled)
                    .contextMenu {
                        if keepHistory, turn.agentAction == nil, turn.imageName == nil, sentPhotos[turn.id] == nil, turn.documentSources == nil {
                            Button("Husk det, jeg skrev", systemImage: "brain") {
                                // Plan 5 (18D): er hukommelsen slået fra
                                // for denne AI, gemmes intet — brugeren får
                                // en dansk besked i stedet for en tavs
                                // lagring, der aldrig ville blive brugt.
                                do {
                                    let store = AgentMemory.Store(botID: bot.id)
                                    if try store.load().enabled == false {
                                        notice = "Hukommelse er slået fra for denne AI — intet blev gemt"
                                    } else {
                                        let item = try store.remember(turn.prompt, sourceTurnID: turn.id); interactiveTool = .memory([item.id])
                                    }
                                }
                                catch { notice = error.localizedDescription }
                            }.disabled(running != nil)
                        }
                        Button("Brug som kladde", systemImage: "square.and.pencil") { edit(turn) }.disabled(running != nil)
                        if !turn.reply.isEmpty && turn.imageName == nil && turn.localGamingClipID == nil && sentPhotos[turn.id] == nil && turn.documentSources == nil {
                            retryMenu(turn)
                        }
                    }
            }
            if !turn.reply.isEmpty || turn.phoneTaskID != nil {
                AgentChatBubble(user: false,
                                title: [bot.name, turn.source, turn.replyModelName].compactMap { $0 }.joined(separator: " · "),
                                pc: turn.source == "PC") {
                    if turn.imageName != nil { generatedImage(turn) }
                    if let id = turn.mediaJobID, keepHistory, turn.botID == bot.id {
                        ChatMediaResult(id: id, owner: bot.id, thread: transcriptSessionID, api: api).id(id)
                    } else if let card = turn.replyCard {
                        Text(ChatTranscriptView.inlineText(card.title, allowsLinks: keepHistory)).font(.headline)
                        ForEach(Array(card.items.enumerated()), id: \.offset) { _, item in
                            Text(ChatTranscriptView.inlineText(item, allowsLinks: keepHistory))
                        }
                    } else {
                        if let id = turn.phoneTaskID {
                            PhoneAgentTurnStatus(id: id, owner: bot.id, fallback: turn.reply,
                                liveAnswer: liveAnswer,
                                privatePresentation: !keepHistory)
                            if liveAnswer {
                                ChatAgentTaskCards(id: id, owner: bot.id)
                            }
                        }
                        else { ChatTranscriptView(reply: turn.reply, privatePresentation: !keepHistory,
                                                  streaming: running != nil && turns.last?.id == turn.id) }
                    }
                    if let clipID = turn.localGamingClipID {
                        AgentLocalClipShare(clipID: clipID)
                    }
                    if running == nil, !turn.reply.isEmpty, turn.botID == nil || turn.botID == bot.id {
                        if keepHistory {
                            ClaudeReactionBarView(messageKey: bot.id.uuidString + "/" + transcriptSessionID.uuidString + "/" + turn.id.uuidString)
                        }
                        if turns.last?.id == turn.id, draft.isEmpty, turn.phoneTaskID == nil,
                           let options = ClaudeChoicePrompt.fromReply(turn.reply, id: turn.id) {
                            ClaudeChoicePromptView(prompt: options) { value in
                                guard draft.isEmpty, running == nil, turns.last?.id == turn.id else { return }
                                draft = value
                            }.id(turn.id)
                        }
                    }
                    if let sources = turn.webSources, !sources.isEmpty {
                        DisclosureGroup("Kilder · \(sources.count)") {
                            let links = sources.filter(\.isWeb)
                            Text(AgentWebSources.report(links,query:turn.prompt).summary).font(.caption)
                            ForEach(links) { source in
                                Link(destination: source.url) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        ClaudeSourceCardView(card: .init(claim: source.title, sourceTitle: source.url.host,
                                            sourceDetail: source.excerpt, verifiedAt: nil), readPage: source.readPage)
                                        if let claim = source.claim, !claim.isEmpty, let stance = source.stance,
                                           ["supports","disputes"].contains(stance) {
                                            Text((stance == "supports" ? "Understøtter · " : "Modsiger · ") + claim)
                                            if links.contains(where: { $0.claim == claim && $0.url.host != source.url.host &&
                                                $0.stance == (stance == "supports" ? "disputes" : "supports") }) {
                                                Text("Mulig uenighed · se begge uddrag").font(.caption.bold())
                                            }
                                        }
                                        if let date = source.published { Text(date, style: .date) } else { Text("Udgivelsesdato ukendt").font(.caption) }
                                    }
                                }
                                .frame(minHeight: 44)
                            }
                        }
                    }
                    if let sources = turn.documentSources, sources.contains(where: { $0.deadline != nil }) {
                        ForEach(sources) { source in
                            if let deadline = source.deadline {
                                AgentDocumentReminderButton(source: source, deadline: deadline, botName: bot.name,
                                                            showsEvidence: sources.count > 1)
                            }
                        }
                    } else if let sources = turn.documentSources, !sources.isEmpty {
                        DisclosureGroup("Dokumentkilder") {
                            ForEach(sources) { source in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: "[\(source.id)] \(source.name)")
                                    if let page = source.page { Text("Side \(page)").font(.caption) }
                                    if let excerpt = source.excerpt {
                                        Text(verbatim: excerpt).font(.subheadline).textSelection(.enabled)
                                    }
                                }
                                .padding(.vertical, 3)
                            }
                        }
                    }
                    if keepHistory, running == nil, turn.documentSources != nil || sentPhotos[turn.id] != nil {
                        AgentResultActions(text: turn.reply, contextID: turn.id, botName: bot.name)
                    }
                    if !turn.reply.isEmpty && (running == nil || turns.last?.id != turn.id) { HStack {
                        let playing = voicePlaying(for: turn)
                        let pausedHere = voicePaused(for: turn)
                        Button(playing ? "Stop oplæsning" : "Læs op", systemImage: playing ? "stop.circle" : "speaker.wave.2") {
                            readReply(turn)
                        }
                        .frame(minHeight: 44)
                        if playing {
                            Button(pausedHere ? "Fortsæt oplæsning" : "Pause", systemImage: pausedHere ? "play.circle" : "pause.circle") {
                                toggleVoicePause(for: turn)
                            }
                            .frame(minHeight: 44)
                        } else if voiceResumable(for: turn) {
                            Button("Fortsæt oplæsning", systemImage: "play.circle") {
                                resumeVoice(for: turn)
                            }
                            .frame(minHeight: 44)
                            .accessibilityHint("Fortsætter fra den sætning, hvor oplæsningen blev afbrudt.")
                        }
                        Button("Kopiér", systemImage: "doc.on.doc") { UIPasteboard.general.string = turn.reply }
                            .frame(minHeight: 44)
                        Button("Oversæt til dansk", systemImage: "character.bubble") { translating = turn }
                            .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                        if let api, keepHistory { kokoroMenu(turn, api: api) }
                        if api != nil, keepHistory {
                            Button("Lav Gmail-kladde", systemImage: "envelope") { gmailDraft = turn }
                                .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                        }
                    } }
                    // Plan 9 (F006/F009/F098): den eksisterende handling
                    // under svarboblen er nu "Hvad bygger svaret på?".
                    // Den vises på alle svar med historik — også uden
                    // registreret hukommelse, så fraværet af grundlag kan
                    // meldes ærligt ("Grundlaget er ikke registreret")
                    // i stedet for at knappen bare mangler. Selve
                    // hukommelsesvisningen kan stadig åbnes fra
                    // forklaringen og fra botprofilen.
                    if keepHistory, !turn.reply.isEmpty {
                        Button("Hvad bygger svaret på?", systemImage: "questionmark.circle") { interactiveTool = .answerBasis(turn.id) }.font(.caption).frame(minHeight: 44)
                    }
                    if keepHistory, running == nil, turns.last?.id == turn.id, turn.botID == bot.id,
                       !turn.reply.isEmpty, turn.agentAction == nil, turn.documentSources == nil,
                       sentPhotos[turn.id] == nil, turn.imageName == nil, turn.localGamingClipID == nil,
                       AssistantPreferenceSemantics.suggestedStyle(turn.prompt) != nil {
                        ChatStyleSuggestion(prompt: turn.prompt, owner: bot.id, ownerLabel: bot.name) {
                            keepHistory && running == nil && turns.last?.id == turn.id && turn.botID == bot.id
                        }.id(turn.id)
                    }
                }
            } else if running != nil {
                AgentChatBubble(user: false, title: bot.name, pc: turn.source == "PC") {
                    FadedThinkingIndicator(title: "Svarer…").frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    var composer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if keepHistory, nextDocument == nil, attachedPhoto == nil, imageRevision == nil, !web {
                AssistantContextBadge(context: chatWorkingContext(source: source))
            }
            if running == nil { routeChip }
            if source == .pc, let api, running == nil, keepHistory, !web, !answerAsCard,
               nextDocument == nil, attachedPhoto == nil, imageRevision == nil,
               let kind = ChatMediaKind.detect(draft) {
                PCMediaProfiles(kind: kind == .picture ? .image : kind == .video ? .video : .song,
                    api: api, scope: PCBotToolScope(owner: bot.id, target: api.queueTargetID), initialPrompt: draft)
            }
            if needsPhoneAlternative && running == nil && !checkingPCModels && !composerFocused && canUsePhoneOnce {
                Button("Brug iPhone denne gang", systemImage: "iphone") { choosePhoneOnce() }
                    .font(.subheadline).frame(minHeight: 44)
            }
            if running != nil && activePhoneTaskID == nil {
                ChatWorkStatus(title: activity, detail: activityRoute) { stopCurrentResponse() }
            }
            if handsFree || whisper.active || whisper.processing || whisper.installing || appleDictation.active ||
                (running == nil && showingComposerActions) {
                voiceActions
                handsFreeStatus
            }
            if running == nil {
                agentComposerActions
                let limit = ChatComposerLimits.agentLimit(web: web, hasPhoto: attachedPhoto != nil)
                if keepHistory && !ChatComposerLimits.canSaveDraft(draft, preview: draftPreview != nil) {
                    Label("Kladden er for lang til at gemme. Forkort den, før du lukker.", systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(palette.secondary)
                } else if cleanDraft.count > limit {
                    Label("Forkort beskeden til højst \(limit) tegn.", systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(palette.secondary)
                }
            }
            agentComposerInput
        }
        .padding(4)
        .fadedGlassSurface(radius: 20, tint: palette.card, border: palette.border)
        .fadedWorkingBeam(active: running != nil, pc: source == .pc)
        .padding(.horizontal, FadedSpacing.m).padding(.vertical, 4)
        .onChange(of: composerFocused) { _, focused in
            if focused { showingComposerActions = false }
        }
        .onChange(of: running != nil) { _, busy in
            if busy { showingComposerActions = false }
        }
    }

    // Keep active inputs and their removal controls visible when the keyboard
    // opens. An in-flight photo import must keep its view and task alive.
    @ViewBuilder private var agentComposerActions: some View {
        if let imageRevision {
            ChatImageSelectionBar(selection: imageRevision, location: source == .pc ? .pc : .phone) {
                self.imageRevision = nil
            }
        }
        if showingComposerActions || loadingPhoto || attachedPhoto != nil {
            ChatPhotoPicker(photo: $attachedPhoto, loading: $loadingPhoto, onError: { notice = $0 })
                .onChange(of: attachedPhoto != nil) { _, attached in if attached { imageRevision = nil } }
        }
        if attachedPhoto != nil {
            if source == .pc { FadedDetailText("Fotoet sendes til den parrede PC.") }
            else if let id = PhoneModels.preferredVisionModel(preferred: selectedModel) {
                FadedDetailText("Billedanalyse på iPhone · " + PhoneModels.textModelName(id))
            } else {
                FadedDetailText(PhoneModels.readyVisionModelIDs.isEmpty
                    ? "Billedtekst på iPhone · hent en billedmodel for at spørge om motivet."
                    : "Billedmodellen mangler fri hukommelse lige nu.")
                Button("Offlineopsætning") { showOfflineSetup = true }
            }
        }
        if keepHistory && source != .composio && (showingComposerActions || nextDocument != nil || taskFileImport != nil) {
            HStack {
                Menu {
                    if source == .phone {
                        Button("Vedhæft fra Filer", systemImage: "paperclip") { pickingTaskFiles = true }
                    }
                    Button("AI’ens dokumenter", systemImage: "folder") { showDocuments = true }
                } label: {
                    Label(taskFileImport == nil ? "Dokumenter" : "Læser filer…", systemImage: "doc.text")
                        .frame(minHeight: 44)
                }.disabled(taskFileImport != nil)
                if let nextDocument {
                    Text(verbatim: nextDocument.name).lineLimit(1)
                    Button("Fjern fra næste besked", systemImage: "xmark.circle") { self.nextDocument = nil }
                        .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }
            }
            .font(.caption)
        }
        if showingComposerActions || web || answerAsCard {
            HStack {
                Button(web ? "Nettet er valgt" : "Brug nettet", systemImage: "globe") {
                    if (api == nil || source == .phone) && !composioCloud.enabled { showPhoneConnections = true }
                    else {
                        web.toggle()
                        if web { nextDocument = nil }
                    }
                }
                .tint(web ? palette.cyan : palette.secondary)
                Button(answerAsCard ? "Kort valgt" : "Svar som kort", systemImage: "rectangle.on.rectangle") { answerAsCard.toggle() }
                    .tint(answerAsCard ? palette.cyan : palette.secondary)
            }
            .font(.caption)
        }
        if web {
            FadedDetailText("Uden PC bruges Composio, evt. med betaling. Kræver Wi-Fi eller mobildata.")
        }
    }

    private var canSendAgentDraft: Bool {
        guard taskFileImport == nil, !loadingPhoto, !whisper.active, !whisper.processing else { return false }
        let text = cleanDraft
        guard text.count <= ChatComposerLimits.agentLimit(web: web, hasPhoto: attachedPhoto != nil) else { return false }
        if attachedPhoto != nil { return true }
        guard !text.isEmpty else { return false }
        return imageRevision != nil || chosenModelReady || hasStandaloneAgentCommand || canStartWorkspaceTask(text)
            || shouldCheckGmail(text) || chatIntent(text) != nil
            || canAskAboutSharedCalendar(text) || canAskAboutDocumentDeadline(text)
    }

    private var agentComposerInput: some View {
        HStack(alignment: .bottom, spacing: 4) {
            if running == nil {
                Button {
                    composerFocused = false
                    showingComposerActions.toggle()
                } label: {
                    Image(systemName: showingComposerActions ? "xmark" : "plus")
                        .font(.title3).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showingComposerActions ? "Skjul værktøjer" : "Foto, dokumenter, stemme og værktøjer")
            }
            TextField("Besked til \(bot.name)", text: $draft,
                      prompt: Text("Skriv til \(bot.name)…").foregroundStyle(palette.secondary), axis: .vertical)
                .textFieldStyle(.plain).lineLimit(1...(composerFocused ? 3 : 4)).foregroundStyle(palette.text)
                .focused($composerFocused)
                .padding(.horizontal, 4).padding(.vertical, 6).frame(minHeight: 44)
            if running != nil {
                Button("Stop svar", systemImage: "stop.fill") { stopCurrentResponse() }
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
            } else {
                Button { send() } label: {
                    ChatActionGlyph(icon: "paperplane.fill", enabled: canSendAgentDraft)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Send")
                .disabled(!canSendAgentDraft)
            }
        }
        .fadedInputSurface(focused: composerFocused)
    }
}

private struct AgentLocalClipShare: View {
    let clipID: UUID
    @State private var video: URL?
    @State private var subtitles: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let video { ShareLink(item: video) { Label("Del videokopien", systemImage: "film") } }
            if let subtitles { ShareLink(item: subtitles) { Label("Del undertekster (SRT)", systemImage: "captions.bubble") } }
        }.task(id: clipID) {
            video = nil; subtitles = nil
            let storage = GamingClipStorage.shared
            guard let clip = try? await storage.load().first(where: { $0.id == clipID }) else { return }
            // Captions are timed to the exported original, not to subsequent edits.
            let original = storage.original(clip)
            if FileManager.default.fileExists(atPath: original.path) { video = original }
            if let url = storage.subtitleURL(clip), FileManager.default.fileExists(atPath: url.path) { subtitles = url }
        }
    }
}
