// Filnavn: App/ChatComposer.swift
// Owns the fixed chat input, attachments, model menu and local speech controls.

import AVFAudio
import CastBrowserFeature
import Foundation
import SwiftUI

struct ChatComposer<Content: View>: View {
    @Environment(\.fadedPalette) private var palette
    let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    @ViewBuilder var body: some View {
        if palette.theme == .faded {
            VStack(alignment: .leading, spacing: 6) { content }
                .padding(.horizontal, 9).padding(.vertical, 5)
                .fadedGlassSurface(radius: 26, tint: palette.card, border: palette.cyan.opacity(0.26))
                .shadow(color: palette.cyan.opacity(0.12), radius: 9)
        } else {
            VStack(alignment: .leading, spacing: FadedSpacing.xs) { content }
                .padding(4)
                .fadedGlassSurface(radius: 20, tint: palette.card, border: palette.border)
        }
    }
}

private struct MessageInputShape: ViewModifier {
    let focused: Bool
    @Environment(\.fadedPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        if palette.theme == .faded {
            let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
            content.overlay {
                if contrast == .increased {
                    shape.strokeBorder(palette.controlBorder(focused: focused, increasedContrast: true), lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }.tint(palette.inputFocus)
        } else {
            content.fadedInputSurface(focused: focused)
        }
    }
}

/// Shared chat controls. Keep the text field mounted when the keyboard opens.
struct ChatLocationHighlight: View {
    @Environment(\.fadedPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        Capsule()
            .fill(palette.iris)
            .overlay { Capsule().strokeBorder(palette.border, lineWidth: contrast == .increased ? 2 : 0.5) }
            .padding(.vertical, 3)
            .allowsHitTesting(false)
    }
}

struct ChatModelPill: ViewModifier {
    @Environment(\.fadedPalette) private var palette
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 9)
            .foregroundStyle(palette.text)
            .background {
                if palette.theme == .faded {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.cyan.opacity(0.08))
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(palette.border) }
                        .padding(.vertical, 5)
                }
            }
            .contentShape(Rectangle())
    }
}

struct ChatActionGlyph: View {
    let icon: String
    var enabled = true
    @Environment(\.fadedPalette) private var palette
    var body: some View {
        Image(systemName: icon)
            .font(.headline.weight(.bold))
            .foregroundStyle(enabled ? FadedBrand.actionText : palette.secondary)
            .frame(width: 34, height: 34)
            .background(enabled ? palette.actionFill : palette.raised, in: Circle())
            .overlay { Circle().strokeBorder(palette.border).allowsHitTesting(false) }
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }
}

extension ChatView {
    func composer(compact: Bool, showHistoryShortcut: Bool) -> some View {
        let length = transportMessage.unicodeScalars.count
        let hasText = draft.unicodeScalars.contains { !CharacterSet.whitespacesAndNewlines.contains($0) }
        let instagram = task == nil && !demo && ChatInstagramPolicy.request(draft) != nil
        return VStack(alignment: .leading, spacing: 6) {
            if !compact { composerNotices }
            if let steeredMessage { steeredMessageChip(steeredMessage) }
            if !demo, effectiveReplySource == .pc, let live = api as? LiveAPI, task == nil,
               stagedPhoto == nil, imageRevision == nil, attachedNote == nil, attachedQuote == nil,
               attachedDocument == nil, let kind = ChatMediaKind.detect(draft) {
                PCMediaProfiles(kind: kind == .picture ? .image : kind == .video ? .video : .song,
                    api: live, scope: PCBotToolScope(owner: preferenceOwnerID, target: live.queueTargetID), initialPrompt: draft)
            }
            ChatComposer {
                // The same chooser presents from Settings or here. It must have
                // a single presentation anchor, including the first Cloud tap.
                if !demo && !showChatSettings {
                    HStack(spacing: 4) {
                        chatModelSelectionButton.modifier(ChatModelPill())
                        ChatResponseDepthButton(effort: $chatEffort).disabled(task != nil).layoutPriority(1)
                        Spacer(minLength: 0)
                        // Måleren er tema-uafhængig: prøven er ægte målt på
                        // telefonen. Den vises i alle temaer, men kun ved
                        // telefonkilde og kun når en reel prøve findes —
                        // ingen prøve, ingen måler.
                        if effectiveReplySource == .phone,
                           let sample = GGUFPhoneRuntime.lastProfile(for: resolvedRoute.modelID ?? phoneModel),
                           (sample.tokensPerSecond.isFinite && sample.tokensPerSecond > 0) ||
                            (sample.usedTokens != nil && sample.contextTokens > 0) {
                            ChatSampleMeter(sample: sample)
                        }
                    }
                }
                if let imageRevision {
                    ChatImageSelectionBar(selection: imageRevision, location: routeChoice.location) { self.imageRevision = nil }
                }
                if let attachedDocument {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Label(attachedDocument.name, systemImage: "doc.text").lineLimit(1).truncationMode(.middle)
                            Text("Valgt til " + (documentDestination?.rawValue ?? "iPhone") + " · originalen bevares").font(.caption2).foregroundStyle(palette.secondary)
                        }.font(.caption)
                        Spacer()
                        Button("Fjern fil", systemImage: "xmark.circle") { removeChatDocument() }
                            .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                    }
                }
                if photoImportBusy || documentImportTask != nil {
                    ProgressView(photoImportBusy ? "Klargør billede…" : "Læser fil…")
                        .font(.caption).controlSize(.small).accessibilityAddTraits(.updatesFrequently)
                }
                if !compact { composerAttachments(instagram: instagram) }
                else if stagedPhoto != nil || attachedQuote != nil || attachedNote != nil {
                    Button("Vis vedhæftninger", systemImage: "paperclip") { composerFocused = false }
                        .font(.caption.weight(.medium)).frame(minHeight: 44)
                }
                HStack(spacing: FadedSpacing.xs) {
                    composerIconButton("Vedhæft fil, foto eller værktøj", icon: "paperclip", action: openAttachmentTools)
                        .accessibilityIdentifier("chat.attach")
                        .disabled(task != nil || dictation.active || photoImportBusy || documentImportTask != nil)
                    TextField("Skriv en besked…", text: $draft, axis: .vertical)
                        .textFieldStyle(.plain).foregroundStyle(palette.text)
                        .lineLimit(1...(compact ? 1 : 6)).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).focused($composerFocused)
                        .padding(.horizontal, FadedSpacing.s)
                        .dropDestination(for: StudioPhotoInput.self) { items, _ in acceptDroppedPhotos(items) }
                        .accessibilityHint("Træk et billede hertil for at analysere det")
                    if task != nil && hasText {
                        steerInControl
                    }
                    if compact {
                        if showHistoryShortcut {
                            composerIconButton("Samtaler", icon: "bubble.left.and.bubble.right", action: openChatHistory)
                                .accessibilityIdentifier("open-chat-history-compact")
                        }
                    }
                    if palette.theme == .faded && !compact && task == nil {
                        dictationAction
                            .disabled(photoImportBusy || documentImportTask != nil)
                        if !dictation.active {
                            sendControl(instagram: instagram, hasText: hasText, length: length)
                                .disabled(!hasText && stagedPhoto == nil && imageRevision == nil)
                        }
                    } else if task != nil || (!dictation.active && (hasText || stagedPhoto != nil || imageRevision != nil)) {
                        sendControl(instagram: instagram, hasText: hasText, length: length)
                    } else {
                        dictationAction
                    }
                }
                .modifier(MessageInputShape(focused: composerFocused))
                if let status = dictation.offlineStatus {
                    Text(status).font(.caption).foregroundStyle(palette.secondary).accessibilityAddTraits(.updatesFrequently)
                } else if !compact, let problem = dictation.problem {
                    Text(problem).font(.caption).foregroundStyle(palette.secondary)
                } else if !compact && dictation.hasTranscript && !dictation.active && !draft.isEmpty {
                    Text("Ret teksten, før du sender.").font(.caption).foregroundStyle(palette.secondary)
                }
            }
            if !compact { composerStatus(length: length) }
        }
        .padding(.horizontal, FadedSpacing.m).padding(.vertical, 4)
        .background {
            Rectangle().fill(.regularMaterial)
                .mask { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom) }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var composerNotices: some View {
        if let deleted = removedTurns.last, deleted.expiresAt > ContinuousClock.now { undoBar }
        if case .reply(_)? = activeChatPlayback {
            HStack(spacing: FadedSpacing.s) {
                if speechBox.isSpeaking || chatPCSpeech.playing {
                    AgentToolWave(status: "Læser op").accessibilityHidden(true)
                }
                Text((chatPCSpeech.loading || chatPCSpeech.playing ? (selectedOfflineVoice?.name ?? selectedPCVoice?.name) : speechBox.voiceName)
                    .map { "Oplæsning · \($0)" } ?? "Oplæsning")
                    .font(.subheadline)
                    .foregroundStyle(palette.secondary)
                    .lineLimit(2)
                Spacer(minLength: FadedSpacing.s)
                Button("Stop oplæsning", systemImage: "stop.circle") { stopChatSpeech() }
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
            }
        }
    }

    @ViewBuilder private func composerAttachments(instagram: Bool) -> some View {
        if let photo = stagedPhoto {
            let destination = routeChoice.location == .cloud ? "Vælg iPhone eller PC til fotoanalyse" :
                (effectiveReplySource == .pc ? "Send foto og spørgsmål til PC" : "Foto og spørgsmål analyseres på iPhone")
            HStack(spacing: FadedSpacing.s) {
                Image(uiImage: photo.preview).resizable().scaledToFill()
                    .frame(width: 36, height: 36).clipped().clipShape(.rect(cornerRadius: FadedRadius.small))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Foto vedhæftet").font(.subheadline)
                    Text(instagram ? "Vælg AI og bekræft deling på iPhone" : destination)
                        .font(.caption).foregroundStyle(palette.secondary)
                }
                Spacer(minLength: 0)
                Button("Fjern billede", systemImage: "xmark") { stagedPhoto = nil }
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
            }
        }
        if let attachedNote {
            ChatExcerptChip(title: "Note", icon: "note.text", excerpt: attachedNote, destination: noteDestination?.rawValue) {
                self.attachedNote = nil
                noteDestination = nil
            }
        }
        if let attachedQuote {
            ChatExcerptChip(title: "Citat", icon: "quote.opening", excerpt: attachedQuote, destination: quoteDestination?.rawValue) {
                self.attachedQuote = nil
                quoteDestination = nil
            }
        }
    }

    @ViewBuilder private func composerStatus(length: Int) -> some View {
        let liteOnPhone = effectiveReplySource == .phone && phoneBatteryLevel >= 0 && phoneBatteryLevel < 0.20
            && PhoneModels.liteModeActive(for: phoneModel)
            && resolvedRoute.modelID == PhoneModels.effectiveModelID(phoneModel)
        if demo || liteOnPhone || length >= 1_800 {
            HStack(alignment: .center) {
                if demo || liteOnPhone {
                    Label(demo ? "Demo" : "Let model ved lavt batteri", systemImage: demo ? "testtube.2" : "battery.25percent")
                        .font(.caption.weight(.medium)).foregroundStyle(palette.secondary)
                }
                if length >= 1_800 {
                    Spacer(minLength: 4)
                    Text("\(length) / 2.000").font(.caption.monospacedDigit())
                        .foregroundStyle(length > 2_000 ? palette.coralText : palette.secondary)
                        .accessibilityLabel("\(length) af 2.000 tegn")
                        .fixedSize()
                }
            }
        }
        // Keep the destination and privacy disclosure visible before sending.
        if let sourceNote {
            Text(sourceNote).font(.caption).foregroundStyle(palette.secondary)
            pcRecoveryAction
        }
    }

    // Informational notices and setup help belong to the scrollable transcript.
    // A long download or model error must never squeeze out the conversation.
    @ViewBuilder var chatSetupNotices: some View {
        if let chatNotice { Text(chatNotice).font(.caption).foregroundStyle(palette.secondary) }
        if let modelRoutingNotice { FadedDetailText(modelRoutingNotice) }
        if !demo, effectiveReplySource == .phone, !PhoneModels.isReady(resolvedRoute.modelID ?? phoneModel) {
            FadedCard(size: .compact) {
                VStack(alignment: .leading, spacing: 4) {
                    FadedDetailText("\(PhoneModels.textModelName(resolvedRoute.modelID ?? phoneModel)) er ikke klar. Din kladde bliver gemt.")
                    FadedSecondaryButton("Vælg iPhone-model", icon: "iphone") { composerFocused = false; showPhoneModelSetup = true }
                        .disabled(task != nil)
                }
            }
        }
    }

    var additionalComposerControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("Diktér videre", systemImage: "mic") {
                showComposerTools = false
                toggleChatDictation()
            }
            .disabled(task != nil)
            .frame(minHeight: 44)
            voiceControls
            ChatResponseDepthButton(effort: $chatEffort).disabled(task != nil)
            if !demo && routeChoice.location == .pc {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Medtag tilladte samtaleuddrag på PC", isOn: $includePCExcerpts)
                        .disabled(task != nil)
                    FadedDetailText("Gælder nye beskeder i denne chatvisning. Ændrer ikke tidligere afsendelser, køen eller filer, du selv vedhæfter.")
                    if includePCExcerpts {
                        let source = ChatHandoff.pcMessage("", turns: permittedHistory(for: .pc))
                        if source.isEmpty {
                            FadedDetailText("Ingen tidligere uddrag at tilføje.")
                        } else {
                            DisclosureGroup("Se mulige uddrag") {
                                Text(source.trimmingCharacters(in: .whitespacesAndNewlines))
                                    .font(.footnote).textSelection(.enabled).privacySensitive()
                                FadedDetailText("En lang besked kan give plads til færre uddrag.")
                            }
                        }
                    }
                }
            }
            ChatPhoneContextButton(onOpen: { composerFocused = false }, onChooseNote: contextAttachment)
                .disabled(demo || task != nil)
            if !demo { imageControl }
        }
    }

    private var imageControl: some View {
        Menu {
            if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Skriv først, hvad billedet skal forestille.")
            }
            Button("Lav billede på iPhone", systemImage: "iphone") { generateChatImage(onPC: false) }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Lav billede på PC", systemImage: "desktopcomputer") { generateChatImage(onPC: true) }
                .disabled(!(api is LiveAPI) || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } label: {
            Label("Lav billede", systemImage: "photo.badge.plus")
                .labelStyle(.iconOnly)
                .frame(width: 38, height: 38)
                .fadedGlassSurface()
                .frame(width: 44, height: 44)
        }
        .disabled(task != nil || dictation.active)
    }

    private func composerIconButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .labelStyle(.iconOnly).font(.title3)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var contextAttachment: ((String) -> Void)? {
        guard effectiveReplySource != .grok else { return nil }
        return { excerpt in
            let destination = effectiveReplySource
            guard destination != .grok, task == nil else { return }
            attachedNote = excerpt
            noteDestination = destination
        }
    }

    private func openAttachmentTools() {
        composerFocused = false
        choosingNote = false
        newNote = ""
        showComposerTools = true
    }

    @ViewBuilder private var pcRecoveryAction: some View {
        if effectiveReplySource == .pc, !modelsLoading, task == nil {
            if (api == nil || pcEngineOffline), PhoneModels.isReady(PhoneModels.effectiveModelID(phoneModel)) {
                FadedSecondaryButton("Brug Telefon imens", icon: "iphone") { changeLocation(.phone) }
            } else if !canSendToSource, api is LiveAPI, !legacyChat {
                FadedSecondaryButton("Åbn PC-modeller", icon: "desktopcomputer") {
                    composerFocused = false
                    showPCModelSetup = true
                }
            }
        }
    }

    private func sendControl(instagram: Bool, hasText: Bool, length: Int) -> some View {
        let sending = task != nil
        let canStart: Bool
        if instagram {
            canStart = !photoImportBusy && documentImportTask == nil
        } else if stagedPhoto != nil {
            canStart = !demo && routeChoice.location != .cloud && (effectiveReplySource != .pc || api is LiveAPI)
        } else if !hasText {
            canStart = false
        } else if imageRevision != nil {
            canStart = !demo && routeChoice.location != .cloud
        } else {
            let media = !demo && attachedDocument == nil && attachedNote == nil && attachedQuote == nil
                && routeChoice.location != .cloud && (AgentImageWorkbench.request(draft) != nil ||
                    ChatMediaKind.detect(draft).map { $0 != .picture } == true)
            canStart = media || canSendToSource || (!demo && FilmPlaybackRequest.parse(draft) != nil)
        }
        let allowed = sending || (!dictation.active && !photoImportBusy && documentImportTask == nil &&
                                  length <= 2000 && canStart)
        let icon = instagram ? "person.crop.circle.badge.plus" :
            (effectiveReplySource == .pc && canQueuePC ? "tray.and.arrow.down" : "paperplane.fill")
        let label = instagram ? "Vælg AI til Instagram på iPhone" :
            (effectiveReplySource == .pc && canQueuePC ? "Sæt besked i udbakke til PC" : "Send til \(effectiveReplySource.rawValue)")
        return Button {
            if sending {
                if let activePhoneTaskID { PhoneAgentCoordinator.shared.stop(activePhoneTaskID) }
                stop()
            }
            else {
                dictation.clearReview()
                send()
            }
        } label: {
            if sending {
                Image(systemName: "stop.fill")
                    .font(.body.weight(.bold)).foregroundStyle(Color.black)
                    .frame(width: 38, height: 38).background(palette.cyan, in: Circle())
                    .frame(width: 44, height: 44).contentShape(Circle())
            } else if palette.theme == .faded && icon == "paperplane.fill" {
                Image(systemName: "location.fill").font(.body.weight(.bold)).rotationEffect(.degrees(45))
                    .foregroundStyle(allowed ? Color.black : palette.secondary)
                    .frame(width: 37, height: 37)
                    .background(allowed ? palette.cyan : palette.raised, in: Circle())
                    .shadow(color: palette.cyan.opacity(allowed ? 0.53 : 0), radius: 7)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            } else {
                ChatActionGlyph(icon: icon, enabled: allowed)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(sending ? "chat.stop" : "chat.send")
        .accessibilityLabel(sending ? "Stop svar" : (demo ? "Send testbesked" : label))
        .disabled(!allowed)
    }

    /// "Styr besked ind": mens et svar kører, kan brugeren skrive videre
    /// og lægge beskeden i venteposition i stedet for at skulle stoppe
    /// svaret eller vente med at skrive. Chippen over skrivefeltet viser
    /// den ventende besked; den sendes automatisk af vagten i
    /// ChatView.observeChatEvents, når `task` bliver nil. Ægte
    /// indsprøjtning midt i en kørende generering kræver en krog i
    /// agentløkken og er Codex-motorarbejde — se specifikationen i
    /// detaljerundens leveringsnote.
    private var steerInControl: some View {
        Button {
            steerInDraft()
        } label: {
            ChatActionGlyph(icon: "tray.and.arrow.up.fill")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chat.steer")
        .accessibilityLabel("Styr besked ind")
        .accessibilityHint("Lægger beskeden i venteposition. Den sendes, når det nuværende svar er færdigt.")
    }

    private func steeredMessageChip(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "tray.and.arrow.up.fill")
                .foregroundStyle(palette.cyan)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Styres ind, når svaret er færdigt")
                    .font(.caption.weight(.semibold))
                Text(verbatim: text)
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if task != nil {
                Button("Styr ind nu") { steerInNow() }
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 44)
            }
            Button { steeredMessage = nil } label: {
                Image(systemName: "xmark.circle.fill")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Fjern styret besked")
        }
        .buttonStyle(.plain)
    }

    /// Lægger den aktuelle kladde i venteposition. En anden besked, der
    /// allerede venter, bevares: den nye lægges til under den. Eventuelle
    /// vedhæftninger i skrivefeltet bliver stående og følger med ved
    /// afsendelsen, præcis som ved et almindeligt send.
    func steerInDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard task != nil, !text.isEmpty else { return }
        steeredMessage = steeredMessage.map { $0 + "\n" + text } ?? text
        draft = ""
    }

    /// Stopper det igangværende svar ad den eksisterende stopvej (samme
    /// to kald som stopknappen i sendControl). Selve afsendelsen sker i
    /// onChange-vagten, så snart den kørende sti selv har ryddet `task` —
    /// der startes aldrig en ny afsendelse oven i den gamle.
    func steerInNow() {
        guard steeredMessage != nil else { return }
        if let activePhoneTaskID { PhoneAgentCoordinator.shared.stop(activePhoneTaskID) }
        stop()
    }

    /// Kaldes af vagten i ChatView, når `task` er blevet nil: flytter
    /// den ventende besked i kladden og bruger den almindelige sendesti.
    func sendSteeredMessageIfReady() {
        guard task == nil, let text = steeredMessage else { return }
        steeredMessage = nil
        draft = text
        send()
    }

    private var dictationAction: some View {
        Button(action: toggleChatDictation) {
            if dictation.active { ChatActionGlyph(icon: "stop.fill") }
            else { Image(systemName: palette.theme == .faded ? "mic" : "waveform").font(.title2).foregroundStyle(palette.cyan).frame(width: 44, height: 44).contentShape(Rectangle()) }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chat.microphone")
        .accessibilityLabel(dictation.microphoneLabel)
    }

    private func toggleChatDictation() {
        guard task == nil else { return }
        if dictation.active { dictation.finishInput(); return }
        stopChatSpeech()
        let session = sessionID
        Task {
            guard chatScenePhase == .active, sessionID == session else { return }
            await dictation.startInChat(draft: { draft }) { if sessionID == session { draft = $0 } }
        }
    }

    private var voiceBots: [VillageBot] {
        VillageBot.list(from: MigratedAppData.shared.villageBots)
    }

    var voiceControls: some View {
        let bots = voiceBots
        let hasBotVoice = bots.contains { $0.id.uuidString == voiceBotID }
        let selectedVoice = chatSpeechVoice.0
        let effectiveVoice = chatPlaybackVoice(language: configuredReplySpeechLanguage)
        return DisclosureGroup("Oplæsning") {
            Toggle("Læs færdige svar op", isOn: $voiceMode)
            if !bots.isEmpty {
                Picker("Botstemme", selection: $voiceBotID) {
                    Text("Valgt telefonstemme").tag("")
                    ForEach(bots) { bot in Text(bot.name).tag(bot.id.uuidString) }
                }
            }
            if !hasBotVoice {
                Picker("Oplæsningssprog", selection: $preferredVoiceLanguage) {
                    Text("Dansk").tag("da-DK")
                    Text("Engelsk (USA)").tag("en-US")
                }.onChange(of: preferredVoiceLanguage) {
                    if selectedVoice?.voiceTraits.contains(.isPersonalVoice) != true { preferredVoiceID = "" }
                    stopVoicePreview()
                }
                chatVoicePicker.id(availableVoiceRevision)
                NavigationLink {
                    BlindVoiceTestView(language: preferredVoiceLanguage) { identifier in
                        preferredVoiceID = identifier
                    }
                } label: {
                    Label("Blind stemmetest", systemImage: "ear")
                        .frame(minHeight: 44)
                }
                Slider(value: $preferredVoiceRate, in: 0.7...1.3, step: 0.05).accessibilityLabel("Talehastighed")
                FadedDetailText("Tempo · \(preferredVoiceRate.formatted(.number.precision(.fractionLength(2))))×")
            }
            if let local = selectedOfflineVoice {
                FadedDetailText(local.label)
            } else if let pcVoice = selectedPCVoice {
                FadedDetailText(pcVoice.label)
            } else if let selectedVoice, let effectiveVoice, selectedVoice.identifier != effectiveVoice.identifier {
                FadedDetailText("Svar på \(effectiveVoice.language.hasPrefix("da") ? "dansk" : "engelsk") læses op med \(effectiveVoice.name).")
            } else if let effectiveVoice {
                FadedDetailText("Oplæsningsstemme · \(LocalSpeechVoice.label(effectiveVoice))")
            } else {
                FadedDetailText(AgentVoiceSelection.unavailable)
            }
            if selectedVoice?.voiceTraits.contains(.isPersonalVoice) == true {
                FadedDetailText("Din personlige stemme bruges til svar på stemmens eget sprog.")
            } else if !hasBotVoice, !LocalSpeechVoice.options(language: preferredVoiceLanguage).contains(where: { $0.quality != .default }) {
                FadedDetailText(LocalSpeechVoice.downloadHint)
            }
            NavigationLink {
                Form { PersonalVoiceSettings() }.musePageSurface()
                    .navigationTitle("Personlig stemme")
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                Label("Personlig stemme", systemImage: "person.wave.2")
                    .frame(minHeight: 44)
            }
            Button(activeChatPlayback == .preview ? "Stop stemmeprøve" : "Prøv oplæsningen",
                   systemImage: activeChatPlayback == .preview ? "stop.circle" : "play.circle", action: toggleVoicePreview)
                .frame(minHeight: 44)
            if case .reply(_)? = activeChatPlayback {
                Button("Stop oplæsning", systemImage: "stop.circle") { stopChatSpeech() }.frame(minHeight: 44)
            }
        }
        .onChange(of: preferredVoiceID) { stopVoicePreview() }
        .onChange(of: voiceBotID) { stopChatSpeech() }
        .onDisappear(perform: stopVoicePreview)
    }

    private var chatVoicePicker: some View {
        let personal = LocalSpeechVoice.personalVoices
        let system = LocalSpeechVoice.options(language: preferredVoiceLanguage)
        let selected = Binding(get: { preferredVoiceID }, set: { preferredVoiceID = $0 })
        return Picker("Telefonstemme", selection: selected) {
            Text("Bedste tilgængelige").tag("")
            DownloadedVoiceOptions(selection: preferredVoiceID)
            if !preferredVoiceID.isEmpty, DownloadedAgentVoice.selected(preferredVoiceID) == nil, !(personal + system).contains(where: { $0.identifier == preferredVoiceID }) {
                Text("Din gemte stemme mangler på telefonen").tag(preferredVoiceID)
            }
            if !personal.isEmpty {
                Section("Personlige stemmer") {
                    ForEach(personal, id: \.identifier) { voice in Text(LocalSpeechVoice.label(voice)).tag(voice.identifier) }
                }
            }
            Section("Stemmer på iPhone") {
                ForEach(system, id: \.identifier) { voice in Text(LocalSpeechVoice.label(voice)).tag(voice.identifier) }
            }
        }
    }

    func speak(_ text: String, turnID: UUID) {
        guard chatScenePhase == .active, !dictation.active,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let spoken = LocalSpeechVoice.replyText(text)
        let (_, rate) = chatSpeechVoice
        let replyLanguage = configuredReplySpeechLanguage ?? LocalSpeechVoice.detectedReplyLanguage(spoken)
        let playbackVoice = chatPlaybackVoice(language: replyLanguage)
        playChatSpeech(spoken, voice: playbackVoice, rate: rate, as: .reply(turnID))
    }

    private var selectedVoiceBot: VillageBot? { voiceBots.first { $0.id.uuidString == voiceBotID } }

    private var selectedOfflineVoice: DownloadedAgentVoice? {
        DownloadedAgentVoice.selected(selectedVoiceBot.map { AgentVoiceSelection.identifier(for: $0) } ?? preferredVoiceID)
    }

    private var selectedPCVoice: AgentPCVoice? {
        selectedVoiceBot.flatMap { AgentPCVoice(rawValue: AgentVoiceSelection.identifier(for: $0)) }
    }

    var activeChatPlayback: SpeechBox.Playback? {
        chatPCSpeech.playing || chatPCSpeech.loading ? chatPCPlayback : speechBox.playback
    }

    func stopChatSpeech() {
        chatPCPlayback = nil
        chatPCSpeech.stop()
        speechBox.stop()
    }

    private var chatSpeechVoice: (AVSpeechSynthesisVoice?, Double) {
        let bot = selectedVoiceBot
        let voice = chatPlaybackVoice(language: nil)
        return (voice, bot.map { $0.voiceRate ?? 1 } ?? preferredVoiceRate)
    }

    private func chatPlaybackVoice(language: String?) -> AVSpeechSynthesisVoice? {
        let bot = selectedVoiceBot
        let identifier = bot.map { AgentVoiceSelection.identifier(for: $0) } ?? preferredVoiceID
        return AgentVoiceSelection.resolve(identifier: identifier,
                                           language: language ?? bot?.language ?? preferredVoiceLanguage)
    }

    private var configuredReplySpeechLanguage: String? {
        switch aiLanguage {
        case "Dansk": "da-DK"
        case "Engelsk": "en-US"
        default: nil
        }
    }

    private func toggleVoicePreview() {
        if activeChatPlayback == .preview { stopChatSpeech(); return }
        dictation.stop()
        let (_, rate) = chatSpeechVoice
        let playbackVoice = chatPlaybackVoice(language: configuredReplySpeechLanguage)
        let sampleLanguage = selectedPCVoice?.language ?? playbackVoice?.language ?? selectedOfflineVoice?.fixedLanguage ?? configuredReplySpeechLanguage ?? preferredVoiceLanguage
        let sample = LocalSpeechVoice.previewSentence(language: sampleLanguage)
        playChatSpeech(sample, voice: playbackVoice, rate: rate, as: .preview)
    }

    private func stopVoicePreview() {
        if activeChatPlayback == .preview { stopChatSpeech() }
    }

    private func playChatSpeech(_ text: String, voice: AVSpeechSynthesisVoice?, rate: Double, as playback: SpeechBox.Playback) {
        stopChatSpeech()
        if let local = selectedOfflineVoice {
            chatPCPlayback = playback
            chatPCSpeech.playDownloaded(text: text, voice: local, agentID: selectedVoiceBot?.id,
                                       language: configuredReplySpeechLanguage ?? LocalSpeechVoice.detectedReplyLanguage(text) ?? local.fixedLanguage ?? preferredVoiceLanguage, rate: rate)
            return
        }
        if let bot = selectedVoiceBot, let pcVoice = selectedPCVoice {
            guard let pc = api as? LiveAPI else { chatNotice = "Forbind PC’en for at høre agentens valgte stemme."; return }
            chatPCPlayback = playback
            chatPCSpeech.playAgentVoice(text: text, voice: pcVoice, agentID: bot.id, pc: pc)
            return
        }
        guard let voice else { chatNotice = AgentVoiceSelection.unavailable; return }
        let agentID: UUID?
        if case .reply = playback { agentID = selectedVoiceBot?.id }
        else { agentID = nil }
        speechBox.play(LocalSpeechVoice.utterance(text, voice: voice, rate: rate), as: playback, agentID: agentID)
    }
}

private struct ChatSampleMeter: View {
    let sample: GGUFPhoneRuntime.Profile
    @State private var details = false
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.fadedPalette) private var palette
    var body: some View {
        Button { details = true } label: {
            HStack(spacing: 5) {
                if !size.isAccessibilitySize && sample.tokensPerSecond.isFinite && sample.tokensPerSecond > 0 {
                    HStack(spacing: 2) {
                        Image(systemName: "bolt.fill")
                        Text("\(sample.tokensPerSecond, format: .number.precision(.fractionLength(0...1))) tok/s")
                    }.font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.75)
                }
                if let count = sample.usedTokens, sample.contextTokens > 0 {
                    let fraction = min(1, max(0, Double(count) / Double(sample.contextTokens)))
                    ZStack {
                        Circle().stroke(palette.cyan.opacity(0.18), lineWidth: 3)
                        Circle().trim(from: 0, to: CGFloat(fraction))
                            .stroke(palette.cyan, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        // Temaets egen tekstfarve: i faded er den næsten
                        // hvid som før; i lyse temaer er den mørk og læsbar.
                        Text(fraction, format: .percent.precision(.fractionLength(0)))
                            .font(.system(size: 10, weight: .bold)).foregroundStyle(palette.text)
                    }.frame(width: 31, height: 31)
                } else if size.isAccessibilitySize { Image(systemName: "bolt.fill") }
            }.foregroundStyle(palette.cyan).frame(minWidth: 44, minHeight: 44)
        }.buttonStyle(.plain).accessibilityLabel("Vis seneste måling for modellen")
        .alert("Seneste måling på iPhone", isPresented: $details) {
            Button("Luk", role: .cancel) {}
        } message: {
            let usage = sample.usedTokens.map { "\nTekstplads brugt af input og svar: \($0) af \(sample.contextTokens) tokens." } ?? ""
            let speed = sample.tokensPerSecond.isFinite && sample.tokensPerSecond > 0
                ? "\n\(sample.tokensPerSecond.formatted(.number.precision(.fractionLength(1)))) tokens i sekundet." : ""
            Text("\(sample.measuredAt.formatted())\(speed)\(usage)")
        }
    }
}

struct ChatResponseDepthButton: View {
    @Binding var effort: ChatEffort
    // Én dybdestyring overalt (composer, værktøjspanelet og modelvælgeren):
    // altid de samme tre valg med de samme navne — Øko/Auto/Dyb.
    // En gemt værdi uden for de tre (simple/thorough/maximum, sat før
    // foreningen) medtages i menuen med sit rigtige navn, så vælgeren viser
    // den ærligt i stedet for at lade som om den er en af de tre. Den gemte
    // værdi ændres aldrig af visningen — kun af brugerens eget valg.
    private var levels: [ChatEffort] {
        ChatEffort.allCases.filter { $0 == .quick || $0 == .automatic || $0 == .deep || $0 == effort }
    }
    static func choiceTitle(_ mode: ChatEffort) -> String {
        mode == .quick ? "Øko" : mode.title
    }
    private func label(_ mode: ChatEffort) -> String {
        Self.choiceTitle(mode)
    }
    @Environment(\.fadedPalette) private var palette
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        Menu {
            Section("Effektivitet · svarniveau") {
                ForEach(levels, id: \.self) { mode in
                    Button { effort = mode } label: {
                        Label(label(mode), systemImage: mode == effort ? "checkmark" : mode.symbol)
                        Text(mode.hint)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: palette.theme == .faded ? "slider.horizontal.3" : effort.symbol)
                    .foregroundStyle(palette.theme == .faded ? palette.cyan : palette.text)
                if !size.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 1) {
                        if palette.theme != .faded { Text("Effektivitet").font(.caption2.weight(.medium)).foregroundStyle(palette.secondary) }
                        Text(label(effort)).font(.caption.weight(.semibold))
                    }
                    .lineLimit(1)
                }
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .foregroundStyle(palette.text).padding(.horizontal, 10)
            .frame(minWidth: 44, minHeight: 40)
            .background(palette.theme == .faded ? palette.cyan.opacity(0.09) : palette.iris.opacity(0.15), in: RoundedRectangle(cornerRadius: 13))
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Effektivitet og svarniveau").accessibilityValue(label(effort))
        .accessibilityHint(effort.hint)
    }
}

// Adapted from Kilde/SwiftUI/ChatComposer.swift ReplyExcerpt. Show the complete
// excerpt and the destination before a user chooses to send or remove it.
private struct ChatExcerptChip: View {
    let title: String
    let icon: String
    let excerpt: String
    let destination: String?
    let remove: () -> Void
    @State private var inspecting = false
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        HStack(spacing: 4) {
            Button { inspecting = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title + (destination.map { " · " + $0 } ?? "")).font(.caption.weight(.semibold))
                        Text(verbatim: String(excerpt.prefix(80))).lineLimit(1).font(.caption).foregroundStyle(palette.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityHint("Vis hele teksten, der følger med beskeden.")
            Button { remove() } label: {
                Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("Fjern " + title.lowercased())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $inspecting) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let destination { Label("Valgt til " + destination, systemImage: icon).font(.headline) }
                        Text(verbatim: excerpt).textSelection(.enabled)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding()
                }
                .background { FadedBackground() }
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { inspecting = false } } }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

private struct ChatPhoneContextButton: View {
    let onOpen: () -> Void
    let onChooseNote: ((String) -> Void)?
    @State private var presenting = false

    var body: some View {
        Button {
            onOpen()
            presenting = true
        } label: {
            Label("Kontekst fra iPhone", systemImage: "cable.connector")
                .labelStyle(.iconOnly)
                .frame(width: 38, height: 38)
                .fadedGlassSurface()
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Åbner Apple-forbindelser, Fotos og Filer.")
        .sheet(isPresented: $presenting) {
            NavigationStack {
                ConnectionsView(title: "iPhone-kontekst", onChooseNote: chooseAndDismiss)
                    .toolbar { Button("Luk") { presenting = false } }
            }
        }
    }

    private var chooseAndDismiss: ((String) -> Void)? {
        guard let onChooseNote else { return nil }
        return { excerpt in
            onChooseNote(excerpt)
            presenting = false
        }
    }
}

@MainActor private struct BlindVoiceTestView: View {
    let language: String
    let onChoose: (String) -> Void
    @StateObject private var speech = SpeechBox()
    @State private var candidates: [AVSpeechSynthesisVoice] = []
    @State private var playing: String?
    @State private var chosen: AVSpeechSynthesisVoice?

    var body: some View {
        List {
            Section {
                Text(LocalSpeechVoice.previewSentence(language: language))
                    .foregroundStyle(.secondary)
                ForEach(Array(candidates.enumerated()), id: \.element.identifier) { index, voice in
                    HStack {
                        Button(playing == voice.identifier ? "Stop prøve \(index + 1)" : "Prøve \(index + 1)",
                               systemImage: playing == voice.identifier ? "stop.circle" : "play.circle") {
                            play(voice)
                        }
                        .buttonStyle(.borderless)
                        Spacer()
                        Button("Vælg prøve \(index + 1)", systemImage: "checkmark.circle") {
                            chosen = voice
                            onChoose(voice.identifier)
                        }
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                        .buttonStyle(.borderless)
                    }
                }
                if candidates.count < 3 {
                    Text(LocalSpeechVoice.downloadHint)
                        .foregroundStyle(.secondary)
                }
            }.museRowSurface()
            if let chosen {
                Section("Dit valg") {
                    LabeledContent("Stemme", value: chosen.name)
                }
            }
        }.musePageSurface()
        .navigationTitle("Blind stemmetest")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if candidates.isEmpty {
                candidates = Array(LocalSpeechVoice.options(language: language).prefix(3)).shuffled()
            }
        }
        .onChange(of: speech.playback) { if speech.playback == nil { playing = nil } }
        .onDisappear { speech.stop() }
    }

    private func play(_ voice: AVSpeechSynthesisVoice) {
        if playing == voice.identifier {
            speech.stop()
        } else {
            playing = voice.identifier
            let text = LocalSpeechVoice.previewSentence(language: voice.language)
            speech.play(LocalSpeechVoice.utterance(text, voice: voice, rate: 1), as: .preview)
        }
    }
}
