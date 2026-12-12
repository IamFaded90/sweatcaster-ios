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
            .foregroundStyle(source == .pc ? palette.cyan : palette.lime)
            .fadedGlassSurface(radius: 22, interactive: true)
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
                FadedSecondaryButton("Lokale modeller", icon: "arrow.down.circle") {
                    modelBeforeSettings = preferredModel
                    showModels = true
                }
                    .disabled(running != nil)
                FadedSecondaryButton("Klar uden PC · chat, billeder og stemmer", icon: "iphone") {
                    stopVoice()
                    showOfflineSetupAfterRouteSettings = true
                    showRouteSettings = false
                }.disabled(running != nil)
                if keepHistory {
                    ComposioCloudSetup(api: api).disabled(running != nil)
                    NvidiaCloudSetup(api: api).disabled(running != nil)
                    OpenRouterCloudSetup(api: api).disabled(running != nil)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    func turnCard(_ turn: PrivateChatTurn) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            AgentChatBubble(user: true, title: "Dig", pc: false) {
                if let photo = sentPhotos[turn.id] { ChatPhotoPreview(data: photo) }
                Text(turn.prompt).textSelection(.enabled)
                    .contextMenu {
                        if keepHistory, turn.agentAction == nil, turn.imageName == nil, sentPhotos[turn.id] == nil, turn.documentSources == nil {
                            Button("Husk det, jeg skrev", systemImage: "brain") {
                                do { let item = try AgentMemory.Store(botID: bot.id).remember(turn.prompt, sourceTurnID: turn.id); interactiveTool = .memory([item.id]) }
                                catch { notice = error.localizedDescription }
                            }.disabled(running != nil)
                        }
                        Button("Redigér besked", systemImage: "pencil") { edit(turn) }.disabled(running != nil)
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
                    if let card = turn.replyCard {
                        Text(ChatTranscriptView.inlineText(card.title, allowsLinks: keepHistory)).font(.headline)
                        ForEach(Array(card.items.enumerated()), id: \.offset) { _, item in
                            Text(ChatTranscriptView.inlineText(item, allowsLinks: keepHistory))
                        }
                    } else {
                        if let id = turn.phoneTaskID { PhoneAgentTurnStatus(id: id, owner: bot.id, fallback: turn.reply,
                            liveAnswer: turns.last(where: { $0.phoneTaskID == id })?.id == turn.id) }
                        else { ChatTranscriptView(reply: turn.reply, privatePresentation: !keepHistory) }
                    }
                    if let clipID = turn.localGamingClipID {
                        AgentLocalClipShare(clipID: clipID)
                    }
                    if let sources = turn.webSources, !sources.isEmpty {
                        DisclosureGroup("Kilder · \(sources.count)") {
                            ForEach(sources.filter(\.isWeb)) { source in
                                Link(destination: source.url) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(source.title)
                                        Text(source.readPage ? "Side læst" : "Søgeuddrag")
                                            .font(.caption).foregroundStyle(palette.secondary)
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
                    if running == nil || turns.last?.id != turn.id { HStack {
                        let playing = speech.playback == .reply(turn.id) ||
                            (pcVoiceReplyID == turn.id && (kokoro.playing || kokoro.loading))
                        Button(playing ? "Stop oplæsning" : "Læs op", systemImage: playing ? "stop.circle" : "speaker.wave.2") {
                            readReply(turn)
                        }
                        .frame(minHeight: 44)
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
                    if keepHistory, let sources = turn.memorySources, !sources.isEmpty {
                        Button("Hukommelse · \(sources.count) kilder", systemImage: "brain") { interactiveTool = .memory(sources) }.font(.caption).frame(minHeight: 44)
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
            if keepHistory { AssistantJobsView(owner: bot.id, api: api,
                taskID: source == .phone ? turns.last?.phoneTaskID : nil) }
            if keepHistory, nextDocument == nil, attachedPhoto == nil, imageRevision == nil, !web {
                AssistantContextBadge(context: chatWorkingContext(source: source))
            }
            if running == nil { routeChip }
            if needsPhoneAlternative && running == nil && !checkingPCModels {
                if canUsePhoneOnce {
                    Button("Brug iPhone denne gang", systemImage: "iphone") { choosePhoneOnce() }
                        .font(.subheadline).frame(minHeight: 44)
                } else {
                    FadedDetailText("Hent en iPhone-model under Modeller og forbindelser for at svare lokalt.")
                }
            }
            if let notice { FadedDetailText(notice) }
            if running != nil {
                ChatWorkStatus(title: activity, detail: activityRoute) { stopCurrentResponse() }
            }
            if running == nil || handsFree {
                voiceActions
                handsFreeStatus
            }
            if running == nil {
                personalFollowUp
                if let imageRevision {
                    ChatImageSelectionBar(selection: imageRevision, location: source == .pc ? .pc : .phone) {
                        self.imageRevision = nil
                    }
                }
                ChatPhotoPicker(photo: $attachedPhoto, loading: $loadingPhoto, onError: { notice = $0 })
                    .onChange(of: attachedPhoto != nil) { _, attached in if attached { imageRevision = nil } }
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
                if keepHistory && source != .composio {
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
                if web {
                    FadedDetailText("Bruger Wi-Fi eller mobildata. Uden PC bruges Composio og tjenestens eventuelle saldo.")
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Besked til \(bot.name)", text: $draft,
                          prompt: Text("Skriv til \(bot.name)…").foregroundStyle(palette.secondary), axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...4).foregroundStyle(palette.text)
                    .focused($composerFocused)
                    .padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 44)
                    .fadedGlassSurface(radius: FadedRadius.small, tint: palette.raised,
                                       border: composerFocused ? palette.lime : palette.border)
                if running != nil {
                    Button("Stop svar", systemImage: "stop.fill") { stopCurrentResponse() }
                        .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                } else {
                    Button("Send", systemImage: "arrow.up") { send() }
                        .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                        .buttonStyle(FadedButtonStyle(kind: .primary))
                        .disabled((attachedPhoto == nil && (cleanDraft.isEmpty || cleanDraft.count > (web ? 500 : 1_200) ||
                                  (imageRevision == nil && !chosenModelReady && !hasStandaloneAgentCommand && !canStartWorkspaceTask(cleanDraft) &&
                                   !shouldCheckGmail(cleanDraft) && chatIntent(cleanDraft) == nil &&
                                   !canAskAboutSharedCalendar(cleanDraft) && !canAskAboutDocumentDeadline(cleanDraft)))) ||
                                  (attachedPhoto != nil && cleanDraft.count > 1_200) ||
                                  loadingPhoto || whisper.active || whisper.processing)
                }
            }
        }
        .padding(14)
        .background { ChatGlassSurface(radius: 22, colors: source == .pc
            ? [FadedBrand.pc, FadedBrand.blue] : [FadedBrand.mint, FadedColors.purple]) }
        .fadedWorkingBeam(active: running != nil, pc: source == .pc)
        .padding(.horizontal, FadedSpacing.edge).padding(.vertical, 8)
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
