import PhotosUI
import PhoneAgentCore
import SwiftUI
import UIKit

// Adapted from Kilde/SwiftUI/AgentPicker.swift. The two paths are intentional:
// selecting an AI starts a clean workspace, voice opens that bot's own chat.
@MainActor private struct ChatAgentSelection: View {
    let bots: [VillageBot]
    let selected: UUID?
    let hasMaterial: Bool
    let select: (UUID) -> Void
    let talk: (UUID) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette

    private var matches: [VillageBot] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? bots : bots.filter { $0.name.localizedStandardContains(term) }
    }

    private func label(for bot: VillageBot) -> String {
        bots.contains { $0.id != bot.id && $0.name == bot.name }
            ? "\(bot.name) · \(bot.id.uuidString.prefix(6))" : bot.name
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(hasMaterial ? "Fjern vedhæftninger, før du skifter AI." :
                        "Når du vælger en anden AI, starter en ny samtale. Din nuværende kladde bliver hos den oprindelige AI.")
                        .font(.footnote).foregroundStyle(palette.secondary)
                    ForEach(matches) { bot in
                        HStack(spacing: 8) {
                            Button { select(bot.id) } label: {
                                HStack(spacing: 10) {
                                    if bot.id == ChatView.mainPreferenceOwnerID {
                                        FadedArtwork(.mark).frame(width: 36, height: 36)
                                    } else {
                                        VillageBotAvatar(bot: bot, size: 36, radius: 18)
                                    }
                                    Text(label(for: bot)).multilineTextAlignment(.leading)
                                    Spacer()
                                    if bot.id == selected { Image(systemName: "checkmark").foregroundStyle(palette.iris) }
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(hasMaterial && selected != nil && selected != bot.id)
                            .accessibilityAddTraits(bot.id == selected ? .isSelected : [])
                            if bot.id != ChatView.mainPreferenceOwnerID {
                                Button { talk(bot.id) } label: {
                                    Image(systemName: "phone").frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Åbn stemmesamtale med \(label(for: bot))")
                            }
                        }
                    }
                    if matches.isEmpty { Text("Ingen AI matcher din søgning.") }
                } footer: {
                    Text("Telefonknappen åbner AI’ens egen samtale. Vælg Stemme → Start håndfri samtale, når du er klar til at tale.")
                }
            }
            .scrollContentBackground(.hidden).background { FadedBackground() }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Søg efter AI")
            .navigationTitle("Vælg AI").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

enum ChatHubDestination: String, CaseIterable, Identifiable {
    case home, music, film, images, video, agents, village
    var id: Self { self }
    var title: String {
        switch self {
        case .home: "Hjem"
        case .music: "Musik"
        case .film: "Film"
        case .images: "Billeder"
        case .video: "Video"
        case .agents: "Agenter"
        case .village: "Landsbyen"
        }
    }
    var icon: String {
        switch self {
        case .home: "house"
        case .music: "music.note"
        case .film: "play.rectangle"
        case .images: "photo"
        case .video: "video"
        case .agents: "person.2"
        case .village: "building.2"
        }
    }
}

extension ChatView {
    var chatSidebarDestinations: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider().overlay(palette.border)
            Button {
                showHistory = false
                goBack()
            } label: {
                Label("Tilbage", systemImage: "chevron.left")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }.buttonStyle(.plain)
            MusePanel("Udforsk FadedAI", icon: "person.3.fill") {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            showHistory = false
                            showEverydayTools = true
                        } label: {
                            Label("Hverdagsværktøjer", systemImage: "wrench.and.screwdriver")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }.buttonStyle(.plain)
                        if let openDestination {
                            ForEach(ChatHubDestination.allCases) { destination in
                                Button {
                                    showHistory = false
                                    openDestination(destination)
                                } label: {
                                    Label(destination == .agents ? "Agentprofiler" : destination.title, systemImage: destination.icon)
                                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                }.buttonStyle(.plain)
                            }
                        }
                        if openPrivateStudio != nil {
                            Button {
                                showHistory = false
                                goToPrivateStudio()
                            } label: {
                                Label("Privat chat", systemImage: "lock.shield.fill")
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(maxHeight: 240)
            }.disabled(task != nil)
        }.padding(16).foregroundStyle(palette.text)
    }

    var chatOwners: [VillageBot] {
        let main = VillageBot(id: Self.mainPreferenceOwnerID, name: "FadedAI")
        return [main] + VillageBot.list(from: MigratedAppData.shared.villageBots).filter { $0.id != main.id }
    }

    var ownerNeedsSelection: Bool {
        if needsOwnerChoice { return true }
        guard let selectedTaskAgent else { return false }
        return AgentWorkProjection.availableOwner(selectedTaskAgent, main: Self.mainPreferenceOwnerID, profileIDs: chatOwners.map(\.id)) == nil
    }

    private func selectChatOwner(_ owner: UUID) {
        guard task == nil, !photoImportBusy, !dictation.active,
              chatOwners.contains(where: { $0.id == owner }) else { return }
        let changed = needsOwnerChoice || owner != preferenceOwnerID
        if changed {
            compactLocalHistory = false
            documentImportTask?.cancel(); documentImportTask = nil; removeChatDocument()
            attachedNote = nil; attachedQuote = nil; stagedPhoto = nil; imageRevision = nil
            recentPickedPhotos = []; sourceExcerpt = nil; phonePromptCache = PhonePromptCache()
        }
        selectedTaskAgent = owner == Self.mainPreferenceOwnerID ? nil : owner
        needsOwnerChoice = false
        chatNotice = nil
        save()
    }

    var chooseChatOwner: some View {
        VStack(alignment: .leading) {
            Text(needsOwnerChoice ? "Vælg, hvilken AI der skal fortsætte denne samtale." :
                    "Den tidligere AI findes ikke længere. Vælg, hvem der skal svare fremover.")
            Button("Vælg AI", systemImage: "person.crop.circle") { showConversationAgents = true }
                .frame(minHeight: 44)
        }.padding()
    }

    var chatAgentWorkspace: some View {
        let bots = chatOwners
        let selected = ownerNeedsSelection ? nil : bots.first { $0.id == preferenceOwnerID }
        return VStack(spacing: 12) {
            if let selected {
                HStack {
                    Text("Opgaver til").foregroundStyle(palette.secondary)
                    Button {
                        showConversationAgents = true
                    } label: {
                        let duplicated = bots.contains { $0.id != selected.id && $0.name == selected.name }
                        Label(duplicated ? selected.name + " · " + String(selected.id.uuidString.prefix(6)) : selected.name,
                              systemImage: "chevron.down")
                            .lineLimit(1).frame(minHeight: 44)
                    }.disabled(task != nil || photoImportBusy || dictation.active)
                    Spacer()
                }.padding(.horizontal, 16)
                BotComputerView(bot: selected, roster: bots, api: api as? LiveAPI,
                                demo: demo, startsOnPhone: true, offeredDraft: draft)
                    .id(selected.id)
            } else {
                chooseChatOwner
                Spacer()
            }
        }
    }

    var hasComposerMaterial: Bool {
        attachedNote != nil || attachedDocument != nil || attachedQuote != nil || stagedPhoto != nil ||
        imageRevision != nil || photoImportBusy || documentImportTask != nil
    }

    var conversationAgentTitle: some View {
        let title = agentMode ? "Agenter" : selectedTaskAgent.flatMap { id in
            chatOwners.first { $0.id == id }?.name
        } ?? "Chat"
        return Button {
            composerFocused = false
            showConversationAgents = true
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(palette.isDark && !agentMode && (!composerFocused || palette.theme == .faded) ? "Chat" : title)
                        .font(palette.isDark ? FadedTypography.darkPage : .title2.bold())
                        .lineLimit(chatTypeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.7)
                    if !demo && (palette.theme != .faded || agentMode) { Image(systemName: "chevron.down").font(.caption.bold()).accessibilityHidden(true) }
                }
                if palette.isDark && !agentMode && (!composerFocused || palette.theme == .faded) {
                    Text(title == "Chat" ? (palette.theme == .faded && !ownerNeedsSelection ? (statusBubbleBot?.name ?? "Young YN") : "Din AI-assistent") : title)
                        .font(.subheadline).foregroundStyle(palette.secondary)
                        .lineLimit(chatTypeSize.isAccessibilitySize ? nil : 2)
                }
            }
            .padding(.horizontal, palette.isDark ? 6 : 0)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: palette.isDark ? .leading : .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(demo || task != nil || dictation.active || photoImportBusy || documentImportTask != nil)
        .accessibilityAddTraits(.isHeader)
        .accessibilityHint(demo ? "" : "Vælg AI eller åbn en håndfri samtale.")
    }

    var conversationAgentPicker: some View {
        ChatAgentSelection(bots: chatOwners, selected: ownerNeedsSelection ? nil : preferenceOwnerID,
                           hasMaterial: hasComposerMaterial) { id in
            guard task == nil, !dictation.active, !photoImportBusy, documentImportTask == nil,
                  chatOwners.contains(where: { $0.id == id }) else { return }
            if !ownerNeedsSelection && id != preferenceOwnerID {
                guard !hasComposerMaterial else { return }
                let session = SavedAgentSession(id: UUID(), turns: [], toolSteps: [], pending: false,
                                                routeChoice: routeChoice, activeOwnerID: id)
                guard switchConversation(to: session) else { return }
            } else { selectChatOwner(id) }
            showConversationAgents = false
        } talk: { id in
            requestedVoiceBot = id
            showConversationAgents = false
        }
    }

    func openRequestedVoiceChat() {
        defer { requestedVoiceBot = nil }
        guard !demo, let id = requestedVoiceBot, id != Self.mainPreferenceOwnerID,
              task == nil, !dictation.active, let bot = chatOwners.first(where: { $0.id == id }) else { return }
        stopChatSpeech()
        voiceConversationBot = bot
    }

    func pickChatPhoto(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        let session = sessionID, owner = preferenceOwnerID
        photoImportBusy = true
        defer {
            photoImportBusy = false
            // Reopening the tray must not re-import the previous selection.
            pickedPhoto = nil
        }
        do {
            guard let input = try await item.loadTransferable(type: StudioPhotoInput.self) else { throw APIError.input }
            try Task.checkCancellation()
            guard session == sessionID, owner == preferenceOwnerID, !ownerNeedsSelection else { return }
            stagePreparedChatPhoto(input.data)
        } catch {
            if !Task.isCancelled { chatNotice = "Billedet kunne ikke åbnes. Prøv et andet foto." }
        }
    }

    func stageChatPhoto(_ data: Data) {
        guard task == nil, !photoImportBusy else { return }
        guard data.count <= 20_000_000 else { chatNotice = "Vælg et billede under 20 MB."; return }
        let session = sessionID, owner = preferenceOwnerID
        photoImportBusy = true
        Task { @MainActor in
            defer { photoImportBusy = false }
            let fitted = await Task.detached(priority: .userInitiated) { StudioPhotoInput.downsample(data) }.value
            guard session == sessionID, owner == preferenceOwnerID, !ownerNeedsSelection else { return }
            guard let fitted else { chatNotice = "Billedet kunne ikke klargøres. Prøv et andet foto."; return }
            stagePreparedChatPhoto(fitted)
        }
    }

    private func stagePreparedChatPhoto(_ data: Data) {
        guard task == nil, let preview = UIImage(data: data) else {
            chatNotice = "Billedet kunne ikke klargøres. Prøv et andet foto."; return
        }
        let photo = DroppedPhoto(data: data, preview: preview)
        stagedPhoto = photo
        // Only explicitly selected photos; never enumerate the user's photo library.
        recentPickedPhotos.removeAll { $0.data == data }
        recentPickedPhotos.insert(photo, at: 0)
        recentPickedPhotos = Array(recentPickedPhotos.prefix(3))
        showComposerTools = false
    }
}

struct ChatToolRow: View {
    @Environment(\.fadedPalette) private var palette
    let title: String
    let detail: String
    let icon: String
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3).frame(width: 28).foregroundStyle(palette.cyan)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(palette.text)
                Text(detail).font(.caption).foregroundStyle(palette.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(palette.secondary)
        }.frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle()).multilineTextAlignment(.leading)
    }
}

struct ChatAttachmentTile: View {
    @Environment(\.fadedPalette) private var palette
    let title: String
    let icon: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.title2)
            Text(title).font(.caption.weight(.semibold))
        }.frame(width: 88, height: 88).foregroundStyle(palette.text)
            .fadedGlassSurface(radius: 20)
    }
}
