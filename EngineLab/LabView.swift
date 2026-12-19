import SwiftUI
import UniformTypeIdentifiers
import PhoneAgentCore

@main struct EngineLabApp: App {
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
                Toggle("URL Reader", isOn: $reader)
                Toggle("Lommeregner", isOn: $calculator)
            } footer: {
                Text("Du skal stadig tillade web til den enkelte besked. URL Reader bruger Exa, når Exa er slået til.")
            }
            Section("Søgetjeneste") {
                Toggle("Brug Exa MCP", isOn: $exa)
                if !exa {
                    SecureField(hasKey ? "Skift Brave-nøgle" : "Brave API-nøgle", text: $key)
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
    @State private var privateChat = false
    @State private var downloads = false
    @State private var tests = false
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
    @State private var roomContext: RoomContextSheet?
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
    @State private var pendingDelete: AgentRecord?
    @State private var pendingModel: GGUFPhoneModel?
    @State private var memoryItem: AgentRecord?
    @State private var fact = ""
    @State private var votes = 0
    @Environment(\.scenePhase) private var phase
    private var accent: Color {
        Color(hue: min(max(themeHue, 0), 360) / 360, saturation: 0.30, brightness: 0.98)
    }
    private var conversation: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    if homeVisible {
                        home.padding()
                    } else {
                    LazyVStack(alignment:.leading,spacing:22) {
                        if let packet = chat.bot.thread.handoff { LabHandoffCard(chat:chat,packet:packet) }
                        else if chat.rows.isEmpty { welcome }
                        ForEach(chat.rows,id:\.id) { item in row(item) }
                        if chat.busy {
                            HStack {
                                ProgressView()
                                Text(chat.status).font(.footnote).foregroundStyle(.secondary)
                            }
                            if !chat.preview.isEmpty { Text(chat.preview) }
                        }
                        if !chat.timing.isEmpty { Text(chat.timing).font(.caption).foregroundStyle(.secondary) }
                        Color.clear.frame(height:1).id("end")
                    }.padding()
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .disabled(talking)
                .onChange(of:chat.rows.count) { _,_ in reader.scrollTo("end") }
                .onChange(of:chat.bot.selected) { _,_ in reader.scrollTo("end") }
                .onChange(of:chat.busy) { _,_ in reader.scrollTo("end") }
                .onChange(of:chat.jump) { _,id in
                    if let id {
                        homeVisible = false
                        Task { @MainActor in
                            await Task.yield()
                            reader.scrollTo(id,anchor:.top)
                            if chat.jump == id { chat.jump = nil }
                        }
                    }
                }
                .onAppear { reader.scrollTo("end") }
            }
            .background(LabPalette.dusk.ignoresSafeArea())
            .toolbar(.hidden,for:.navigationBar)
            .safeAreaInset(edge:.top,spacing:0) { chatHeader }
            .safeAreaInset(edge:.bottom, spacing:0) {
                if homeVisible { homeNavigation } else { composer }
            }
        }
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
                            downloads:{ showMenu(false); downloads = true },
                            tests:{ speech.stop(); showMenu(false); tests = true })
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
        !privateChat && !bots && !image && !downloads && !tests && !queue && resultSheet == nil && pendingDelete == nil &&
        memoryItem == nil && !permission && chat.notice.isEmpty && speech.consent == nil &&
        chat.readReview == nil && chat.cloudRequest == nil && chat.mailRequest == nil && chat.assistant == nil
    }

    private var speakingChat: some View {
        conversation
        .voiceEvents(speech)
        .onChange(of:chatInFront) { _,front in if !front { talking = false } }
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
        speakingChat
        .tint(accent).preferredColorScheme(.dark)
        .onChange(of:phase) { _,state in
            if state != .active { speech.stop() }
            if state == .background { chat.stop(); LabVoiceGate.pressure() }
        }
        .onChange(of:chat.bot.selected) { _,_ in speech.stop() }
        .onChange(of:chat.toolChoice) { _,choice in if choice != nil { catalog = true } }
        .onChange(of:chat.busy) { _,busy in if busy { speech.stop() } }
        .onAppear { _ = LabDownloads.shared }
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

    private var sheets: some View {
        accountSheets
        .sheet(isPresented:$settings) { preferences }
        .sheet(isPresented:$bots) { LabBots(chat:chat) }
        .sheet(isPresented:$profile,onDismiss:{chat.refreshCloud()}) { LabProfile(chat:chat) }
        .sheet(isPresented:$work,onDismiss:{chat.refreshCloud()}) { LabProfile(chat:chat,openWork:true) }
        .sheet(isPresented:$computer,onDismiss:{chat.refreshCloud()}) {
            NavigationStack {
                LabComputerView(owner: chat.bot.id)
                    .toolbar { Button("Luk") { computer = false } }
            }
        }
        .sheet(isPresented:$connections,onDismiss:{ if chat.connection != nil { composing = true } }) {
            LabConnections(owner:chat.bot.id,servicesAllowed:chat.bot.access.services,cloudAllowed:chat.bot.access.cloud) { chat.grant($0) }
        }
        .sheet(isPresented:$queue) { LabQueueView(chat:chat) }
        .sheet(isPresented:$tests) { LabTestCenter(chat:chat) }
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
        .fullScreenCover(isPresented:$image) {
            LabImageInput(camera:camera) { result in
                switch result {
                case .success(let text):
                    chat.attachment = text; chat.revise = nil; chat.web = false; chat.connection = nil
                case .failure(let error): chat.notice = error.localizedDescription
                }
            }
        }
        .fullScreenCover(isPresented:$privateChat) { LabPrivateChat() }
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
        activeChat
        .sheet(isPresented:$cloud,onDismiss:{chat.refreshCloud()}) {
            LabCloudView(owner:chat.bot.id)
        }
        .sheet(isPresented:$catalog,onDismiss:{chat.toolChoice = nil}) {
            LabCatalogPicker(owner:chat.bot.id,goal:chat.draft,generate:chat.current == nil ? nil : chat.proposeTool,
                             initialID:chat.toolChoice,allowCloud:chat.cloudLabel != nil && chat.bot.access.cloud) { chat.grant($0) }
        }
        .sheet(item:$resultSheet) { LabResultReview(chat:chat,source:$0) }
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
        sheets
        .onChange(of: shortcutInbox.drafts.first?.id, initial: true) { _, _ in
            receiveShortcutDraft()
        }
        .onChange(of: chat.busy) { _, busy in
            if !busy { receiveShortcutDraft() }
        }
        .alert("Mailadgang til denne besked",isPresented:presented($chat.mailRequest),presenting:chat.mailRequest) { question in
            if let grant = chat.quickMail, chat.current != nil || chat.cloudLabel != nil {
                Button("Læs én gang · \(grant.label)") {
                    chat.confirmMail(grant,question:question)
                }
            }
            Button("Kontrollér eller vælg Gmail") { chat.showAccess(gmail:true) }
            Button("Annuller",role:.cancel) { chat.quickMail = nil }
        } message: { _ in
            Text("Din besked er bevaret. Vælg en konto for at læse mail til denne opgave. Der bliver ikke sendt noget.")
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
            Button("OK") { chat.notice = "" }
        } message: { Text(chat.notice) }
    }
    private func showMenu(_ open:Bool) {
        composing = false
        withAnimation(reduced ? nil : .snappy(duration:0.26)) { drawer = open }
    }
    private var chatHeader: some View {
        HStack(alignment:.top) {
            Button { showMenu(true) } label: {
                Image(systemName:"line.3.horizontal").frame(width:44,height:44)
            }.accessibilityLabel("Åbn menu")
            Spacer(minLength:4)
            Button { profile = true } label: {
                VStack(spacing:1) {
                    LabSpeakingPortrait(meter:speech.meter,bot:chat.bot,mood:mood,animate:chatInFront)
                        .scaleEffect(composing ? 0.62 : 0.93).frame(height:composing ? 44 : 64).id(chat.bot.id)
                    if !composing {
                        Text(chat.bot.name).font(.headline)
                        Text(threadName).font(.caption).foregroundStyle(.secondary)
                    }
                }.lineLimit(1)
            }.buttonStyle(.plain).disabled(chat.busy).accessibilityLabel("Åbn profil. \(chat.bot.name), \(threadName)")
            Spacer(minLength:4)
            Button { if chat.navigate({ $0.addThread() }) { homeVisible = false } } label: {
                Image(systemName:"square.and.pencil").frame(width:44,height:44)
            }.accessibilityLabel("Ny tråd").disabled(chat.busy)
        }.foregroundStyle(.white).padding(.horizontal).padding(.vertical,6).labGlass(in: Rectangle())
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
        if composing || !chat.draft.isEmpty { return .typing }
        guard let last = chat.rows.last else { return .idle }
        switch last.state {
        case .awaitingApproval, .needsHelp: return .waiting
        case .completed: return .finished
        default: return .paused
        }
    }
    private func presented<T>(_ value:Binding<T?>) -> Binding<Bool> {
        Binding(get:{value.wrappedValue != nil},set:{ if !$0 {value.wrappedValue = nil} })
    }

    private func receiveShortcutDraft() {
        guard !chat.busy, let incoming = shortcutInbox.drafts.first else { return }
        homeVisible = false
        drawer = false
        if !incoming.text.isEmpty {
            if !chat.draft.isEmpty { chat.draft += "\n\n" }
            chat.draft += incoming.text
        }
        shortcutInbox.drafts.removeFirst()
    }

    private var skyGreeting: some View {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let hour = Calendar.current.component(.hour, from: context.date)
                let evening = (18..<23).contains(hour)
                let night = hour < 5 || hour >= 23
                let elevation = solarLocation.point.map {
                    LabSolarLight.elevation(at: context.date, latitude: $0.latitude, longitude: $0.longitude)
                }
                let glow: Color = elevation.map { height in
                    if height < -7 { return .indigo }
                    if height < 7 { return Color(red: 1, green: 0.32, blue: 0.13) }
                    return .cyan
                } ?? (evening ? .orange : night ? .indigo : .cyan)
                VStack(alignment: .leading, spacing: 12) {
                    GeometryReader { geometry in
                        Ellipse()
                            .fill(LinearGradient(colors: [
                                .clear, glow
                            ], startPoint: .top, endPoint: .bottom))
                            .frame(width: geometry.size.width * 1.4, height: 110)
                            .offset(x: -geometry.size.width * 0.2, y: -65)
                    }
                    .frame(height: 52).overlay {
                        if localWeather, let precipitation, precipitation != .dry {
                            LabWeatherVeil(condition: precipitation)
                        }
                    }.clipped().accessibilityHidden(true)
                    Text(night ? "Godnat" : hour < 10 ? "Godmorgen" : evening ? "God aften" : "Goddag")
                        .font(.system(.largeTitle, design: .serif).weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                }
            }
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 18) {
            skyGreeting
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
            Button {
                homeVisible = false
                Task { @MainActor in await Task.yield(); composing = true }
            } label: {
                HStack(spacing: 10) {
                    LabSpeakingPortrait(meter: speech.meter, bot: chat.bot, mood: mood, animate: !reduced)
                        .frame(width: 38, height: 38).clipShape(Circle()).accessibilityHidden(true)
                    Text("Hvad vil du lave?")
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                        .labGlass(in: Capsule())
                }
            }.buttonStyle(.plain)
            if let recent = chat.ownerRows.last {
                Button {
                    if chat.openTask(recent) { homeVisible = false }
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Fortsæt arbejdet", systemImage: "arrow.up.right")
                        Text(recent.goal).font(.title2.weight(.semibold)).lineLimit(3)
                    }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                     .labGlass(in: RoundedRectangle(cornerRadius: 18))
                }.buttonStyle(.plain).disabled(chat.busy)
            }
            Button("Forbind en tjeneste", systemImage: "puzzlepiece.extension") { connections = true }
            LabEventInbox(chat: chat) { homeVisible = false }
        }
    }

    private var homeNavigation: some View {
        HStack {
            Button("Chat", systemImage: "bubble.left") { homeVisible = false }
            Spacer()
            Button("Arbejde", systemImage: "tray.full") { work = true }
            Spacer()
            Button("Bibliotek", systemImage: "books.vertical") { downloads = true }
        }.font(.subheadline).padding().labGlass(in: Rectangle())
    }

    private var welcome: some View {
        VStack(alignment:.leading,spacing:16) {
            Label(chat.cloudLabel ?? "PÅ DENNE IPHONE",systemImage:chat.cloudLabel == nil ? "iphone":"cloud").font(.caption.bold()).foregroundStyle(accent)
            Button { profile = true } label: {
                Label(chat.bot.name, systemImage: "person.crop.circle")
            }.accessibilityHint("Åbn bottens profil og aktivitet")
            if chat.current == nil && chat.cloudLabel == nil {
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
            Text(chat.cloudLabel == nil ? "Chat, regning og lokale dokumenter · uden PC" : "Direkte fra iPhone over internet · du godkender før deling").font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func row(_ item:AgentRecord) -> some View {
        VStack(alignment:.leading,spacing:10) {
            Text(item.goal).padding(13).background(.indigo.opacity(0.6),in:RoundedRectangle(cornerRadius:20))
                .frame(maxWidth:.infinity,alignment:.trailing)
            ForEach(Array(item.clarifications.enumerated()),id:\.offset) { entry in
                Text(entry.element).font(.callout).foregroundStyle(accent).frame(maxWidth:.infinity,alignment:.trailing)
            }
            Text(item.cloudProvider ?? chat.models.first(where:{ $0.id == item.model })?.name ?? "Tidligere model")
                .font(.caption.bold()).foregroundStyle(accent)
            if !item.answer.isEmpty { LabAnswer(text:item.answer).textSelection(.enabled) }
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
            if item.state != .completed { Text(item.message).font(.callout).foregroundStyle(.secondary) }
            if item.state == .awaitingApproval, let action = item.pending {
                Text(action.tool + "\n" + action.input).font(.caption)
                Button("Godkend dette trin") { chat.send(resuming:item,approve:true) }.disabled(chat.busy)
                Button("Afvis",role:.destructive) { chat.refuse(item) }.disabled(chat.busy)
            } else if item.state == .paused || item.state == .queued || chat.incompleteReads.contains(item.id) {
                Button("Fortsæt opgave",systemImage:"arrow.clockwise") { chat.send(resuming:item) }.disabled(chat.busy)
            }
            if !item.receipts.isEmpty {
                DisclosureGroup("Værktøjer og dokumenter · \(item.receipts.count)") {
                    ForEach(item.receipts) { r in
                        VStack(alignment:.leading) {
                            Label(r.tool,systemImage:r.verified ? "checkmark.circle" : "questionmark.circle")
                            if r.verified && (r.tool.hasPrefix("catalog_read") || r.tool.hasPrefix("mcp_read") || r.tool == "service_read") {
                                LabReceiptView(output:r.output)
                            } else { Text(verbatim:r.output).font(.caption).textSelection(.enabled) }
                            if r.tool == "document_create", let url = chat.file(item,r.id) {
                                ShareLink("Del dokument",item:url)
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }
                }.font(.callout)
            }
            HStack(spacing:18) {
                if item.state == .completed {
                    Button("Godt svar",systemImage:"hand.thumbsup") { LabPolicy.rate(item,positive:true); votes += 1 }
                    Button("Dårligt svar",systemImage:"hand.thumbsdown") { LabPolicy.rate(item,positive:false); votes += 1 }
                    Button("Husk",systemImage:"bookmark") { fact = ""; memoryItem = item }
                    Button(speech.active == item.id ? "Stop oplæsning" : "Læs op",systemImage:speech.active == item.id ? "stop.fill" : "speaker.wave.2") {
                        speech.toggle(item,bot:chat.bot)
                    }
                }
                if [.completed,.needsHelp].contains(item.state), item.isSharedExcerpt != true,
                   (item.model == chat.selected || item.cloudProvider != nil) {
                    Button("Ret opgave",systemImage:"pencil") { chat.revise = item.id; chat.web = false; chat.attachment = nil; chat.connection = nil }
                }
                Spacer()
                Menu {
                    if item.state == .completed, !item.answer.isEmpty {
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
                        guard let end = chat.rows.firstIndex(where: { $0.id == item.id }) else { return }
                        let context = chat.rows[...end].map { row in
                            "Bruger: \(row.goal)\nAssistent: \(row.answer)"
                        }.joined(separator: "\n\n")
                        if chat.navigate({ $0.addThread() }) { chat.attachment = context }
                    }.disabled(item.answer.isEmpty)
                    Button("Brug forbindelse",systemImage:"link") { connections = true }
                    Button("Slet",systemImage:"trash",role:.destructive) { speech.stop(); pendingDelete = item }
                } label: { Image(systemName:"ellipsis") }.accessibilityLabel("Flere handlinger")
            }.labelStyle(.iconOnly).buttonStyle(.bordered).disabled(chat.busy)
        }
    }

    @ViewBuilder private var composer: some View {
        if talking {
            LabTalkBar(chat:chat,speech:speech,capturing:$capturing) { talking = false }
                .id(chat.bot.selected)
        } else { textComposer }
    }

    private var textComposer: some View {
        VStack(alignment:.leading,spacing:8) {
            if speech.active != nil {
                Button(speech.playing ? "Stop oplæsning" : "Stop klargøring af lyd",systemImage:"stop.circle.fill") {
                    speech.stop()
                }.buttonStyle(.bordered)
            }
            HStack {
                Menu {
                    Button("Lokale modeller",systemImage:"iphone") { settings = true }
                    Button("Stemmestudie",systemImage:"waveform") { studio = StudioSheet() }.disabled(chat.busy)
                    Button("Cloud · OpenRouter og NVIDIA",systemImage:"cloud") { cloud = true }
                    if chat.cloudLabel != nil {
                        Button("Skift til iPhone",systemImage:"iphone.gen3") { chat.useLocal() }
                    }
                } label: {
                    Label(chat.cloudLabel ?? (chat.autoPick ? "Auto · iPhone" : (chat.current?.name ?? "Vælg model")),systemImage:chat.cloudLabel == nil ? "iphone":"cloud").lineLimit(1)
                }
                Spacer()
                Menu {
                    ForEach(LabEffort.allCases,id:\.self) { effort in
                        Button(effort.rawValue) { chat.navigate { try $0.editThread(chat.bot.selected) { $0.effort = effort } } }
                    }
                } label: { Label((chat.bot.thread.effort ?? .auto).rawValue,systemImage:"gauge.with.dots.needle.50percent") }
                Button("Botforbindelser",systemImage:"link") {
                    composing = false
                    chat.showAccess()
                }.labelStyle(.iconOnly).frame(minWidth:42,minHeight:42)
            }.font(.footnote.bold()).disabled(chat.busy)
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
            HStack(alignment:.bottom) {
                Menu {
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
                    Button("Brug web én gang",systemImage:"globe") {
                        let settings = LabWeb.Settings()
                        let brave = (try? LabWeb.braveCredential()) != nil
                        if settings.enabledSpecs(brave: brave).isEmpty {
                            chat.notice = "Aktivér Exa eller tilføj en Brave-nøgle under Indstillinger → Værktøjer."
                        } else {
                            permission = true
                        }
                    }
                        .disabled(!chat.bot.access.web || chat.connection != nil || chat.attachment != nil || chat.revise != nil)
                    Button("Find værktøj",systemImage:"sparkles") { catalog = true }
                        .disabled(!chat.bot.access.services || chat.attachment != nil || chat.revise != nil)
                    Button("Svar uden at søge efter værktøjer",systemImage:"text.bubble") { chat.send() }
                        .disabled(chat.draft.isEmpty || chat.connection != nil || chat.web)
                    Button("Hent model",systemImage:"arrow.down.circle") { downloads = true }
                    Button("Læg tekst i kø",systemImage:"text.badge.plus") { chat.queueDraft() }.disabled(chat.draft.isEmpty)
                } label: { Image(systemName:"plus.circle") }.accessibilityLabel("Vedhæft og brug værktøjer").disabled(chat.busy)
                TextField("Skriv til \(chat.bot.name)…",text:$chat.draft,axis:.vertical).lineLimit(1...6).focused($composing)
                if chat.busy {
                    if !chat.draft.isEmpty { Button("Læg i kø",systemImage:"text.badge.plus") { chat.queueDraft() }.labelStyle(.iconOnly) }
                    Button("Stop",systemImage:"stop.circle.fill") {chat.stop()}.labelStyle(.iconOnly)
                } else {
                    if chat.draft.isEmpty {
                        Button("Stemmesamtale",systemImage:"waveform.circle.fill") {
                            composing = false
                            speech.stop()
                            speech.error = nil
                            talking = true
                        }.labelStyle(.iconOnly).font(.title).frame(minWidth:42,minHeight:42)
                    }
                    Button("Send",systemImage:"arrow.up.circle.fill") {chat.sendFromComposer()}.labelStyle(.iconOnly)
                        .disabled((chat.current == nil && chat.cloudLabel == nil && !chat.localAccessPrompt) || chat.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }.font(.title3).padding(12).background(.white.opacity(0.07),in:RoundedRectangle(cornerRadius:21))
        }.padding(.horizontal).padding(.vertical,9).labGlass(in: Rectangle())
    }

    private var preferences: some View {
        NavigationStack {
            List {
                Section("Udseende") {
                    LabPalette.dusk.frame(height: 52).clipShape(RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                    Slider(value: $themeHue, in: 0...360, step: 1) { Text("Baggrundsfarve") }
                        .tint(accent)
                        .accessibilityValue("\(Int(themeHue)) grader")
                    Button("Gendan blomme") { themeHue = LabPalette.plum }
                    Toggle("Følg den lokale sol på Hjem", isOn: $solarLight)
                    Toggle("Vis lokal regn og sne", isOn: $localWeather)
                    Link("Vejr fra Open-Meteo · bruger din omtrentlige placering", destination: URL(string: "https://open-meteo.com/")!)
                }
                Section("Modelvalg") {
                    if let label = chat.cloudLabel {
                        Text("Cloud er valgt · " + label)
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
                                Label(model.name,systemImage:model.id == chat.selected ? "checkmark.circle.fill":"circle")
                            }.buttonStyle(.borderless)
                            if model.format == .swiftletHeretic35 { Text("Swiftlet · lokal ekspertindlæsning").font(.caption) } else {
                            Text(LabPolicy.summary(model)).font(.caption).id(votes)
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
