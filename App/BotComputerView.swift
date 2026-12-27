import ImageIO
import Observation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor struct BotComputerView: View {
    let bot: VillageBot
    let roster: [VillageBot]
    let api: LiveAPI?
    var initialPrompt = ""
    var demo = false
    var startsOnPhone = false
    var offeredDraft = ""
    var suggestedRecipient: UUID? = nil
    var transferSummary: String? = nil
    var clearTransfer: () -> Void = {}
    var onFileShared: (UUID, UUID, UUID) -> Void = { _, _, _ in }

    // The identity boundary must surround the state owner, not its ScrollView.
    // A changed PC connection preserves the same bot’s unsent iPhone text.
    var body: some View {
        if demo {
            ContentUnavailableView("Demo", systemImage: "lock", description: Text("Gå tilbage til dine egne AI’er for at åbne deres computere."))
        } else {
            BotComputerDesk(bot: bot, roster: roster, api: api, initialPrompt: initialPrompt,
                            startsOnPhone: startsOnPhone, offeredDraft: offeredDraft, suggestedRecipient: suggestedRecipient, transferSummary: transferSummary, clearTransfer: clearTransfer, onFileShared: onFileShared)
                .id(bot.id)
        }
    }
}

@MainActor struct BotComputerDesk: View {
    let bot: VillageBot
    let roster: [VillageBot]
    let api: LiveAPI?
    let initialPrompt: String
    let startsOnPhone: Bool
    let offeredDraft: String
    var suggestedRecipient: UUID? = nil
    var transferSummary: String? = nil
    var clearTransfer: () -> Void = {}
    let onFileShared: (UUID, UUID, UUID) -> Void
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.fadedPalette) var palette
    @State var store = BotComputerStore()
    @State var prompt = ""
    @State var acceptedHandoff = false
    @State private var showsPC = false
    @State private var confirmPowerOff = false
    @State var showArchivedJobs = false
    @State var jobQuery = ""
    @State var sourceFile: UUID?
    @State var remoteText = ""
    @State var importFile = false
    @State var openedFile: BotComputerFile?
    @State var sharedFile: BotComputerFile?
    @State var removingItem: BotComputerRemoval?
    @State private var phoneDraft = ""
    @State var showRecipients = false
    @State var showVaultAccess = false
    @State var showPCServices = false
    @State var showWebSearch = false
    @State var showEverydayTools = false
    @State var showMailbox = false
    @State var showPhoneWorkspace = false
    @State private var workspaceUsesPC = false
    @State var pendingWorkspaceDocument: AgentDocument?
    @State var chatDocument: AgentDocument?
    @State var taskContext: String?
    @State var phoneKind: BotPhoneActionKind?
    @State var webSearch = false
    @State var taskModel: String?
    @State var reviewingPhoneJob: BotComputerJob?
    @AppStorage("fadedai.phone-job.applied") var appliedPhoneJobs = ""

    var client: BotComputerClient? { api.map { BotComputerClient(api: $0, botID: bot.id) } }
    var otherBots: [VillageBot] {
        let eligible = roster.filter { $0.id != bot.id }
        guard let suggestedRecipient, let first = eligible.first(where: { $0.id == suggestedRecipient }) else { return eligible }
        return [first] + eligible.filter { $0.id != suggestedRecipient }
    }
    var cleanPrompt: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var deskID: String { bot.id.uuidString + ":" + (client?.api.queueTargetID ?? "") }
    private var phoneHandoff: Bool {
        startsOnPhone || client == nil || ChatInstagramPolicy.request(initialPrompt) != nil
    }
    var monitorID: String { deskID + ":" + String(scenePhase == .active && showsPC) }
    var desktopTint: Color {
        switch bot.color {
        case "Grøn": palette.green
        case "Lilla": palette.purple
        default: palette.cyan
        }
    }

    var body: some View {
        pcServiceSheets
            .safeAreaInset(edge: .top) {
                if let transferSummary {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(transferSummary).font(.headline)
                        Text("Vælg en fil. Du bekræfter modtageren i næste trin.").font(.caption)
                        HStack {
                            Menu("Vælg fil til deling") {
                                ForEach(store.files) { file in
                                    Button(file.name) {
                                        sharedFile = file
                                        showRecipients = true
                                    }
                                }
                            }.disabled(client == nil || store.busy || !store.canSend || store.files.isEmpty || otherBots.isEmpty)
                            Button("Fjern forslag") { clearTransfer() }
                        }
                        if client == nil { Text("Forbind til din PC for at dele.") }
                        else if store.loadedCatalog && store.files.isEmpty { Text("Ingen filer i dette arbejdsrum.") }
                    }.padding().background(.regularMaterial)
                }
            }
            .confirmationDialog("Slet hos \(bot.name) på PC’en?",
                isPresented: Binding(get: { removingItem != nil }, set: { if !$0 { removingItem = nil } }),
                titleVisibility: .visible, presenting: removingItem) { item in
                    Button(item.kind == .job ? "Slet opgave og resultat" : "Slet PC-kopi", role: .destructive) {
                        if let client {
                            Task {
                                if await store.remove(item, client: client) {
                                    if sourceFile == item.id { sourceFile = nil; store.forgetDraft() }
                                    await store.refresh(client)
                                }
                            }
                        }
                    }
                } message: { item in
                    Text(item.title + "\n" + (item.kind == .job ?
                        "PC-opgaven og dens resultatfil slettes. En evt. kildefil, kopier og handlinger på iPhone bevares." :
                        "Filen fjernes fra denne bots PC-arbejdsrum og skrivebord. Originaler, delte kopier og tidligere svar bevares."))
                }
            .confirmationDialog("Stop \(bot.name)s PC-skrivebord?", isPresented: $confirmPowerOff,
                                titleVisibility: .visible) {
                if let client {
                    Button("Stop skrivebord og PC-opgaver", role: .destructive) {
                        Task { await store.changePower(start: false, client: client) }
                    }
                }
                Button("Fortryd", role: .cancel) {}
            } message: {
                Text("Alle igangværende og ventende PC-opgaver for denne agent annulleres. Arbejdet på din iPhone fortsætter.")
            }
            .sheet(isPresented: $showEverydayTools) { everydayToolsSheet }
            .sheet(item: $reviewingPhoneJob) { job in
                if let action = job.phoneAction {
                    BotPhoneActionReview(action: action, jobID: job.id, botName: bot.name) {
                        var keys = appliedPhoneJobs.split(separator: ",").map(String.init)
                        let key = job.id.uuidString
                        if !keys.contains(key) { keys.append(key) }
                        appliedPhoneJobs = keys.suffix(500).joined(separator: ",")
                    }
                }
            }
            .confirmationDialog("Del med en anden bot", isPresented: $showRecipients, presenting: sharedFile) { file in
                ForEach(otherBots) { recipient in
                        Button((recipient.id == suggestedRecipient ? "Foreslået · " : "") + "Del med \(recipient.name) · \(recipient.id.uuidString.prefix(6))") {
                        if let client {
                            Task {
                                if let copy = await store.share(file, with: recipient, client: client) {
                                    clearTransfer()
                                    onFileShared(bot.id, recipient.id, copy.id)
                                }
                            }
                        }
                    }
                }
            } message: { file in
                Text("Modtageren får en kopi af \(file.name) i sit eget arbejdsrum.")
            }
    }

    private var computerPage: some View {
        ScrollView(.vertical, showsIndicators: true) {
            computerContent
        }
        .background {
            ZStack {
                FadedBackground()
                LinearGradient(colors: [desktopTint.opacity(0.22), .clear],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }.ignoresSafeArea()
        }
        .foregroundStyle(palette.text)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Computer · \(bot.name)")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            if showsPC, let client { await store.refresh(client) }
        }
    }

    private var monitoredComputer: some View {
        computerPage
        .task(id: monitorID) {
            if !acceptedHandoff {
                prompt = phoneHandoff ? "" : initialPrompt
                phoneDraft = phoneHandoff ? initialPrompt : ""
                acceptedHandoff = true
                if !prompt.isEmpty, !showsPC { showsPC = true; return }
            }
            store.selectConnection(client?.api.queueTargetID, owner: bot.id)
            guard let client, scenePhase == .active, showsPC else {
                store.leaveDesktop()
                return
            }
            await store.monitor(client)
        }
        .onChange(of: deskID) {
            store.selectConnection(client?.api.queueTargetID, owner: bot.id)
            confirmPowerOff = false
            if client == nil { showsPC = false }
            showArchivedJobs = false
            jobQuery = ""
            sourceFile = nil
            taskContext = nil
            prompt = ""
            remoteText = ""
            openedFile = nil
            sharedFile = nil
            showRecipients = false
            removingItem = nil
            showVaultAccess = false
            showPCServices = false
            showWebSearch = false
            showEverydayTools = false
            showMailbox = false
            importFile = false
            if workspaceUsesPC { showPhoneWorkspace = false }
            phoneKind = nil
            webSearch = false
            taskModel = nil
            reviewingPhoneJob = nil
        }
        .onChange(of: showsPC) { _, visible in
            if !visible { store.leaveDesktop(); remoteText = "" }
        }
        .onDisappear { store.leaveDesktop() }
        .onChange(of: store.status?.taskModels, initial: true) {
            guard taskModel == nil,
                  let saved = UserDefaults.standard.string(forKey: PhoneModels.agentPCModelKey(bot.id)),
                  store.status?.taskModels?.contains(saved) == true else { return }
            taskModel = saved
        }
    }

    private var workspaceSheets: some View {
        monitoredComputer
        .fileImporter(isPresented: $importFile, allowedContentTypes: [.plainText], onCompletion: importText)
        .sheet(isPresented: $showPhoneWorkspace, onDismiss: {
            chatDocument = pendingWorkspaceDocument
            pendingWorkspaceDocument = nil
        }) {
            AgentWorkspaceView(bot: bot, api: workspaceUsesPC ? api : nil, model: PhoneModels.readyTextModel(for: bot.id),
                               initialKind: workspaceUsesPC ? .computer : nil,
                               initialPrompt: workspaceUsesPC ? "" : phoneDraft, useFile: openWorkspaceDocument)
        }
        .sheet(item: $chatDocument) { document in
            AgentPhoneChat(bot: bot, api: api, startsOnPhone: true,
                           sharedAttachment: .init(document: document, onUse: {}))
        }
        .sheet(item: $openedFile) { file in
            if let client { BotComputerFileView(file: file, client: client) }
        }
    }

    private func openWorkspaceDocument(_ document: AgentDocument) {
        pendingWorkspaceDocument = document
        showPhoneWorkspace = false
    }

    private var pcServiceSheets: some View {
        workspaceSheets
        .sheet(isPresented: $showVaultAccess) {
            if let client {
                VaultJobAccessView(botName: bot.name) { text in
                    attachLookup(text, client: client)
                }
            }
        }
        .sheet(isPresented: $showMailbox) {
            if let client {
                NavigationStack {
                    BotMailView(api: client.api, bot: bot) { content in
                        if attachLookup(content, client: client) {
                            showMailbox = false
                            return true
                        }
                        return false
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Luk") { showMailbox = false } }
                    }
                }
            }
        }
        .sheet(isPresented: $showPCServices) {
            if let client {
                NavigationStack {
                    PCServicesView(api: client.api, onUse: { attachLookup($0, client: client) })
                }
            }
        }
        .sheet(isPresented: $showWebSearch) {
            if let client {
                NavigationStack {
                    PCServiceLookupView(api: client.api, service: .web) { text in
                        guard attachLookup(text, client: client) else { return false }
                        showWebSearch = false
                        return true
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Luk") { showWebSearch = false } }
                    }
                }
            }
        }
    }

    var computerContent: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.action) {
            statusCard
            if showsPC, store.status?.status == .running {
                // Slutgennemgang punkt 4 (PC-1): bottens eget PC-skrivebord
                // kører — samme bot og samme bot-scopede status, som resten
                // af skærmen viser. Boblen forsvinder, når status skifter.
                FadedStatusBubble(status: "Kører på PC’en", tone: .pc, bot: bot)
            }
            if showsPC, client == nil {
                // Offline-tone (Plan 11, chat-runden): client == nil er
                // skærmens eget, reelle offline-signal — samme signal som
                // vælgeren nedenfor viser som "PC · offline", og som kortet
                // "PC’en er ikke tilsluttet" bygger på. Tonen .offline vises
                // her kun som tekst + zzz-ikon i appen. Maskottens
                // sovende-tilstand på Dynamic Island er IKKE koblet:
                // ContentState har intet maskot-tilstandsfelt, så ingen
                // figur sover på Island endnu (Codex-opgave, se Plan11/Chat/08).
                FadedStatusBubble(status: "PC offline", tone: .offline, bot: bot)
            }
            if showsPC {
                if let client {
                    pcPower(client)
                    desktop(client)
                    jobBoard(client)
                    jobs(client)
                    files(client)
                } else {
                    FadedCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("PC’en er ikke tilsluttet", systemImage: "desktopcomputer").font(.headline)
                            FadedDetailText("Forbind din PC for at åbne agentens fjernskrivebord. Linux og dit lokale arbejdsrum er tilgængelige på iPhone.")
                            FadedSecondaryButton("Tilbage til iPhone", icon: "iphone") { showsPC = false }
                        }
                    }
                }
            } else {
                PhoneAgentComputerPanel(bot: bot, api: api, request: $phoneDraft)
                    .id(bot.id)
                MusePanel("Personligt rum", icon: "lock.shield") {
                    VillagePixelImage(name: "room-" + VillageAssets.newArtName(name: bot.name, id: bot.id.uuidString),
                                      folder: "new")
                        .frame(height: 112).frame(maxWidth: .infinity)
                        .clipShape(.rect(cornerRadius: 18))
                }
            }
        }
        .padding(FadedSpacing.edge)
        .frame(maxWidth: 700)
        .frame(maxWidth: .infinity)
    }

    var everydayToolsSheet: some View {
        let phoneDraft: ((BotPhoneActionKind) -> Void)?
        if store.status?.phoneActions == true {
            phoneDraft = { kind in preparePhoneTask(kind) }
        } else {
            phoneDraft = nil
        }
        let researchDraft: (() -> Void)?
        if canPrepareResearch {
            researchDraft = { prepareResearch() }
        } else {
            researchDraft = nil
        }
        let tools = EverydayToolsView(
            api: api,
            draftTitle: "Brug i opgaven",
            onPhoneDraft: phoneDraft,
            onResearchDraft: researchDraft,
            onDraft: insertEverydayDraft
        )

        return NavigationStack {
            tools.toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Luk") { showEverydayTools = false } }
            }
        }
    }

    func insertEverydayDraft(_ text: String) -> Bool {
        guard !store.busy, let updated = EverydayDraft.appending(text, to: prompt, limit: 2_000) else {
            return false
        }
        prompt = updated
        showEverydayTools = false
        return true
    }

    var statusCard: some View {
        FadedCard(accent: desktopTint) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: FadedSpacing.m) {
                    VillageBotAvatar(bot: bot, size: 76, radius: 18)
                    VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                        Text(VillageDeskIdentity.title(for: bot, in: roster))
                            .font(FadedTypography.section).accessibilityAddTraits(.isHeader)
                        Label(showsPC ? "Windows" : "På iPhone · Privat", systemImage: showsPC ? "desktopcomputer" : "lock")
                            .font(.subheadline).foregroundStyle(palette.cyan)
                        if let specialty = bot.specialty, !specialty.isEmpty {
                            FadedDetailText(specialty)
                        }
                    }
                    Spacer()
                    Menu("Bottens indstillinger", systemImage: "ellipsis.circle") {
                        Button("Kopiér bot-id", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = bot.id.uuidString.lowercased()
                        }
                    }
                    .labelStyle(.iconOnly)
                }
                Picker("Vælg arbejdsrum", selection: $showsPC) {
                    Text("iPhone").tag(false)
                    Text(client == nil ? "PC · offline" : "PC").tag(true)
                }.pickerStyle(.segmented)
                if !offeredDraft.isEmpty && (showsPC ? prompt.isEmpty && client != nil : phoneDraft.isEmpty) {
                    Button("Kopiér kladden fra Chat", systemImage: "doc.on.clipboard") {
                        if showsPC { prompt = offeredDraft } else { phoneDraft = offeredDraft }
                    }.frame(minHeight: 44)
                }
                if showsPC && client != nil && prompt.isEmpty && !phoneDraft.isEmpty {
                    Button("Kopiér kladdeteksten fra iPhone", systemImage: "doc.on.doc") {
                        prompt = phoneDraft
                    }.frame(minHeight: 44)
                } else if !showsPC && phoneDraft.isEmpty && !prompt.isEmpty {
                    Button("Kopiér kladdeteksten fra PC", systemImage: "doc.on.doc") {
                        phoneDraft = prompt
                    }.frame(minHeight: 44)
                }
                if !showsPC {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) { deskLinks.fixedSize(horizontal: true, vertical: false) }
                        VStack(alignment: .leading) { deskLinks }
                    }.font(.subheadline.weight(.semibold)).tint(palette.iris)
                        .frame(maxWidth: .infinity).padding(.horizontal, 6).fadedGlassSurface(radius: 16)
                    FadedSecondaryButton("Åbn arbejdsrum på iPhone", icon: "iphone") {
                        workspaceUsesPC = false
                        showPhoneWorkspace = true
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) { quickLinks.fixedSize(horizontal: true, vertical: false) }
                        VStack(alignment: .leading, spacing: 4) { quickLinks }
                    }
                }
            }
        }
    }

    @ViewBuilder private var deskLinks: some View {
        NavigationLink {
            AgentWorkspaceView(bot: bot, api: nil, model: PhoneModels.readyTextModel(for: bot.id), startsWithFiles: true)
        } label: { Label("Filer", systemImage: "folder").frame(minHeight: 44) }
        NavigationLink {
            PhoneAgentTasksView(owner: bot.id, api: api)
        } label: { Label("Opgaver", systemImage: "checklist").frame(minHeight: 44) }
        NavigationLink {
            AgentPhoneChat(bot: bot, api: api, startsOnPhone: true).id(bot.id)
        } label: { Label("Samtaler", systemImage: "bubble.left").frame(minHeight: 44) }
    }

    @ViewBuilder private var quickLinks: some View {
        NavigationLink {
            AgentLocalCodeView(bot: bot, model: PhoneModels.readyTextModel(for: bot.id),
                               linux: true, embeddedInNavigation: true)
        } label: {
            Label("Linux på iPhone", systemImage: "terminal").frame(minHeight: 44)
        }
        if bot.id != VillageBot.lumiID && bot.id != ChatView.mainPreferenceOwnerID {
            NavigationLink {
                AgentPhoneChat(bot: bot, api: api, startsOnPhone: true,
                               instagramPrompt: "Lav et Instagram-opslag").id(bot.id)
            } label: {
                Label("Instagram", systemImage: "photo.badge.plus").frame(minHeight: 44)
            }.accessibilityHint("Åbn en kladde til gennemgang og godkendelse.")
        }
    }

    private func pcPower(_ client: BotComputerClient) -> some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 12) {
                Label("Agentens skrivebord på PC", systemImage: "desktopcomputer").font(.headline)
                Button("Kladder og PC-svar fra arbejdsrummet", systemImage: "tray.full") {
                    workspaceUsesPC = true
                    showPhoneWorkspace = true
                }.frame(minHeight: 44)
                if let status = store.status {
                    Text(status.status.title).font(.subheadline.weight(.semibold))
                    if let message = status.message { FadedDetailText(message) }
                    if status.status == .running {
                        Button("Stop skrivebord", systemImage: "stop.circle", role: .destructive) { confirmPowerOff = true }
                            .frame(minHeight: 44).disabled(store.busy)
                    } else if status.status == .stopped {
                        FadedSecondaryButton("Start skrivebord", icon: "power") {
                            Task { await store.changePower(start: true, client: client) }
                        }.disabled(store.busy)
                    }
                } else if let message = store.connectionError {
                    FadedDetailText(message)
                    FadedSecondaryButton("Tjek igen", icon: "arrow.clockwise") {
                        Task { await store.refresh(client) }
                    }.disabled(store.busy)
                } else { ProgressView("Tjekker PC’en…") }
                if let message = store.feedback { FadedDetailText(message) }
            }
        }
    }

    @ViewBuilder func desktop(_ client: BotComputerClient) -> some View {
        if store.status?.status == .running {
            FadedCard {
                VStack(alignment: .leading, spacing: 12) {
                    FadedSectionLabel("Skrivebord")
                    if store.watching {
                        desktopContents(client)
                    } else {
                        FadedSecondaryButton("Se live", icon: "eye") { store.watching = true }
                    }
                }
            }
        }
    }

    @ViewBuilder func desktopContents(_ client: BotComputerClient) -> some View {
        if let frame = store.frame {
            BotDesktopSurface(frame: frame, takingControl: store.controlling) { input in
                Task { await store.send(input, client: client) }
            }
            .overlay(alignment: .topTrailing) {
                Button { store.leaveDesktop() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44).fadedGlassSurface()
                }
                .buttonStyle(.plain).accessibilityLabel("Luk livevisning").padding(8)
            }
            Toggle("Overtag styring", isOn: Binding(get: { store.controlling }, set: { store.controlling = $0 }))
                .disabled(store.screenError != nil)
            if store.controlling { inputControls(client) }
        } else if store.screenError == nil {
            ProgressView("Henter skrivebord…")
        }
        if let message = store.screenError { Text(message).foregroundStyle(palette.secondary) }
        if store.frame == nil {
            FadedSecondaryButton("Luk livevisning", icon: "eye.slash") { store.leaveDesktop() }
        }
    }

    func inputControls(_ client: BotComputerClient) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Skriv på skrivebordet", text: $remoteText)
                .textFieldStyle(.fadedTask)
                .submitLabel(.send)
                .onSubmit { sendRemoteText(client) }
            FadedSecondaryButton("Send tekst", icon: "keyboard") { sendRemoteText(client) }
                .disabled(remoteText.isEmpty || remoteText.unicodeScalars.count > 500 || store.busy)
            ViewThatFits(in: .horizontal) {
                HStack { desktopKeys(client) }
                VStack(alignment: .leading) { desktopKeys(client) }
            }
            if let frame = store.frame {
                HStack {
                    scrollButton("Rul op", icon: "arrow.up", direction: -3, frame: frame, client: client)
                    scrollButton("Rul ned", icon: "arrow.down", direction: 3, frame: frame, client: client)
                }
            }
        }
    }

    func scrollButton(_ title: String, icon: String, direction: Int,
                              frame: BotDesktopImage, client: BotComputerClient) -> some View {
        FadedSecondaryButton(title, icon: icon) {
            Task {
                await store.send(.scroll(x: frame.width / 2, y: frame.height / 2, dx: 0, dy: direction), client: client)
            }
        }
        .disabled(store.busy)
    }

    @ViewBuilder func desktopKeys(_ client: BotComputerClient) -> some View {
        ForEach(["Enter", "Tab", "Escape", "BackSpace"], id: \.self) { key in
            FadedSecondaryButton(key) {
                Task { await store.send(.key(key), client: client) }
            }
            .disabled(store.busy)
        }
    }

    func sendRemoteText(_ client: BotComputerClient) {
        guard !remoteText.isEmpty, remoteText.unicodeScalars.count <= 500 else { return }
        let submitted = remoteText
        Task {
            if await store.send(.text(submitted), client: client), remoteText == submitted { remoteText = "" }
        }
    }
}
