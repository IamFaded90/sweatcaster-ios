import SwiftUI
import UIKit
import UniformTypeIdentifiers
import PhoneAgentCore

// Evaluate each modifier group in a separate SwiftUI body pass. Returning
// some View alone still nests every underlying type and getter at launch.
private struct LabViewLayer: View {
    let content: @MainActor () -> AnyView
    var body: some View { content() }
}

enum LabTaskAnnouncement {
    static func message(_ state: AgentRecord.State) -> String? {
        switch state {
        case .paused: return "Opgaven er sat på pause."
        case .awaitingApproval: return "Opgaven venter på din godkendelse."
        case .needsHelp: return "Opgaven kræver din hjælp."
        default: return nil
        }
    }
}

@main struct EngineLabApp: App {
    init() { LabReplyHandler.install() }
    @UIApplicationDelegateAdaptor(LabDownloadLifecycle.self) var downloadLifecycle
    var body: some Scene {
        WindowGroup { LabView() }
    }
}

private struct LabToolPreferences: View {
    @AppStorage(LabWeb.searchKey) private var search = true
    @AppStorage(LabWeb.readerKey) private var reader = true
    @AppStorage(LabWeb.calculatorKey) private var calculator = true
    @AppStorage(LabWeb.exaKey) private var exa = false
    @State private var key = ""
    @State private var hasKey = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Toggle("Websøgning", isOn: $search)
                Toggle("Læs hjemmesider", isOn: $reader)
                Toggle("Lommeregner", isOn: $calculator)
            } footer: {
                Text("Du godkender hvert opslag i chatten. Slå Læs hjemmesider til, hvis du også vil kunne få en offentlig side læst og forklaret.")
            }
            Section("Søgetjeneste") {
                Toggle("Søg uden egen nøgle", isOn: $exa)
                Text(exa ? "Exa søger på nettet for dig. Der er en grænse for, hvor mange gange du kan søge gratis." : "Brave er en anden søgetjeneste. Indsæt din personlige adgangsnøgle her. Uden en nøgle kan du stadig vælge gratis søgning i chatten.")
                    .font(.footnote).foregroundStyle(.secondary)
                if !exa {
                    SecureField(hasKey ? "Skift Brave-nøgle" : "Adgangsnøgle fra Brave", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Gem Brave-nøgle") { saveKey(key.trimmingCharacters(in: .whitespacesAndNewlines)) }
                        .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || key.utf8.count > 512)
                    if hasKey { Button("Fjern Brave-nøgle", role: .destructive) { saveKey(nil) } }
                }
                if let error { Text(error).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Værktøjer")
        .onAppear { refresh() }
    }

    private func refresh() {
        do {
            hasKey = try LabWeb.braveCredential() != nil
            error = nil
        } catch let failure {
            error = failure.localizedDescription
        }
    }

    private func saveKey(_ value: String?) {
        do {
            try LabWeb.setBraveCredential(value)
            key = ""
            refresh()
        } catch let failure {
            error = failure.localizedDescription
        }
    }
}

private struct LabPersonalNotes: View {
    @ObservedObject var chat: LabChat
    @Environment(\.dismiss) private var dismiss
    @State private var notes: String
    @State private var failed = false
    private let limit = 12_000

    init(chat: LabChat) {
        self.chat = chat
        _notes = State(initialValue: chat.directory.personalNotes ?? "")
    }

    var body: some View {
        Form {
            Section {
                TextEditor(text: $notes).frame(minHeight: 160).accessibilityLabel("Noter om mig")
            } footer: {
                Text("Skriv én note pr. linje. Sæt * foran en note for at prioritere den. Appen vælger op til fem relevante noter til et lokalt svar.")
            }
            if notes.utf16.count > limit {
                Text("Noterne fylder for meget. Forkort dem til højst \(limit) tegn.")
            }
            if failed { Text("Noterne kunne ikke gemmes. Prøv igen.") }
        }
        .navigationTitle("Husk om mig")
        .toolbar {
            Button("Gem") {
                let value = notes.trimmingCharacters(in: .whitespacesAndNewlines)
                if chat.navigate({ $0.personalNotes = value.isEmpty ? nil : value }) { dismiss() }
                else { failed = true }
            }.disabled(chat.busy || notes.utf16.count > limit)
        }
    }
}

struct LabView: View {
    @ObservedObject private var shortcutInbox = LabShortcutInbox.shared
    @StateObject private var chat = LabChat()
    @StateObject private var speech = LabSpeech()
    @State private var talking = false
    @State private var capturing = false
    private struct StudioSheet: Identifiable {
        let id = UUID()
        var text: String?
    }
    @State private var studio: StudioSheet?
    @State private var profile = false
    @State private var work = false
    @State private var homeVisible = true
    @State private var firstGreeting = true
    @State private var chatScrolled = false
    @State private var followReply = true
    @State private var scrollingManually = false
    @State private var celebration: UUID?
    @State private var turnStarted: Date?
    @StateObject private var solarLocation = LabSolarLocation()
    @AppStorage("lab.home.solarLight") private var solarLight = false
    @AppStorage("lab.home.localWeather") private var localWeather = false
    @State private var precipitation: LabPrecipitation?
    private var weatherGrid: String? {
        guard localWeather, let p = solarLocation.point else { return nil }
        return "\((p.latitude * 10).rounded() / 10),\((p.longitude * 10).rounded() / 10)"
    }
    @State private var computer = false
    @AppStorage(LabPalette.hueKey) private var themeHue = LabPalette.plum
    @State private var connections = false
    @State private var catalog = false
    @State private var cloud = false
    @State private var resultSheet:LabResultSheet?
    private enum ChatEntry: Identifiable {
        case answer(AgentRecord), media(LabSavedMedia)
        var id: UUID {
            switch self { case .answer(let row): row.id; case .media(let file): file.id }
        }
        var date: Date {
            switch self { case .answer(let row): row.created; case .media(let file): file.created }
        }
    }
    private var timeline: [ChatEntry] {
        let turns = chat.rows.map(ChatEntry.answer)
        guard !chat.media.isEmpty else { return turns }
        return (turns + chat.media.map(ChatEntry.media)).sorted { $0.date < $1.date }
    }
    @ViewBuilder private func entryView(_ entry: ChatEntry) -> some View {
        switch entry {
        case .answer(let item): row(item)
        case .media(let saved):
            if let url = chat.mediaURL(saved) {
                LabMediaCard(item:saved,file:url) { chat.deleteMedia(saved) }
            }
        }
    }
    @State private var mediaRequest: LabMediaRequest?
    @State private var privateChat = false
    private func openMedia(_ kind: LabMediaKind) {
        guard chat.bot.access.services else { chat.notice = "Tillad tjenester for denne bot først."; return }
        guard chat.attachment == nil, chat.revise == nil, chat.connection == nil, !chat.web else {
            chat.notice = "Afslut det valgte værktøj eller fjern bilaget først."
            return
        }
        composing = false
        mediaRequest = LabMediaRequest(owner:chat.bot.id,thread:chat.bot.selected,kind:kind,text:chat.draft)
    }
    @State private var shore = false
    @ScaledMetric(relativeTo: .largeTitle) private var greetingSize: CGFloat = 56
    @State private var downloads = false
    private struct WorkflowSheet: Identifiable {
        let id = UUID()
        let owner: UUID
        let thread: UUID
        let draft: String
    }
    @State private var textWorkflows: WorkflowSheet?
    private struct RoomContextSheet: Identifiable {
        let id = UUID()
        let owner: UUID
        let thread: UUID
        let botThreads: Set<UUID>
    }
    private struct ContextReview: Identifiable {
        let id = UUID()
        let thread: UUID
        let branch: UUID?
        let text: String
    }
    @State private var contextReview: ContextReview?
    @State private var roomContext: RoomContextSheet?
    private struct ServerPanel: Identifiable {
        let id = UUID()
        let owner: UUID
        let local: Bool
    }
    @State private var serverPanel: ServerPanel?
    @State private var routeChoice: ChatDestination?
    @State private var routeNext: ChatDestinationAction?

    private func finishRouteChoice() {
        defer { routeNext = nil }
        guard !chat.busy, chat.mailRequest == nil, let next = routeNext else { return }
        switch next {
        case .downloads: downloads = true
        case .profile: profile = true
        case .cloud:
            if chat.bot.access.cloud { cloud = true }
        case .pc(let local):
            guard chat.bot.access.services && chat.bot.access.cloud else { profile = true; return }
            serverPanel = ServerPanel(owner: chat.bot.id, local: local)
        }
    }
    @State private var queue = false
    @State private var image = false
    @State private var camera = false
    @State private var picker = false
    @State private var settings = false
    @State private var drawer = false
    @State private var bots = false
    @FocusState private var composing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var permission = false
    @State private var planReview = false
    @State private var reviewedDraft = ""
    @State private var reviewedThread: UUID?
    @State private var reviewedOwner: UUID?
    @State private var reviewedRoute = ""
    private var startRoute: String {
        [chat.engineLabel ?? chat.current?.chatName ?? "iPhone", chat.web ? "Web" : "", chat.connection == nil ? "" : "Valgt forbindelse", chat.attachment == nil ? "" : "Bilag"].filter { !$0.isEmpty }.joined(separator:" · ")
    }
    @State private var pendingDelete: AgentRecord?
    @State private var pendingModel: GGUFPhoneModel?
    @State private var memoryItem: AgentRecord?
    @State private var fact = ""
    @State private var votes = 0
    @Environment(\.scenePhase) private var phase
    private var accent: Color {
        Color(hue: LabBackdrop.degrees(themeHue) / 360, saturation: 0.26, brightness: 0.98)
    }
    private func deferChatScroll(_ reader: ScrollViewProxy) {
        let target = LabScrollTarget(bot: chat.bot.id, thread: chat.bot.selected, request: chat.mailRequest)
        Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled, phase == .active, !homeVisible, chat.jump == nil,
                  target.allows(bot: chat.bot.id, thread: chat.bot.selected, request: chat.mailRequest,
                                manual: scrollingManually, following: followReply) else { return }
            reader.scrollTo("end", anchor: .bottom)
        }
    }

    private struct ChatViewport: Equatable {
        let nearBottom: Bool
        let height: CGFloat
    }

    private var conversation: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !homeVisible && !chat.busy && chat.mailRequest == nil && !privateChat && !talking {
                    LabAttentionBar(chat:chat, quiet: composing || !chat.draft.isEmpty).id(chat.bot.selected)
                }
                ScrollViewReader { reader in
                    ScrollView {
                        if homeVisible {
                            home
                        } else {
                        LazyVStack(alignment:.leading,spacing:22) {
                            if let packet = chat.bot.thread.handoff { LabHandoffCard(chat:chat,packet:packet) }
                            else if chat.rows.isEmpty && chat.media.isEmpty && chat.mailRequest == nil { welcome }
                            ForEach(timeline) { entry in entryView(entry) }
                            if let question = chat.mailRequest {
                                LabGmailPrompt(chat: chat, question: question, edit: focusChat, setup: {
                                    chat.showAccess(gmail: true)
                                }, chooseModel: { settings = true })
                                .id(chat.bot.selected)
                            }
                            if chat.busy {
                                HStack {
                                    ProgressView()
                                    Text(chat.status).font(.footnote).foregroundStyle(.secondary)
                                }
                                if !chat.preview.isEmpty { Text(chat.preview) }
                            }
                            Color.clear.frame(height:1).id("end")
                        }.padding()
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onScrollGeometryChange(for: Bool.self) { scroll in
                        scroll.contentOffset.y + scroll.contentInsets.top > 5
                    } action: { _, scrolled in chatScrolled = scrolled }
                    .onScrollPhaseChange { _, phase in
                        scrollingManually = phase == .interacting || phase == .decelerating
                    }
                    .onScrollGeometryChange(for: ChatViewport.self) { scroll in
                        ChatViewport(nearBottom: scroll.contentOffset.y + scroll.containerSize.height >= scroll.contentSize.height + scroll.contentInsets.bottom - 48,
                               height: scroll.containerSize.height)
                    } action: { old, current in
                        if scrollingManually { followReply = current.nearBottom }
                        guard followReply, !scrollingManually, old.nearBottom, old.height != current.height, !homeVisible, chat.jump == nil else { return }
                        reader.scrollTo("end", anchor: .bottom)
                    }
                    .disabled(talking)
                    .onChange(of:chat.media.last?.id) { _,_ in
                        if !homeVisible && chat.jump == nil { reader.scrollTo("end",anchor:.bottom) }
                    }
                    .onChange(of:chat.rows.count) { _,_ in
                        if followReply && !scrollingManually && !homeVisible && chat.jump == nil { reader.scrollTo("end") }
                    }
                    .onChange(of:chat.mailRequest) { _,question in
                        if question != nil {
                            composing = false
                            homeVisible = false
                            deferChatScroll(reader)
                        }
                    }
                    .onChange(of: homeVisible) { _, home in
                        if !home && chat.jump == nil && chat.mailRequest == nil {
                            deferChatScroll(reader)
                        }
                    }
                    .onChange(of:chat.bot.selected) { _,_ in
                        followReply = true
                        if !homeVisible && chat.jump == nil { reader.scrollTo("end") }
                    }
                    .onChange(of:chat.busy) { _, busy in
                        if busy && !scrollingManually { followReply = true }
                        if followReply && !scrollingManually && !homeVisible && chat.jump == nil { reader.scrollTo("end") }
                    }
                    .onChange(of:chat.preview) { _, preview in
                        if followReply && !scrollingManually && !homeVisible && chat.jump == nil && !preview.isEmpty {
                            reader.scrollTo("end", anchor: .bottom)
                        }
                    }
                    .onChange(of:chat.jump) { _,id in
                        if let id {
                            homeVisible = false
                            let owner = chat.bot.id
                            let thread = chat.bot.selected
                            Task { @MainActor in
                                await Task.yield()
                                guard chat.jump == id else { return }
                                defer { chat.jump = nil }
                                guard phase == .active, !homeVisible, !scrollingManually,
                                      owner == chat.bot.id, thread == chat.bot.selected,
                                      chat.rows.contains(where: { $0.id == id }) else { return }
                                reader.scrollTo(id,anchor:.top)
                            }
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if !homeVisible && !followReply && !talking {
                            Button {
                                followReply = true
                                reader.scrollTo("end", anchor: .bottom)
                            } label: {
                                Image(systemName: "arrow.down")
                                    .frame(width: 44, height: 44)
                                    .background(.regularMaterial, in: Circle())
                            }
                            .accessibilityLabel("Gå til nyeste besked")
                            .padding(8)
                        }
                    }
                    .onAppear { reader.scrollTo("end") }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if homeVisible { homeNavigation }
                }

                // Keep the composer outside the scrolling viewport and above the keyboard.
                if !homeVisible && chat.mailRequest == nil {
                    if chat.mailSession != nil {
                        Button("Gmail aktiv · Stop adgang",systemImage:"envelope.badge") { chat.endMailSession() }
                            .font(.footnote).frame(minHeight:44)
                    }
                    textComposer
                        .layoutPriority(1)
                        .accessibilityIdentifier("chat.composer")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .background {
                ZStack(alignment: .top) {
                    LabPalette.dusk
                    if homeVisible { sky }
                }.ignoresSafeArea()
            }
            .toolbar(.hidden,for:.navigationBar)
            .safeAreaInset(edge:.top,spacing:0) { if !homeVisible { chatHeader } }
        }
        .modifier(LabFrameMeter(streaming: chat.busy && !chat.preview.isEmpty))
        .accessibilityHidden(drawer)
        .overlay(alignment:.leading) {
            if drawer {
                GeometryReader { geo in
                    ZStack(alignment:.leading) {
                        Color.black.opacity(0.62).ignoresSafeArea().onTapGesture { showMenu(false) }
                        LabDrawer(chat:chat,close:{ showMenu(false) },
                            home:{ showMenu(false); homeVisible = true },
                            enterThread:{ showMenu(false); homeVisible = false },
                            computer:{ showMenu(false); computer = true },
                            models:{ showMenu(false); settings = true },
                            manage:{ showMenu(false); bots = true },
                            profile:{ showMenu(false); profile = true },
                            work:{ speech.stop(); showMenu(false); work = true },
                            services:{ showMenu(false); connections = true },
                            privateChat:{ speech.stop(); showMenu(false); privateChat = true },
                            downloads:{ showMenu(false); downloads = true })
                            .frame(width:min(360,geo.size.width * 0.86))
                            .accessibilityAction(.escape) { showMenu(false) }
                    }
                }.transition(reduced ? .opacity : .move(edge:.leading))
            }
        }
        .simultaneousGesture(DragGesture(minimumDistance:18).onEnded { v in
            let dx = v.translation.width
            guard abs(dx) > 1.5 * abs(v.translation.height) else { return }
            if !drawer, v.startLocation.x < 32, dx > 54 { showMenu(true) }
            else if drawer, dx < -54 { showMenu(false) }
        })
    }

    private var chatInFront: Bool {
        studio == nil && !profile && !work && !computer && !settings && !connections && !catalog && !cloud && !picker && !drawer &&
        mediaRequest == nil && !privateChat && !shore && !bots && !image && !downloads &&  !queue && resultSheet == nil && pendingDelete == nil &&
        contextReview == nil && routeChoice == nil && serverPanel == nil && roomContext == nil && textWorkflows == nil && speech.error == nil &&
        memoryItem == nil && chat.searchOffer == nil && !permission && chat.notice.isEmpty && speech.consent == nil &&
        chat.readReview == nil && chat.cloudRequest == nil && chat.mailRequest == nil && chat.assistant == nil
    }

    private var speakingChat: some View {
        LabViewLayer { AnyView(self.conversation) }
        .accessibilityHidden(talking)
        .allowsHitTesting(!talking)
        .overlay {
            if talking {
                LabTalkBar(chat:chat,speech:speech,capturing:$capturing) { talking = false }
                    .id(chat.bot.selected).accessibilityAddTraits(.isModal)
                    .transition(reduced ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduced ? nil : .easeInOut(duration: 0.23), value: talking)
        .onChange(of: talking) { _, active in if !active { receiveShortcutDraft() } }
        .voiceEvents(speech)
        .onChange(of:chatInFront) { _,front in
            guard !front else { return }
            talking = false
            // stop() also clears the consent sheet. Only interrupt active playback.
            if speech.active != nil && speech.consent == nil { speech.stop() }
        }
        .onChange(of:chat.bot.selected) { _,_ in talking = false }
        .onChange(of:chat.spokenReply) { _,id in
            guard let id, phase == .active, chatInFront, !chat.busy,
                  let item = chat.rows.first(where:{ $0.id == id && $0.state == .completed }) else { return }
            speech.toggle(item,bot:chat.bot,automatic:true)
        }
        .onChange(of:chat.bot.id) { _,_ in speech.stop(); speech.error = nil }
        .onChange(of:chat.bot.speech) { _,_ in speech.stop() }
        .onChange(of:profile || drawer || bots || studio != nil) { _,open in if open { speech.stop() } }
        .sheet(item:$speech.consent) { pending in
            LabVoiceConsent(speech:speech,request:pending,bot:chat.bot,voice:chat.bot.speech)
        }
        .sheet(item:$studio) { request in
            NavigationStack {
                LabVoiceStudio(chat:chat,bot:chat.bot,text:request.text)
                    .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Luk") { studio = nil } } }
            }
        }
        .alert("Oplæsning",isPresented:presented($speech.error)) {
            Button("Stemmestudie") { studio = StudioSheet() }
            Button("Luk",role:.cancel) {}
        } message: { Text(speech.error ?? "") }
    }

    private var activeChat: some View {
        LabViewLayer { AnyView(self.speakingChat) }
        .tint(accent).preferredColorScheme(.dark)
        .onChange(of:phase) { _,state in
            if state != .active { speech.stop() }
            if state == .background { chat.stop(); LabVoiceGate.pressure() }
        }
        .onChange(of:chat.bot.selected) { _,_ in
            speech.stop()
            celebration = nil
            turnStarted = nil
        }
        .onChange(of:chat.toolChoice) { _,choice in if choice != nil { catalog = true } }
        .onChange(of:chat.busy) { _,busy in
            celebration = nil
            if busy {
                speech.stop()
                turnStarted = Date()
            } else {
                defer { turnStarted = nil }
                if UIAccessibility.isVoiceOverRunning, phase == .active, chatInFront, !talking,
                   let turnStarted, let row = chat.rows.max(by: { $0.updated < $1.updated }),
                   row.updated >= turnStarted, let text = LabTaskAnnouncement.message(row.state) {
                    UIAccessibility.post(notification: .announcement, argument: text)
                }
                if let turnStarted, let row = chat.rows.last, row.state == .completed,
                   row.updated >= turnStarted, phase == .active, !talking {
                    celebration = row.id
                }
            }
        }
        .task(id: celebration) {
            guard let id = celebration else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            if celebration == id { celebration = nil }
        }
        .onAppear { _ = LabDownloads.shared }
        .task(id: phase == .active ? chat.bot.id : nil) {
            guard phase == .active else { return }
            await chat.pollEvents()
        }
        .task(id:phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                if !composing && !talking && chatInFront && speech.active == nil {
                    chat.runDue()
                }
                do { try await Task.sleep(for:.seconds(20)) } catch { return }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:.labModelInstalled)) { _ in
            chat.models = LabMoEPack.chatModels
            if chat.current == nil, !chat.busy, let model = chat.models.first { chat.choose(model) }
        }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification)) { _ in
            LabMetrics.shared.pressure()
            LabVoiceGate.pressure()
        }
    }

    private var profileSheets: some View {
        LabViewLayer { AnyView(self.accountSheets) }
        .sheet(item: $contextReview) { review in contextPanel(review) }
        .sheet(isPresented:$settings) { preferences }
        .sheet(isPresented:$bots) { LabBots(chat:chat) }
        .sheet(isPresented:$profile,onDismiss: returnFromProfile) { LabProfile(chat:chat) }
        .sheet(isPresented:$work,onDismiss: returnFromProfile) { LabProfile(chat:chat,openWork:true) }
        .sheet(isPresented:$computer,onDismiss:{chat.refreshCloud()}) {
            NavigationStack {
                LabComputerView(owner: chat.bot.id)
                    .toolbar { Button("Luk") { computer = false } }
            }
        }
        .sheet(isPresented:$connections,onDismiss:{ if chat.connection != nil { focusChat() } }) {
            LabConnections(owner:chat.bot.id,servicesAllowed:chat.bot.access.services,cloudAllowed:chat.bot.access.cloud) { chat.grant($0) }
        }
        .sheet(isPresented:$queue) { LabQueueView(chat:chat) }
    }

    private var workflowSheets: some View {
        LabViewLayer { AnyView(self.profileSheets) }
        .sheet(item: $textWorkflows) { request in
            NavigationStack {
                LabWorkflowVersions(owner: request.owner, initialText: request.draft) { result in
                    guard chat.bot.id == request.owner, chat.bot.selected == request.thread,
                          !chat.busy, chat.draft == request.draft else { return false }
                    chat.draft = result
                    textWorkflows = nil
                    return true
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Luk") { textWorkflows = nil }
                    }
                }
            }
        }
        .sheet(item: $routeChoice, onDismiss: finishRouteChoice) { initial in
            ChatDestinationPicker(chat: chat, destination: initial) { next in
                routeNext = next
                routeChoice = nil
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $serverPanel, onDismiss: { chat.refreshCloud() }) { panel in
            NavigationStack {
                LabCloudroom(owner: panel.owner, localAI: panel.local, draft: chat.draft) { answer in
                    guard panel.owner == chat.bot.id else { return }
                    chat.draft += (chat.draft.isEmpty ? "" : "\n\n") + answer
                    serverPanel = nil
                }.toolbar { Button("Luk") { serverPanel = nil } }
            }
        }
        .sheet(item: $roomContext) { request in
            NavigationStack {
                LabRoomContextPicker(owner: request.owner, thread: request.thread, botThreads: request.botThreads) { content in
                    guard roomContext?.id == request.id, chat.bot.id == request.owner,
                          chat.bot.selected == request.thread, !chat.busy,
                          chat.attachment == nil, chat.revise == nil, !chat.web, chat.connection == nil else { return false }
                    chat.attachment = content
                    roomContext = nil
                    return true
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Luk") { roomContext = nil }
                    }
                }
            }
        }
    }

    private var sheets: some View {
        LabViewLayer { AnyView(self.workflowSheets) }
        .fullScreenCover(isPresented:$image) {
            LabImageInput(camera:camera) { result in
                switch result {
                case .success(let text):
                    chat.attachment = text; chat.revise = nil; chat.web = false; chat.connection = nil
                case .failure(let error): chat.notice = error.localizedDescription
                }
            }
        }
        .sheet(item:$mediaRequest) { request in
            if request.owner == chat.bot.id && request.thread == chat.bot.selected && chat.bot.access.services {
                LabChatMedia(request:request,saveResult:{ description,data in
                    guard mediaRequest?.id == request.id else { throw CancellationError() }
                    try await chat.saveMedia(request,description:description,data:data)
                    followReply = true
                    mediaRequest = nil
                },figure:LabImageFigure(chat.bot))
            } else {
                Button("Luk · samtalen er ændret") { mediaRequest = nil }
            }
        }
        .fullScreenCover(isPresented:$privateChat) { LabPrivateChat(figure: LabImageFigure(chat.bot)) }
        .fullScreenCover(isPresented:$shore) {
            LabPrivateChat(imagesOnly: true, startWithShore: true, figure: LabImageFigure(chat.bot))
        }
        .sheet(isPresented:$downloads) {
            LabModelLibrary(chat:chat,onSelect:{ model in
                chat.models = LabMoEPack.chatModels; chat.autoPick = false
                chat.useLocal(); chat.choose(model); chat.saveModel()
            },onDelete:{ chat.remove($0) })
        }
        .fileImporter(isPresented:$picker,allowedContentTypes:[.data]) { result in
            switch result {
            case .success(let url): chat.load(url)
            case .failure(let error): chat.notice = error.localizedDescription
            }
        }
    }

    private var accountSheets: some View {
        LabViewLayer { AnyView(self.activeChat) }
        .sheet(isPresented:$cloud,onDismiss:{chat.refreshCloud()}) {
            LabCloudView(owner:chat.bot.id)
        }
        .sheet(isPresented:$catalog,onDismiss:{chat.toolChoice = nil}) {
            LabCatalogPicker(owner:chat.bot.id,goal:chat.draft,generate:chat.current == nil && !chat.usesPC ? nil : chat.proposeTool,
                             initialID:chat.toolChoice,allowCloud:chat.cloudLabel != nil && chat.bot.access.cloud) { chat.grant($0) }
        }
        .sheet(item:$resultSheet) { LabResultReview(chat:chat,source:$0) }
        .sheet(item: $chat.searchOffer) { offer in
            LabSearchReview(chat: chat, offer: offer)
        }
        .sheet(item:$chat.assistant,onDismiss:{ if chat.connection != nil { composing = true } }) { request in
            LabConnectionAssistant(chat:chat,request:request)
        }
        .sheet(isPresented:Binding(get:{ chat.readReview != nil || chat.cloudRequest != nil },set:{ shown in
            if !shown { chat.readReview = nil; chat.cloudRequest = nil }
        }),onDismiss:{
            if chat.toolChoice != nil { catalog = true }
        }) {
            LabRunConsent(chat:chat)
        }
    }

    var body: some View {
        LabViewLayer { AnyView(self.sheets) }
        .modifier(LabDocumentReceiver(inbox: shortcutInbox))
        .labShareInbox(shortcutInbox, phase: phase)
        .sheet(item: $shortcutInbox.review) { item in
            LabShareReview(item: item, botName: chat.bot.name, busy: chat.busy || talking) {
                guard !chat.busy, !talking, shortcutInbox.review?.id == item.id else { return }
                homeVisible = false
                drawer = false
                if !chat.draft.isEmpty { chat.draft += "\n\n" }
                chat.draft += item.text
                shortcutInbox.review = nil
            }
        }
        .onChange(of: shortcutInbox.drafts.first?.id, initial: true) { _, _ in
            receiveShortcutDraft()
        }
        .onChange(of: chat.busy) { _, busy in
            if !busy { receiveShortcutDraft() }
        }
        .onChange(of: chat.draft) { _, value in
            if let question = chat.mailRequest, value.trimmingCharacters(in: .whitespacesAndNewlines) != question {
                chat.mailRequest = nil
                chat.quickMail = nil
            }
        }
        .alert("Slet opgaven?",isPresented:presented($pendingDelete)) {
            Button("Slet",role:.destructive) { if let item = pendingDelete { chat.remove(item) } }
            Button("Annuller",role:.cancel) {}
        } message: { Text("Fjerner opgaven med dens lokale bilag, dokumentversioner og tilknyttede minder. Originalen i Filer bevares.") }
        .alert("Husk hos denne testagent",isPresented:presented($memoryItem)) {
            TextField("Hvad må jeg huske?",text:$fact)
            Button("Gem") { if let item = memoryItem { chat.remember(fact,item:item) } }
            Button("Annuller",role:.cancel) {}
        } message: { Text("Kan bruges i alle tråde hos \(chat.bot.name). Rediger eller slet i Profil → Hukommelse.") }
        .alert("Web til næste besked?",isPresented:$permission) {
            Button("Tillad én gang") { chat.web = true }
            Button("Annuller",role:.cancel) {}
        } message: {
            Text(LabWeb.Settings().exa
                 ? "Offentlige søgeord og links kan deles med Exa. Brug kun offentlige oplysninger. Filer og gemt hukommelse holdes ude."
                 : "Offentlige søgeord kan deles med Brave. Brug kun offentlige oplysninger. Filer og gemt hukommelse holdes ude.")
        }
        .alert("FadedAI Test",isPresented:Binding(get:{ !chat.notice.isEmpty },set:{ if !$0 { chat.notice = "" } })) {
            if chat.canRecoverOnPhone {
                Button("Skift til iPhone og gendan kladde") {
                    chat.notice = ""
                    chat.recoverOnPhone()
                }
            }
            Button("OK") { chat.notice = "" }
        } message: { Text(chat.notice) }
    }
    private func showMenu(_ open:Bool) {
        composing = false
        withAnimation(reduced ? nil : .snappy(duration:0.26)) { drawer = open }
    }
    private var chatHeader: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top) {
                menuButton
                Spacer(minLength: 4)
                Button { profile = true } label: {
                    let layout = composing ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 6))
                    layout {
                        portrait(diameter: composing ? 40 : 92)
                        Text(chat.bot.name).font(composing ? .headline : .title2.bold())
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }
                }.buttonStyle(.plain)
                 .accessibilityLabel("Åbn profil. \(chat.bot.name), \(threadName)")
                Spacer(minLength: 4)
                Button(action: newThread) {
                    Image(systemName: "square.and.pencil").frame(width: 44, height: 44)
                }.accessibilityLabel("Ny tråd").disabled(chat.busy)
            }
            if !composing {
                LabChatRoute(remote: chat.cloudLabel != nil, computerOpen: serverPanel != nil || chat.usesPC, phone: {
                    routeChoice = .phone
                }, pc: { routeChoice = .pc }, cloud: { routeChoice = .cloud }).disabled(chat.busy || chat.mailRequest != nil)
            }
        }.foregroundStyle(.white).padding(.horizontal).padding(.vertical, 8)
            .background {
                if chatScrolled {
                    Rectangle().fill(.ultraThinMaterial).ignoresSafeArea(edges: .top)
                }
            }
    }

    private func portrait(diameter: CGFloat) -> some View {
        LabSpeakingPortrait(meter: speech.meter, bot: chat.bot, mood: mood,
                            animate: chatInFront && !talking && !reduced, wake: homeVisible && firstGreeting)
            .scaleEffect(diameter / 68)
            .frame(width: diameter, height: diameter)
            .background(RadialGradient(colors: [.orange.opacity(0.34), .white.opacity(0.09)],
                                       center: .center, startRadius: 0, endRadius: diameter / 2))
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.31), lineWidth: 1))
            .id(chat.bot.id).accessibilityHidden(true)
    }

    private var menuButton: some View {
        Button { showMenu(true) } label: {
            Image(systemName: "line.3.horizontal").frame(width: 44, height: 44)
        }.buttonStyle(.plain).accessibilityLabel("Åbn menu")
    }

    private func newThread() {
        if chat.navigate({ $0.addThread() }) { homeVisible = false }
    }

    private func returnFromProfile() {
        chat.refreshCloud()
        if chat.connection != nil && homeVisible { focusChat() }
    }

    private func openVoice() {
        guard !chat.busy else { return }
        composing = false
        homeVisible = false
        speech.stop()
        speech.error = nil
        talking = true
    }

    private func focusChat() {
        homeVisible = false
        Task { @MainActor in
            await Task.yield()
            if !homeVisible && !talking && chat.mailRequest == nil { composing = true }
        }
    }

    private var threadName: String {
        chat.bot.threads.first(where:{ $0.id == chat.bot.selected }).map { chat.title($0) } ?? "Ny tråd"
    }
    private var mood: LabCompanion.Mood {
        if capturing { return .listening }
        if speech.playing { return .speaking }
        if speech.active != nil { return .working }
        if !chat.notice.isEmpty { return .failed }
        if chat.busy { return chat.preview.isEmpty ? .working : .answering }
        if chat.mailRequest != nil || chat.readReview != nil || chat.cloudRequest != nil { return .waiting }
        if composing || !chat.draft.isEmpty { return .typing }
        guard let last = chat.rows.last else { return .idle }
        switch last.state {
        case .awaitingApproval, .queued: return .waiting
        case .needsHelp: return .failed
        case .running: return .working
        case .completed: return celebration == last.id ? .finished : .idle
        case .paused: return .paused
        }
    }
    private func presented<T>(_ value:Binding<T?>) -> Binding<Bool> {
        Binding(get:{value.wrappedValue != nil},set:{ if !$0 {value.wrappedValue = nil} })
    }

    private func receiveShortcutDraft() {
        guard !chat.busy, !talking, let incoming = shortcutInbox.drafts.first else { return }
        homeVisible = false
        drawer = false
        if !incoming.text.isEmpty {
            if !chat.draft.isEmpty { chat.draft += "\n\n" }
            chat.draft += incoming.text
        }
        shortcutInbox.drafts.removeFirst()
    }

    private var sky: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let hour = Calendar.current.component(.hour, from: context.date)
            let elevation = solarLight ? solarLocation.point.map {
                LabSolarLight.elevation(at: context.date, latitude: $0.latitude, longitude: $0.longitude)
            } : nil
            LabHomeSky(light: .at(hour: hour, elevation: elevation), weather: localWeather ? precipitation : nil)
        }
        .task(id: solarLight || localWeather) {
            solarLocation.setActive(solarLight || localWeather)
        }
        .task(id: weatherGrid) {
            precipitation = nil
            guard let grid = weatherGrid else { return }
            while !Task.isCancelled {
                let observation = try? await LabPrecipitation.fetch(grid: grid)
                guard !Task.isCancelled, weatherGrid == grid else { return }
                precipitation = observation
                do { try await Task.sleep(nanoseconds: 900_000_000_000) } catch { return }
                solarLocation.setActive(true)
            }
        }
        .onDisappear { solarLocation.setActive(false) }
    }

    private var homeHero: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.containerRelativeFrame(.vertical) { height, _ in
                max(68, min(164, (height - 420) * 0.41))
            }.accessibilityHidden(true)
            HStack(alignment: .center, spacing: 4) {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text(LabDaylight.greeting(hour: Calendar.current.component(.hour, from: context.date)))
                        .font(.system(size: greetingSize, weight: .semibold, design: .serif))
                        .tracking(-1.4)
                        .foregroundStyle(Color(red: 1, green: 0.94, blue: 0.88))
                        .minimumScaleFactor(0.7).lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 0)
                menuButton.foregroundStyle(.white.opacity(0.82))
            }
            HStack(spacing: 10) {
                Button { profile = true } label: { portrait(diameter: 54) }
                    .buttonStyle(.plain).accessibilityLabel("Botprofil · " + chat.bot.name)
                Button(action: focusChat) {
                    Text("Skriv til din agent").font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(.white.opacity(0.82))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(18)
                        .labGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                }.buttonStyle(.plain).accessibilityIdentifier("home.compose")
                    .accessibilityHint("Åbner samtalen med tastaturet klar.")
            }
            .padding(.top, 24)
        }
    }

    private var priorityRows: [AgentRecord] {
        let active = Set(chat.bot.threads.filter { $0.archived != true }.map(\.id))
        let rows = LabWorkScope.snapshot(owner: chat.bot.id, stored: chat.ownerRows, live: chat.rows)
        return Array(LabWorkScope.waiting.ordered(rows.filter {
            active.contains($0.conversationID ?? LabDirectory.originalThread)
        }).prefix(3))
    }

    private func nextStep(_ item: AgentRecord) -> some View {
        let approval = item.state == .awaitingApproval
        let title = approval ? "Afventer din godkendelse" : (item.state == .paused ? "På pause" : "Kræver din hjælp")
        return Button {
            composing = false
            if chat.openTask(item) { homeVisible = false }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    Label(title, systemImage: approval ? "checkmark.shield" : "pause.circle")
                        .foregroundStyle(LabPalette.apricot).font(.headline)
                    Text(item.goal).font(.body).lineLimit(3).privacySensitive()
                }.fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").accessibilityHidden(true)
            }.padding(16).labGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain).disabled(chat.busy)
        .accessibilityHint("Åbner opgaven i tråden uden at godkende den.")
    }

    private var botStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 16) {
                ForEach(chat.directory.bots) { bot in
                    let selected = bot.id == chat.bot.id
                    Button {
                        guard !chat.busy, !selected else { return }
                        speech.stop()
                        composing = false
                        chat.navigate { try $0.select(bot.id) }
                    } label: {
                        VStack(spacing: 8) {
                            LabCompanion(look: bot.look, mood: .idle, animate: false, appearance: bot.appearance, variant: bot.mascotID)
                                .scaleEffect(0.75).frame(width: 56, height: 56).clipShape(Circle())
                                .overlay(alignment: .bottomTrailing) {
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.mint, .black)
                                    }
                                }
                            Text(bot.name).font(.callout).lineLimit(2).frame(maxWidth: 100)
                        }
                    }.buttonStyle(.plain)
                     .accessibilityLabel(bot.name)
                     .accessibilityAddTraits(selected ? .isSelected : [])
                     .disabled(chat.busy || selected)
                }
            }
        }
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 22) {
            homeHero
            let waiting = priorityRows
            if !waiting.isEmpty {
                Text("I dag").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                ForEach(waiting) { item in nextStep(item) }
            }
            if !waiting.isEmpty && chat.directory.bots.count > 1 { botStrip }
            LabShoreCard(edit: { speech.stop(); shore = true }, newChat: newThread,
                         voice: openVoice, services: { connections = true }, busy: chat.busy)
            if waiting.isEmpty && chat.directory.bots.count > 1 { botStrip }
            LabEventInbox(chat: chat) { homeVisible = false }
                .padding(.horizontal, 4)
        }
        .padding(.horizontal, 20).padding(.bottom, 16)
        .task {
            guard firstGreeting else { return }
            defer { firstGreeting = false }
            try? await Task.sleep(for: .seconds(4))
        }
    }

    private var homeNavigation: some View {
        LabHomeDock(home: { showMenu(true) }, work: { speech.stop(); work = true }, profile: { profile = true })
    }

    private var welcome: some View {
        VStack(alignment:.leading,spacing:16) {
            Label(chat.engineLabel ?? "PÅ DENNE IPHONE",systemImage:chat.usesPC ? "desktopcomputer" : (chat.cloudLabel == nil ? "iphone":"cloud")).font(.caption.bold()).foregroundStyle(accent)
            Button { profile = true } label: {
                Label(chat.bot.name, systemImage: "person.crop.circle")
            }.accessibilityHint("Åbn bottens profil og aktivitet")
            if chat.current == nil && chat.engineLabel == nil {
                Text("Hent en model direkte på telefonen. Dine modeller i FadedAI er adskilt fra testappen.")
                Button("Hent model",systemImage:"arrow.down.circle") { downloads = true }.buttonStyle(.borderedProminent).foregroundStyle(.black)
                Button("Importér GGUF",systemImage:"folder") { picker = true }
                Button("OpenRouter eller NVIDIA",systemImage:"cloud") { cloud = true }.disabled(!chat.bot.access.cloud)
            } else {
                Button("Hvad vil du lave?", systemImage:"text.bubble") { composing = true }
                    .accessibilityIdentifier("home.compose")
            }
            Button("Forbindelser", systemImage:"puzzlepiece.extension") { connections = true }
            Button("Privat chat og billeder", systemImage:"photo.on.rectangle") { privateChat = true }
            Text(chat.usesPC ? "PC · Din parrede computer skal være tændt" : chat.cloudLabel == nil ? "Chat, regning og lokale dokumenter · uden PC" : "Direkte fra iPhone over internet · du godkender før deling").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func approvalCard(_ item: AgentRecord, tool: String, input: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Godkend dette trin?", systemImage: "checkmark.shield")
                .font(.headline).foregroundStyle(LabPalette.apricot)
                .accessibilityAddTraits(.isHeader)
            Text("Værktøj: \(tool)").font(.body.weight(.medium))
            Text(input.isEmpty ? "Ingen yderligere oplysninger." : input)
                .font(.body).fixedSize(horizontal: false, vertical: true)
                .privacySensitive().textSelection(.enabled)
            Button {
                composing = false
                chat.send(resuming: item, approve: true)
            } label: {
                Label("Godkend dette trin", systemImage: "checkmark")
                    .font(.headline).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(.black)
                    .background(LabPalette.apricot.gradient, in: RoundedRectangle(cornerRadius: 15))
            }.buttonStyle(.plain)
             .accessibilityHint("Fortsætter opgaven med \(tool).")
             .accessibilityIdentifier("chat.approval.accept")
            Button(role: .destructive) {
                composing = false
                chat.refuse(item)
            } label: {
                Label("Afvis", systemImage: "xmark")
                    .font(.headline).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 48)
            }.buttonStyle(.bordered)
             .accessibilityHint("Afviser dette trin uden at udføre det.")
             .accessibilityIdentifier("chat.approval.reject")
        }
        .padding(16)
        .labGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .contain)
        .disabled(chat.busy)
    }

    @ViewBuilder private func row(_ item:AgentRecord) -> some View {
        VStack(alignment:.leading,spacing:10) {
            Text(item.goal).labBubble(own: true)
            ForEach(Array(item.clarifications.enumerated()),id:\.offset) { entry in
                Text(entry.element).font(.callout).foregroundStyle(accent).frame(maxWidth:.infinity,alignment:.trailing)
            }
            Text(item.model.hasPrefix("pc:") ? "PC · LocalAI" : item.cloudProvider ?? chat.models.first(where:{ $0.id == item.model })?.chatName ?? "Tidligere model")
                .font(.caption.bold()).foregroundStyle(accent)
            LabReviewedAnswer(item:item, canSearch:chat.bot.access.web && !chat.busy && chat.draft.isEmpty) {
                chat.offerSearch(String(item.goal.prefix(400)))
            }
            if item.state == .completed, item.reviewWarning == nil, chat.rows.last?.id == item.id, !chat.busy, chat.draft.isEmpty,
               item.owner == chat.bot.id, item.conversationID == chat.bot.selected,
               let choice = LabReplyChoice.fromReply(item.answer, id: item.id) {
                ForEach(choice.options, id: \.self) { option in
                    Button {
                        guard !chat.busy, chat.draft.isEmpty, chat.rows.last?.id == item.id,
                              item.owner == chat.bot.id, item.conversationID == chat.bot.selected else { return }
                        chat.draft = option
                    } label: {
                        Text(option).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }.buttonStyle(.bordered).accessibilityHint("Sætter svaret i kladden uden at sende.")
                }
            }
            if item.state == .completed, let previous = item.previousAnswer,
               !previous.isEmpty, !item.answer.isEmpty, previous != item.answer {
                DisclosureGroup("Sammenlign svarversioner") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Før rettelsen").font(.headline)
                        LabAnswer(text: previous).textSelection(.enabled)
                        Button("Brug tidligere tekst som kladde") { chat.draft = previous }
                            .disabled(chat.busy || !chat.draft.isEmpty)
                        Divider()
                        Text("Efter rettelsen").font(.headline)
                        LabAnswer(text: item.answer).textSelection(.enabled)
                        Button("Brug ny tekst som kladde") { chat.draft = item.answer }
                            .disabled(chat.busy || !chat.draft.isEmpty)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            let missingInbox = item.state == .needsHelp && item.workPlan?.tools.contains("mail_find") == true &&
                !item.currentReceipts.contains(where: { $0.tool == "mail_find" && $0.verified && !item.deletedResults.contains($0.id) })
            if missingInbox {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Gmail · opslag ikke bekræftet", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(LabPalette.apricot).font(.headline)
                    Text(item.message).font(.callout).fixedSize(horizontal: false, vertical: true)
                }.accessibilityElement(children: .combine)
            } else if item.state != .completed {
                Text(item.message).font(.callout).foregroundStyle(.secondary)
            }
            if item.state == .awaitingApproval, let action = item.pending {
                approvalCard(item, tool: action.tool, input: action.input)
            } else if item.state == .paused || item.state == .queued || chat.incompleteReads.contains(item.id) {
                Button { chat.send(resuming:item) } label: {
                    Label(missingInbox ? "Prøv igen" : "Fortsæt opgave", systemImage:"arrow.clockwise")
                        .frame(minHeight:44).contentShape(Rectangle())
                }
                .disabled(chat.busy)
                .accessibilityIdentifier("chat.resume")
                .accessibilityHint(missingInbox ? "Prøver at hente indbakken igen." : "Fortsætter fra det gemte trin.")
            }
            if item.state == .completed {
                LabSearchLinks(item:item)
                LabDeliveryView(item: item, file: { chat.file(item,$0) }, speak: { speech.toggle(item,bot:chat.bot) })
            }
            LabActionHistory(item:item, file:{ chat.file(item,$0) })
            HStack(spacing:18) {
                if item.state == .completed {
                    if item.eligibleForModelFeedback && item.cloudProvider == nil && !item.model.hasPrefix("pc:") {
                        Button("Godt svar",systemImage:"hand.thumbsup") { LabPolicy.rate(item,positive:true); votes += 1 }
                            .disabled(!item.eligibleForModelFeedback)
                        Button("Dårligt svar",systemImage:"hand.thumbsdown") { LabPolicy.rate(item,positive:false); votes += 1 }
                            .disabled(!item.eligibleForModelFeedback)
                    }
                    if !item.answer.isEmpty && item.reviewWarning == nil {
                    Button("Husk",systemImage:"bookmark") { fact = ""; memoryItem = item }
                    Button(speech.active == item.id ? "Stop oplæsning" : "Læs op",systemImage:speech.active == item.id ? "stop.fill" : "speaker.wave.2") {
                        speech.toggle(item,bot:chat.bot)
                    }
                    }
                }
                if [.completed,.needsHelp].contains(item.state), item.isSharedExcerpt != true,
                   (item.model == chat.selected || item.cloudProvider != nil) {
                    Button("Ret opgave",systemImage:"pencil") { chat.revise = item.id; chat.web = false; chat.attachment = nil; chat.connection = nil }
                }
                Spacer()
                Menu {
                    if item.state == .completed, !item.answer.isEmpty, item.reviewWarning == nil {
                        ShareLink(item:item.answer) { Label("Del svar",systemImage:"square.and.arrow.up") }
                        Button("Åbn i Stemmestudiet",systemImage:"waveform") {
                            studio = StudioSheet(text:LabSpeechText.clean(item.answer))
                        }
                    }
                    if LabSkill.learned(from:item) != nil {
                        Button("Lær af trinnene",systemImage:"wand.and.stars") { resultSheet = LabResultSheet(task:item,learning:true) }
                    }
                    if item.state == .completed, !item.answer.isEmpty, chat.bot.access.handoff {
                        Button("Del med en bot",systemImage:"person.2") { resultSheet = LabResultSheet(task:item,learning:false) }
                    }
                    Button("Brug som kladde",systemImage:"pencil") { chat.draft = item.goal }
                    Button("Forgren tråden herfra",systemImage:"arrow.triangle.branch") {
                        showContext(branch: item.id)
                    }.disabled(item.answer.isEmpty || chat.attachment != nil || chat.revise != nil)
                    Button("Brug forbindelse",systemImage:"link") { connections = true }
                    Button("Slet",systemImage:"trash",role:.destructive) { speech.stop(); pendingDelete = item }
                } label: { Image(systemName:"ellipsis") }.accessibilityLabel("Flere handlinger")
            }.labelStyle(.iconOnly).buttonStyle(.bordered).disabled(chat.busy)
        }
    }

    private func showContext(branch: UUID?) {
        composing = false
        contextReview = ContextReview(thread: chat.bot.selected, branch: branch, text: chat.contextPreview(branch: branch))
    }

    private func contextPanel(_ review: ContextReview) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if review.thread != chat.bot.selected {
                        Text("Du har skiftet samtale.")
                    } else if let branch = review.branch {
                        if review.text.isEmpty {
                            Text("Du kan kun forgrene almindelige chatsvar. Bilag, delte uddrag og værktøjsresultater holdes adskilt.")
                        } else {
                            Text("Op til seks samtalepar fra denne tråd vedhæftes som tekst til én besked. Intet sendes nu.")
                            Text(review.text).privacySensitive()
                            Button("Opret gren med denne tekst") {
                                guard !chat.busy, review.thread == chat.bot.selected, chat.attachment == nil, chat.revise == nil,
                                      review.text == chat.contextPreview(branch: branch) else { contextReview = nil; return }
                                if chat.navigate({ $0.addThread() }) {
                                    chat.attachment = review.text
                                    contextReview = nil
                                }
                            }.buttonStyle(.borderedProminent).disabled(chat.busy)
                        }
                    } else {
                        Text(chat.attachment == nil ? "Mulig historik for den valgte iPhone-model ved almindelig chat. Modelskift, opgavetype og plads kan ændre udvalget. Profil og hukommelse vises separat." : "Tekst vedhæftet din næste besked")
                        Text(review.text.isEmpty ? "Ingen lokal chathistorik valgt." : review.text).privacySensitive()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            .navigationTitle(review.branch == nil ? "Samtalekontekst" : "Forgren tråd")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Luk") { contextReview = nil } }
        }
    }

    private var chatOptions: some View {
            HStack {
                Button {
                    routeChoice = chat.usesPC ? .pc : (chat.cloudLabel == nil ? .phone : .cloud)
                } label: {
                    Label(chat.engineLabel ?? (chat.autoPick ? "Auto · iPhone" : (chat.current?.chatName ?? "Vælg model")),systemImage:chat.usesPC ? "desktopcomputer" : (chat.cloudLabel == nil ? "iphone":"cloud")).lineLimit(1)
                }.disabled(chat.busy || chat.mailRequest != nil)
                Spacer()
                Menu {
                    ForEach(LabEffort.allCases,id:\.self) { effort in
                        Button(effort.rawValue) { chat.navigate { try $0.editThread(chat.bot.selected) { $0.effort = effort } } }
                    }
                } label: { Label((chat.bot.thread.effort ?? .auto).rawValue,systemImage:"gauge.with.dots.needle.50percent") }
                Menu {
                    quickTools
                } label: {
                    Label("Værktøjer", systemImage: "wrench.and.screwdriver")
                        .labelStyle(.iconOnly).frame(minWidth: 42, minHeight: 44)
                }
            }.font(.footnote.bold()).disabled(chat.busy)
    }

    @ViewBuilder private var quickTools: some View {
        Button("Søg på nettet", systemImage: "globe") {
            composing = false
            chat.offerSearch(chat.draft)
        }
        Button("Gmail", systemImage: "envelope") {
            composing = false
            chat.showAccess(gmail: true)
        }
        Button("Botforbindelser", systemImage: "link") {
            composing = false
            chat.showAccess()
        }
        Button("Find værktøj", systemImage: "sparkles") {
            composing = false
            catalog = true
        }.disabled(!chat.bot.access.services || chat.attachment != nil || chat.revise != nil)
    }

    private var textComposer: some View {
        VStack(alignment:.leading,spacing:8) {
            if speech.active != nil {
                Button(speech.playing ? "Stop oplæsning" : "Stop klargøring af lyd",systemImage:"stop.circle.fill") {
                    speech.stop()
                }.buttonStyle(.bordered)
            }
            if composing || !chat.draft.isEmpty {
                chatOptions
                    .padding(.horizontal, 12).labGlass(in: Capsule())
            }
            if let plan = chat.waitingPlan {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Plan før første værktøj").font(.headline)
                    ScrollView {
                        VStack(alignment: .leading) {
                            ForEach(plan.names.indices, id: \.self) { i in
                                Text("\(i+1). " + LabCharacterTask.stepTitle(plan.names[i]))
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 104)
                    Text("Senere trin kan ændre sig. Stopper efter to minutter. Adgange godkendes særskilt.").font(.caption)
                    HStack {
                        Button("Stop", role: .cancel) { chat.stop() }
                        Spacer()
                        Button("Start første trin") { chat.acceptPlan(plan.id) }.buttonStyle(.borderedProminent)
                    }
                }.padding(12).labGlass(in: RoundedRectangle(cornerRadius: 18))
            }
            if let grant = chat.connection {
                HStack {
                    Button(grant.label + " · én besked",systemImage:"xmark.circle") { chat.connection = nil }.lineLimit(2)
                    if grant.hasDynamicReads && grant.count < 3 {
                        Button("Tilføj opslag (\(grant.count)/3)",systemImage:"plus.circle") { catalog = true }
                    }
                }.font(.footnote).disabled(chat.busy)
            }
            if chat.web { Button("Web · én besked",systemImage:"xmark.circle") { chat.web = false } }
            if let count = chat.bot.thread.queue?.count, count > 0 {
                Button("I kø · \(count)",systemImage:"list.bullet") { queue = true }.disabled(chat.busy)
            }
            if chat.attachment != nil || chat.revise != nil {
                Button(chat.revise != nil ? "Ret samme opgave" : "Tekst vedhæftet · \(chat.attachment?.count ?? 0) tegn",systemImage:"xmark.circle") { chat.revise = nil; chat.attachment = nil }
            }
            VStack(spacing: 0) {
                TextField("Skriv en besked…",text:$chat.draft,axis:.vertical)
                    .font(.body).textFieldStyle(.plain)
                    .lineLimit(1...6).focused($composing).accessibilityLabel("Besked")
                    .frame(minHeight: 44).padding(.horizontal, 12)
                HStack(spacing: 4) {
                    Menu {
                        Section("Opret") {
                            ForEach(LabMediaKind.allCases,id:\.self) { kind in
                                Button(kind.rawValue) { openMedia(kind) }
                            }
                        }
                        Section("Værktøjer") { quickTools }
                        Button("Vis samtalekontekst", systemImage: "text.bubble") { showContext(branch: nil) }
                        Button("Stemmestudie", systemImage: "waveform") { studio = StudioSheet() }
                        Button("Fra Filer",systemImage:"folder") { picker = true }
                        Button("Brug arbejdsrum", systemImage: "folder.badge.plus") {
                            composing = false
                            roomContext = RoomContextSheet(owner: chat.bot.id, thread: chat.bot.selected,
                                                           botThreads: Set(chat.bot.threads.map(\.id)))
                        }
                        .disabled(chat.attachment != nil || chat.revise != nil || chat.web || chat.connection != nil)
                        Button("Tekstworkflows", systemImage: "text.badge.checkmark") {
                            composing = false
                            textWorkflows = WorkflowSheet(owner: chat.bot.id, thread: chat.bot.selected, draft: chat.draft)
                        }
                        Button("Læs tekst fra foto",systemImage:"photo") { camera = false; image = true }
                        Button("Scan med kamera",systemImage:"camera") { camera = true; image = true }
                        if chat.bot.access.services && chat.bot.access.cloud {
                            Button("Spørg LocalAI på PC", systemImage: "desktopcomputer") {
                                serverPanel = ServerPanel(owner: chat.bot.id, local: true)
                            }
                            Button("Opgave i Cloudroom", systemImage: "cloud") {
                                serverPanel = ServerPanel(owner: chat.bot.id, local: false)
                            }
                        }
                        Button("Brug web én gang",systemImage:"globe") {
                            let settings = LabWeb.Settings()
                            let brave = (try? LabWeb.braveCredential()) != nil
                            if settings.enabledSpecs(brave: brave).isEmpty {
                                chat.notice = "Åbn Indstillinger → Værktøjer, og slå Websøgning og Søg uden egen nøgle til."
                            } else {
                                permission = true
                            }
                        }
                            .disabled(!chat.bot.access.web || chat.connection != nil || chat.attachment != nil || chat.revise != nil)
                        Toggle("Vent før første værktøj i tekstchat", isOn: $chat.previewTools)
                        Button("Vis plan før start", systemImage: "list.number") {
                            reviewedDraft = chat.draft
                            reviewedOwner = chat.bot.id
                            reviewedThread = chat.bot.selected
                            reviewedRoute = startRoute
                            planReview = true
                        }.disabled(chat.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                        Button("Svar uden at søge efter værktøjer",systemImage:"text.bubble") { chat.send() }
                            .disabled(chat.draft.isEmpty || chat.connection != nil || chat.web)
                        Button("Hent model",systemImage:"arrow.down.circle") { downloads = true }
                        Button("Læg tekst i kø",systemImage:"text.badge.plus") { chat.queueDraft() }.disabled(chat.draft.isEmpty)
                    } label: { Image(systemName:"plus").frame(width: 44, height: 44) }.accessibilityLabel("Vedhæft og brug værktøjer").disabled(chat.busy)
                    .alert("Gennemse planen", isPresented: $planReview) {
                        Button("Ret", role: .cancel) { reviewedDraft = ""; composing = true }
                        Button("Fortsæt") {
                            defer { reviewedDraft = "" }
                            guard !chat.busy, reviewedOwner == chat.bot.id, reviewedThread == chat.bot.selected,
                                  reviewedDraft == chat.draft, reviewedRoute == startRoute else {
                                chat.notice = "Opgaven er ændret. Gennemse planen igen."
                                return
                            }
                            chat.sendFromComposer()
                        }
                    } message: {
                        Text("1. Behandl opgaven med \(reviewedRoute)\n\(reviewedDraft)\n\n2. Kontrollér valgte adgange og tilladelser før opslag.\n3. Vis resultat eller fejl i tråden.")
                    }
                    if composing {
                        Button("Luk tastatur", systemImage: "keyboard.chevron.compact.down") {
                            composing = false
                        }.labelStyle(.iconOnly).frame(width: 44, height: 44)
                    }
                    Spacer(minLength: 0)
                    if chat.busy {
                        if !chat.draft.isEmpty { Button("Læg i kø",systemImage:"text.badge.plus") { chat.queueDraft() }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44) }
                        if !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("Stop og ret",systemImage:"pencil.and.outline") {
                                chat.stopForRevision()
                                composing = true
                            }.labelStyle(.iconOnly).frame(minWidth:44,minHeight:44)
                        }
                        Button("Stop",systemImage:"stop.circle.fill") {chat.stop()}.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                    } else if chat.draft.isEmpty {
                        Button("Stemmesamtale",systemImage:"waveform.circle.fill",action: openVoice)
                            .labelStyle(.iconOnly).font(.title).frame(minWidth:44,minHeight:44)
                    } else {
                        Button {
                            if let kind = LabMediaKind.detect(chat.draft) {
                                openMedia(kind)
                            } else {
                                chat.sendFromComposer()
                            }
                        } label: {
                            Label("Send", systemImage: "arrow.up.circle.fill")
                                .labelStyle(.iconOnly).font(.title)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.tint(LabPalette.apricot)
                            .disabled((chat.current == nil && chat.engineLabel == nil && !chat.localAccessPrompt && LabMediaKind.detect(chat.draft) == nil) || chat.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }
                }.font(.title3)
            }.padding(.horizontal, 8).padding(.vertical, 4)
                .labGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        }.padding(.horizontal, 12).padding(.vertical,9)
            .background(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.58)], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .bottom).allowsHitTesting(false)
            }
    }

    private var preferences: some View {
        NavigationStack {
            List {
                Section("Websøgning") {
                    LabAutomaticSearch(owner:chat.bot.id,enabled:chat.bot.access.web && LabWeb.Settings().search).id(chat.bot.id)
                }
                Section("Udviklerværktøjer") {
                    NavigationLink("Testcenter") { LabTestCenter(chat:chat) }
                    if !chat.timing.isEmpty { Text(chat.timing).font(.caption).foregroundStyle(.secondary) }
                    NavigationLink("Aflevering · test og eksport") {
                        LabDeveloperDeliveries(chat:chat)
                    }
                }
                Section("Udseende") {
                    LabWallpaperControls()
                        .listRowBackground(Color.white.opacity(0.06))
                    Toggle("Følg den lokale sol på Hjem", isOn: $solarLight)
                    Toggle("Vis lokal regn og sne", isOn: $localWeather)
                    Link("Vejr fra Open-Meteo · bruger din omtrentlige placering", destination: URL(string: "https://open-meteo.com/")!)
                }
                Section("Modelvalg") {
                    if let label = chat.engineLabel {
                        Text("Valgt · " + label)
                        Button("Skift til iPhone") { chat.useLocal() }
                    }
                    Toggle("Vælg automatisk på iPhone",isOn:$chat.autoPick)
                    Toggle("Tillad en anden lokal model til kontrol",isOn:$chat.second).disabled(chat.models.count < 2 || chat.apple)
                    Toggle("Brug Apple til kontrol",isOn:$chat.apple).disabled(!LabApple.ready)
                    if !LabApple.ready { Text("Apples lokale model er ikke tilgængelig.").font(.caption) }
                    Text("Kun én model ad gangen. Kontrol kan tage længere tid.").font(.caption)
                    NavigationLink("Husk om mig") { LabPersonalNotes(chat: chat) }
                }
                Section("Værktøjer") {
                    NavigationLink("Indstil værktøjer") { LabToolPreferences() }
                }
                Section("Mine modeller") {
                    ForEach(chat.models) { model in
                        VStack(alignment:.leading,spacing:6) {
                            Button { chat.useLocal(); chat.autoPick = false; chat.choose(model) } label: {
                                Label(model.chatName,systemImage:chat.engineLabel == nil && !chat.autoPick && model.id == chat.selected ? "checkmark.circle.fill":"circle")
                            }.buttonStyle(.borderless)
                            if model.format == .swiftletHeretic35 { Text("Swiftlet · lokal ekspertindlæsning").font(.caption) } else {
                            Text(LabPolicy.summary(model,owner:chat.bot.id)).font(.caption).id(votes)
                            if let p = GGUFPhoneRuntime.lastProfile(for:model.id) {
                                Text("Kontekst \(p.contextTokens) · RAM \(p.sampledPeakMiB.map { String($0) } ?? "–") MiB").font(.caption)
                            }
                            Button("Slet lokal kopi",role:.destructive) { pendingModel = model }.buttonStyle(.borderless)
                            }
                        }
                    }
                    Button("Importér GGUF fra Filer",systemImage:"folder") {
                        settings = false
                        Task { try? await Task.sleep(for:.milliseconds(450)); picker = true }
                    }
                }
                Section("Hukommelse og feedback") {
                    NavigationLink("Hukommelse · \(chat.bot.name)") { LabMemory(chat:chat) }
                    Button("Nulstil lokale vurderinger",role:.destructive) { LabPolicy.reset(); votes += 1 }
                }
            }
            .scrollContentBackground(.hidden)
            .background(LabPalette.dusk.ignoresSafeArea())
            .navigationTitle("På min iPhone")
            .toolbar { Button("Færdig") {settings = false} }
            .onDisappear { chat.saveModel() }
            .alert("Slet model?",isPresented:presented($pendingModel)) {
                Button("Slet lokal kopi",role:.destructive) { if let model = pendingModel { chat.remove(model) } }
                Button("Annuller",role:.cancel) {}
            } message: { Text("Kun testappens kopi, dens måling og vurderinger fjernes. Originalen og dine samtaler bevares.") }
        }
    }
}


private struct LabScrollTarget {
    let bot: UUID
    let thread: UUID
    let request: String?

    func allows(bot: UUID, thread: UUID, request: String?, manual: Bool, following: Bool) -> Bool {
        self.bot == bot && self.thread == thread && self.request == request && !manual && following
    }
}


@MainActor private struct LabSearchReview: View {
    @ObservedObject var chat: LabChat
    let offer: LabChat.SearchOffer
    @State private var terms: String
    @Environment(\.dismiss) private var dismiss

    init(chat: LabChat, offer: LabChat.SearchOffer) {
        self.chat = chat
        self.offer = offer
        _terms = State(initialValue: offer.query)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Søgeord") {
                    TextField("Hvad skal jeg slå op?", text: $terms, axis: .vertical)
                        .lineLimit(1...5)
                    if terms.count > 400 { Text("Brug højst 400 tegn.").foregroundStyle(.secondary) }
                }
                Section {
                    Button("Søg på nettet", systemImage: "globe") {
                        dismiss()
                        chat.confirmSearch(offer, terms: terms)
                    }.disabled(terms.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || terms.count > 400 || chat.busy)
                } footer: {
                    Text("\(terms.count <= 180 ? "Har du tilsluttet en PC, prøver jeg den først. Hvis den ikke svarer eller ikke finder noget, søger din iPhone selv." : "Din iPhone søger selv, da søgningen er over 180 tegn.") Fjern private oplysninger fra søgefeltet. Jeg kan genbruge samme søgning i denne samtale i to minutter.")
                    Text(offer.exa && LabWeb.Settings().reader
                        ? "Jeg prøver DuckDuckGo og derefter Exa, hvis der mangler svar. Exa kan også læse op til to offentlige sider for at sammenligne oplysninger."
                        : "Hvis din iPhone skal søge, prøver den DuckDuckGo og derefter \(offer.exa ? "Exa" : "Brave").")
                    DisclosureGroup("Hvem får mine søgeord?") {
                        Text(offer.exa ? "På iPhone bruger jeg Exa, en søgetjeneste med et begrænset antal gratis opslag." : "På iPhone bruger jeg Brave, en søgetjeneste med din egen adgangsnøgle.")
                        if terms.count <= 180 { Text("En tilsluttet PC kan sende søgeordene videre til flere søgemaskiner.") }
                    }
                    Text("Du godkender kun dette opslag.")
                }
            }
            .navigationTitle("Søg på nettet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } } }
        }.presentationDetents([.medium, .large])
    }
}

private struct LabAttentionBar: View {
    @ObservedObject var chat: LabChat
    let quiet: Bool
    @State private var hidden = Set<String>()

    private struct Entry {
        let task: UUID
        let key: String
        let reason: LabAttention
    }

    private var next: Entry? {
        var candidate: Entry?
        for row in chat.rows.suffix(50).reversed() where !row.executing && row.owner == chat.bot.id &&
            (row.conversationID ?? LabDirectory.originalThread) == chat.bot.selected {
            guard let reason = LabAttention.classify(uncertain:row.hasUncertainChange,
                approval:row.state == .awaitingApproval && row.pending != nil,
                blocked:row.state == .needsHelp,
                incomplete:row.state == .completed && row.deliveryGap != nil,
                paused:row.state == .paused,
                due:row.state == .completed && row.followUpText?.isEmpty == false &&
                    (row.followUp.map { $0 <= Date() } ?? false)) else { continue }
            let key = "\(row.id)-\(row.runID)-\(reason.rawValue)"
            if hidden.contains(key) { continue }
            if let current = candidate, current.reason.rawValue <= reason.rawValue { continue }
            candidate = Entry(task:row.id,key:key,reason:reason)
            if reason == .uncertain { break }
        }
        return candidate
    }

    var body: some View {
        if !quiet, let entry = next {
            HStack {
                Button {
                    guard next?.key == entry.key, !chat.busy else { return }
                    chat.jump = entry.task
                } label: {
                    Label(entry.reason.title,systemImage:"arrow.up.message")
                        .frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                }.accessibilityHint("Viser opgaven uden at starte den igen.")
                Button { _ = hidden.insert(entry.key) } label: {
                    Image(systemName:"xmark").frame(width:44,height:44)
                }.accessibilityLabel("Skjul påmindelsen")
            }.font(.subheadline).padding(.horizontal).background(.thinMaterial)
        }
    }
}

@MainActor
private struct LabSearchLinks: View {
    let item: AgentRecord

    private func price(_ source: LabDeliverySource) -> String? {
        let pattern = #"(?i)(?<![\d.,])(?:\d{1,3}(?:[. ]\d{3})+|\d{1,7})(?:,\d{1,2})?\s*(?:kr\b\.?|dkk\b|eur\b|€)"#
        guard let range = source.excerpt.range(of:pattern,options:.regularExpression) else { return nil }
        return String(source.excerpt[range])
    }

    var body: some View {
        let sources = LabDeliverySource.sources(item.currentReceipts, excluding:item.deletedResults)
        if !sources.isEmpty {
            let shopping = item.goal.range(of:#"(?i)\b(pris\w*|koster|billigst\w*|tilbud|price\w*|cheapest)\b"#,options:.regularExpression) != nil
            let count = Set(sources.compactMap { $0.url.host?.lowercased() }).count
            let report = FadedEvidence.assess(sources.map { .init(url:$0.url,text:$0.excerpt,read:$0.read) },query:item.goal)
            let pairs = report.pricePairs + report.conflicts.map { ($0.0,$0.1) }
            VStack(alignment:.leading,spacing:6) {
                Text(report.summary).font(.caption)
                if let pair = pairs.first {
                    DisclosureGroup("Sammenlign de to kilder") {
                        ForEach([pair.0,pair.1],id: \.self) { index in
                            let source = sources[index]
                            Link(source.url.host ?? "Åbn kilde",destination:source.url)
                            Text(verbatim:String(source.excerpt.prefix(350))).font(.footnote).textSelection(.enabled)
                        }
                    }
                }
                Text(count == 1 ? "Kun én hjemmeside fundet" : "\(count) hjemmesider fundet")
                    .font(.caption).foregroundStyle(.secondary)
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack {
                        ForEach(sources.prefix(5)) { source in
                            Link(destination:source.url) {
                                VStack(alignment:.leading,spacing:4) {
                                    Label(source.url.host ?? "Åbn kilde",systemImage:"link")
                                    if shopping {
                                        Text(price(source) ?? "Ingen tydelig pris").bold()
                                        Text(source.excerpt).lineLimit(3).frame(width:210,alignment:.leading)
                                    }
                                }
                                .font(.footnote).padding(10).background(.thinMaterial,in:RoundedRectangle(cornerRadius:14))
                            }
                        }
                    }
                }
                if shopping {
                    Text("Beløbene er fra uddrag. Tjek variant, stand og fragt hos forhandleren.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct LabAutomaticSearch: View {
    @AppStorage private var automatic: Bool
    let enabled: Bool
    init(owner:UUID,enabled:Bool) {
        self.enabled = enabled
        _automatic = AppStorage(wrappedValue:false,LabSearchIntent.automaticKey(owner))
    }
    var body: some View {
        Toggle("Slå priser, vejr og afstande op automatisk",isOn:$automatic).disabled(!enabled && !automatic)
        Text("Gælder denne bot. Hele det korte spørgsmål kan sendes til din tilsluttede PC og eksterne søgetjenester. Undgå private oplysninger. Slå fra for at godkende hver søgning.").font(.footnote)
    }
}
