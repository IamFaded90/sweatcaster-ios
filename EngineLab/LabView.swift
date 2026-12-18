import SwiftUI
import UniformTypeIdentifiers
import PhoneAgentCore

@main struct EngineLabApp: App {
    var body: some Scene {
        WindowGroup { LabView() }
    }
}

struct LabView: View {
    @StateObject private var chat = LabChat()
    @State private var picker = false
    @State private var settings = false
    @State private var permission = false
    @State private var pendingDelete: AgentRecord?
    @State private var pendingModel: GGUFPhoneModel?
    @State private var memoryItem: AgentRecord?
    @State private var fact = ""
    @State private var votes = 0
    @Environment(\.scenePhase) private var phase
    private let accent = Color(red:0.72,green:0.64,blue:1)
    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:22) {
                        if chat.rows.isEmpty { welcome }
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
                .scrollDismissesKeyboard(.interactively)
                .onChange(of:chat.rows.count) { _,_ in reader.scrollTo("end") }
                .onChange(of:chat.busy) { _,_ in reader.scrollTo("end") }
                .onAppear { reader.scrollTo("end") }
            }
            .background(LinearGradient(colors:[Color(red:0.08,green:0.10,blue:0.18),Color(red:0.025,green:0.03,blue:0.06)],startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea())
            .navigationTitle("FadedAI Test").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarLeading) {
                    Button("Modeller",systemImage:"cpu") { settings = true }.disabled(chat.busy)
                }
                ToolbarItem(placement:.topBarTrailing) {
                    Button("Ny kontekst",systemImage:"square.and.pencil") {
                        chat.resetContext()
                        chat.notice = "Ny kontekst. Tidligere opgaver ligger stadig i historikken."
                    }.disabled(chat.busy)
                }
            }
            .safeAreaInset(edge:.bottom, spacing:0) { composer }
        }
        .tint(accent).preferredColorScheme(.dark)
        .onChange(of:phase) { _,state in
            if state == .background { chat.stop(); GGUFPhoneRuntime.releaseIdleWeights() }
        }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification)) { _ in
            GGUFPhoneRuntime.releaseIdleWeights()
        }
        .sheet(isPresented:$settings) { preferences }
        .fileImporter(isPresented:$picker,allowedContentTypes:[.data]) { result in
            switch result {
            case .success(let url): chat.load(url)
            case .failure(let error): chat.notice = error.localizedDescription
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
        } message: { Text("Kan bruges i senere lokale samtaler og slettes under Modeller.") }
        .alert("Web til næste besked?",isPresented:$permission) {
            Button("Tillad én gang") { chat.web = true }
            Button("Annuller",role:.cancel) {}
        } message: { Text("Offentlige søgeord og links kan deles med Exa. Brug kun offentlige oplysninger. Filer og gemt hukommelse holdes ude.") }
        .alert("FadedAI Test",isPresented:Binding(get:{ !chat.notice.isEmpty },set:{ if !$0 { chat.notice = "" } })) {
            Button("OK") { chat.notice = "" }
        } message: { Text(chat.notice) }
    }
    private func presented<T>(_ value:Binding<T?>) -> Binding<Bool> {
        Binding(get:{value.wrappedValue != nil},set:{ if !$0 {value.wrappedValue = nil} })
    }

    private var welcome: some View {
        VStack(alignment:.leading,spacing:16) {
            Label("PÅ DENNE IPHONE",systemImage:"iphone").font(.caption.bold()).foregroundStyle(accent)
            Text(chat.current == nil ? "Vælg en lokal model" : "Hvad skal vi prøve?").font(.largeTitle.bold())
            if chat.current == nil {
                Text("Importér en GGUF-fil fra Filer. Testappen bruger sin egen kopi og har ingen adgang til modellerne i din normale FadedAI.")
                Button("Importér GGUF",systemImage:"square.and.arrow.down") { picker = true }.buttonStyle(.borderedProminent).foregroundStyle(.black)
            } else {
                Text("Skriv direkte eller vedhæft en tekstfil. Prøv at sammenligne to tilbud og ret derefter fragten.")
                Button("Vis eksempel",systemImage:"text.bubble") { chat.draft = "A koster 420 kr. plus 35 i fragt. B koster 435 kr. plus 10 i fragt. Sammenlign totalerne og gem anbefalingen." }
            }
            Text("Chat, regning og lokale dokumenter · uden PC").font(.footnote).foregroundStyle(.secondary)
        }.padding(.top,40)
    }

    @ViewBuilder private func row(_ item:AgentRecord) -> some View {
        VStack(alignment:.leading,spacing:10) {
            Text(item.goal).padding(13).background(.indigo.opacity(0.6),in:RoundedRectangle(cornerRadius:20))
                .frame(maxWidth:.infinity,alignment:.trailing)
            ForEach(Array(item.clarifications.enumerated()),id:\.offset) { entry in
                Text(entry.element).font(.callout).foregroundStyle(accent).frame(maxWidth:.infinity,alignment:.trailing)
            }
            Text(chat.models.first(where:{ $0.id == item.model })?.name ?? "Tidligere model")
                .font(.caption.bold()).foregroundStyle(accent)
            if !item.answer.isEmpty { Text(item.answer).textSelection(.enabled) }
            if item.state != .completed { Text(item.message).font(.callout).foregroundStyle(.secondary) }
            if item.state == .awaitingApproval, let action = item.pending {
                Text(action.tool + "\n" + action.input).font(.caption)
                Button("Godkend dette trin") { chat.send(resuming:item,approve:true) }.disabled(chat.busy)
            } else if item.state == .paused || item.state == .queued {
                Button("Fortsæt opgave",systemImage:"arrow.clockwise") { chat.send(resuming:item) }.disabled(chat.busy)
            }
            if !item.receipts.isEmpty {
                DisclosureGroup("Værktøjer og dokumenter · \(item.receipts.count)") {
                    ForEach(item.receipts) { r in
                        VStack(alignment:.leading) {
                            Label(r.tool,systemImage:r.verified ? "checkmark.circle" : "questionmark.circle")
                            Text(r.output).font(.caption).textSelection(.enabled)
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
                }
                if [.completed,.needsHelp].contains(item.state), item.model == chat.selected {
                    Button("Ret opgave",systemImage:"pencil") { chat.revise = item.id; chat.web = false; chat.attachment = nil }
                }
                Spacer()
                Button("Slet",systemImage:"trash",role:.destructive) { pendingDelete = item }
            }.labelStyle(.iconOnly).buttonStyle(.bordered).disabled(chat.busy)
        }
    }

    private var composer: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Button { settings = true } label: {
                    Label(chat.autoPick ? "Auto · iPhone" : (chat.current?.name ?? "Vælg model"),systemImage:"cpu").lineLimit(1)
                }
                Spacer()
                Button(chat.web ? "Web til" : "Web",systemImage:"globe") {
                    if chat.web {chat.web = false} else {permission = true}
                }.disabled(chat.attachment != nil || chat.revise != nil)
            }.font(.footnote.bold()).disabled(chat.busy)
            if chat.attachment != nil || chat.revise != nil {
                Button(chat.revise != nil ? "Ret samme opgave" : "Tekstfil vedhæftet",systemImage:"xmark.circle") { chat.revise = nil; chat.attachment = nil }
            }
            HStack(alignment:.bottom) {
                Button("Vedhæft",systemImage:"plus.circle") { chat.web = false; picker = true }
                    .labelStyle(.iconOnly).disabled(chat.busy)
                TextField("Skriv til FadedAI…",text:$chat.draft,axis:.vertical).lineLimit(1...6)
                if chat.busy {
                    Button("Stop",systemImage:"stop.circle.fill") {chat.stop()}.labelStyle(.iconOnly)
                } else {
                    Button("Send",systemImage:"arrow.up.circle.fill") {chat.send()}.labelStyle(.iconOnly)
                        .disabled(chat.current == nil || chat.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }.font(.title3).padding(12).background(.white.opacity(0.07),in:RoundedRectangle(cornerRadius:21))
        }.padding(.horizontal).padding(.vertical,9).background(.ultraThinMaterial)
    }

    private var preferences: some View {
        NavigationStack {
            List {
                Section("Modelvalg") {
                    Toggle("Vælg automatisk på iPhone",isOn:$chat.autoPick)
                    Toggle("Tillad en anden lokal model til kontrol",isOn:$chat.second).disabled(chat.models.count < 2 || chat.apple)
                    Toggle("Brug Apple til kontrol",isOn:$chat.apple).disabled(!LabApple.ready)
                    if !LabApple.ready { Text("Apples lokale model er ikke tilgængelig.").font(.caption) }
                    Text("Kun én model ad gangen. Kontrol kan tage længere tid.").font(.caption)
                }
                Section("Mine modeller") {
                    ForEach(chat.models) { model in
                        VStack(alignment:.leading,spacing:6) {
                            Button { chat.autoPick = false; chat.choose(model) } label: {
                                Label(model.name,systemImage:model.id == chat.selected ? "checkmark.circle.fill":"circle")
                            }.buttonStyle(.borderless)
                            Text(LabPolicy.summary(model)).font(.caption).id(votes)
                            if let p = GGUFPhoneRuntime.lastProfile(for:model.id) {
                                Text("Kontekst \(p.contextTokens) · RAM \(p.sampledPeakMiB.map { String($0) } ?? "–") MiB").font(.caption)
                            }
                            Button("Slet lokal kopi",role:.destructive) { pendingModel = model }.buttonStyle(.borderless)
                        }
                    }
                    Button("Importér GGUF fra Filer",systemImage:"folder") {
                        settings = false
                        Task { try? await Task.sleep(for:.milliseconds(450)); picker = true }
                    }
                }
                Section("Hukommelse og feedback") {
                    ForEach(chat.facts) { f in
                        Text(f.text)
                        Button("Glem",role:.destructive) { chat.forget(f) }
                    }
                    Button("Nulstil lokale vurderinger",role:.destructive) { LabPolicy.reset(); votes += 1 }
                }
            }
            .navigationTitle("På min iPhone")
            .toolbar { Button("Færdig") {settings = false} }
            .alert("Slet model?",isPresented:presented($pendingModel)) {
                Button("Slet lokal kopi",role:.destructive) { if let model = pendingModel { chat.remove(model) } }
                Button("Annuller",role:.cancel) {}
            } message: { Text("Kun testappens kopi, dens måling og vurderinger fjernes. Originalen og dine samtaler bevares.") }
        }
    }
}
