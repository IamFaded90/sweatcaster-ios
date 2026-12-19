import SwiftUI
import PhoneAgentCore
import WebKit

enum LabPalette {
    static let hueKey = "lab.appearance.hue"
    static let plum = 310.0
    static var dusk: some View { LabThemeBackground() }
}

private struct LabThemeBackground: View {
    @AppStorage(LabPalette.hueKey) private var degrees = LabPalette.plum
    var body: some View {
        let hue = min(max(degrees, 0), 360) / 360
        LinearGradient(colors: [
            Color(hue: hue, saturation: 0.48, brightness: 0.23),
            Color(hue: hue, saturation: 0.42, brightness: 0.155),
            Color(hue: hue, saturation: 0.38, brightness: 0.10)
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

private struct LabGlass<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @ViewBuilder func body(content: Content) -> some View {
        if opaque {
            content.background(Color(uiColor: .secondarySystemBackground), in: shape)
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26, *) {
                content.glassEffect(.regular, in: shape)
            } else {
                content.background(.regularMaterial, in: shape)
            }
            #else
            content.background(.regularMaterial, in: shape)
            #endif
        }
    }
}

extension View {
    func labGlass<S: Shape>(in shape: S) -> some View { modifier(LabGlass(shape: shape)) }
}

private enum LabProfileTab: String, CaseIterable {
    case history = "Arbejde", approvals = "Godkendelser", computer = "Computer", plans = "Planer", personal = "Profil"
    var icon: String {
        switch self {
        case .history: "list.bullet"
        case .approvals: "checkmark.shield"
        case .computer: "desktopcomputer"
        case .plans: "clock.arrow.circlepath"
        case .personal: "person.crop.circle"
        }
    }
}

struct LabProfile: View {
    @ObservedObject var chat: LabChat
    @Environment(\.dismiss) private var dismiss
    @State private var tab = LabProfileTab.personal
    @State private var editing = false
    @State private var connections = false
    @State private var browser = false
    @State private var cloud = false
    @State private var workFilter = "I gang"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    init(chat: LabChat, openWork: Bool = false) {
        self.chat = chat
        _tab = State(initialValue: openWork ? .history : .personal)
    }
    private var waiting: [AgentRecord] { chat.ownerRows.filter { $0.state == .awaitingApproval } }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing:18) {
                    if tab != .history {
                    Button { editing = true } label: {
                        LabCompanion(look:chat.bot.look,mood:waiting.isEmpty ? .idle : .waiting,animate:!editing && !connections && !browser,appearance:chat.bot.appearance)
                            .scaleEffect(1.48).frame(width:116,height:110)
                            .overlay(alignment:.bottomTrailing) { Image(systemName:"pencil").padding(9).labGlass(in:Circle()) }
                    }.accessibilityLabel("Rediger udseende")
                    VStack(spacing:4) {
                        Text(chat.bot.name).font(.title.bold())
                        Label(chat.cloudLabel ?? chat.current?.name ?? "Vælg en lokal model",systemImage:chat.cloudLabel == nil ? "iphone":"cloud").font(.caption).foregroundStyle(.secondary)
                    }
                    }
                    Picker("Botprofil",selection:$tab) {
                        ForEach(LabProfileTab.allCases,id:\.self) { section in
                            Image(systemName:section.icon).accessibilityLabel(section.rawValue).tag(section)
                        }
                    }.pickerStyle(.segmented)
                    Text(tab.rawValue).font(.title2.bold()).frame(maxWidth:.infinity,alignment:.leading)
                    switch tab {
                    case .personal: personal
                    case .history: work
                    case .approvals: activity(waiting)
                    case .computer: workspace
                    case .plans: LabPlans(chat:chat,leave:{ dismiss() })
                    }
                }.padding(.horizontal).padding(.bottom,32)
            }
            .background(LabPalette.dusk.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Luk") { dismiss() } } }
            .sheet(isPresented:$editing) { LabBots(chat:chat,editCurrent:true) }
            .sheet(isPresented:$connections,onDismiss:{ if chat.connection != nil { dismiss() } }) {
                LabConnections(owner:chat.bot.id,servicesAllowed:chat.bot.access.services,cloudAllowed:chat.bot.access.cloud) { grant in chat.grant(grant) }
            }
            .sheet(isPresented:$browser) { LabPrivateBrowser() }
            .sheet(isPresented:$cloud,onDismiss:{ chat.refreshCloud() }) { LabCloudView(owner:chat.bot.id) }
            .alert("FadedAI Test",isPresented:Binding(get:{ !chat.notice.isEmpty },set:{ if !$0 { chat.notice = "" } })) {
                Button("OK") { chat.notice = "" }
            } message: { Text(chat.notice) }
        }
    }
    private var work: some View {
        let ordered = chat.ownerRows.filter { item in
            switch item.state {
            case .queued, .running: return workFilter == "I gang"
            case .awaitingApproval, .paused, .needsHelp: return workFilter == "Til dig"
            case .completed: return workFilter == "Afsluttet"
            }
        }.sorted { $0.created > $1.created }
        let focus = ordered.first { $0.state == .running } ?? ordered.first { $0.state == .awaitingApproval } ?? ordered.first
        return VStack(alignment: .leading, spacing: 18) {
            Picker("Opgaver", selection: $workFilter) {
                ForEach(["Til dig", "I gang", "Afsluttet"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented)
            if let focus {
                VStack(alignment: .leading, spacing: 12) {
                    Label(focus.state == .awaitingApproval ? "Venter på dig" : "Seneste opgave",
                          systemImage: focus.state == .awaitingApproval ? "hand.raised" : "clock")
                        .font(.subheadline.weight(.semibold))
                    Text(focus.goal).font(.title2.bold())
                    if let progress = focus.verifiedPlanProgress {
                        ProgressView(value: Double(progress.done), total: Double(progress.total))
                            .progressViewStyle(.linear).tint(.mint)
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: progress.done)
                            .accessibilityLabel("Bekræftede plantrin")
                            .accessibilityValue("\(progress.done) af \(progress.total)")
                        Text("\(progress.done) af \(progress.total) plantrin bekræftet").font(.caption.monospacedDigit())
                    } else if focus.state == .running {
                        Label("Arbejder", systemImage: "gearshape.2")
                    }
                    if let plan = focus.workPlan, !plan.tools.isEmpty {
                        DisclosureGroup(plan.planSource == "model" ? "Agentens arbejdsplan" : "Forventede trin") {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(plan.tools.indices, id: \.self) { index in
                                    HStack(alignment: .firstTextBaseline) {
                                        Text("\(index + 1)").font(.caption.monospacedDigit())
                                        Text(Self.stepTitle(plan.tools[index]))
                                    }
                                }
                                if let criterion = plan.completionCheck, !criterion.isEmpty {
                                    Label(criterion, systemImage: "flag.checkered")
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    Text(focus.message).font(.callout)
                    Button(focus.state == .awaitingApproval ? "Gennemgå i chatten" : "Åbn tråden") {
                        if chat.openTask(focus) { dismiss() }
                    }.buttonStyle(.borderedProminent).disabled(chat.busy)
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                .labGlass(in: RoundedRectangle(cornerRadius: 22))
                let remaining = ordered.filter { $0.id != focus.id }
                if !remaining.isEmpty {
                    Text("Øvrige opgaver").font(.headline)
                    activity(remaining)
                }
            } else {
                ContentUnavailableView(workFilter == "Til dig" ? "Intet venter på dig" :
                    workFilter == "I gang" ? "Ingen aktive opgaver" : "Ingen afsluttede opgaver",
                    systemImage: "tray")
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: focus?.id)
    }
    private static func stepTitle(_ tool: String) -> String {
        switch tool {
        case "web_search": "Søg på nettet"
        case "web_read": "Læs kilden"
        case "mail_find": "Find relevante mails"
        case "mail_read": "Læs mailtråden"
        case "source_read": "Læs det valgte bilag"
        case "workspace_list": "Find arbejdsfiler"
        case "workspace_read": "Læs arbejdsfilen"
        case "calculator": "Kontrollér beregningen"
        case "document_create": "Opret dokumentet"
        default: tool.replacingOccurrences(of: "_", with: " ")
        }
    }
    private var personal: some View {
        LazyVGrid(columns:[GridItem(.adaptive(minimum:148),spacing:12)],spacing:12) {
            Button { editing = true } label: {
                tile("Personlighed",chat.bot.role.isEmpty ? "Rolle og udseende" : chat.bot.role,"sparkles",.purple)
            }
            NavigationLink { LabVoiceStudio(chat:chat,bot:chat.bot) } label: {
                tile("Stemmestudie",chat.bot.speech.choice.name,"waveform",.pink)
            }
            NavigationLink { LabMemory(chat:chat) } label: {
                tile("Hukommelse","\(chat.facts.count) gemt","brain",.blue)
            }
            NavigationLink("Arbejdsrum") { LabRooms(chat: chat) }
            NavigationLink { LabRoutineCatalog(chat: chat) } label: {
                Label("Skabeloner", systemImage: "square.grid.2x2")
            }
            NavigationLink { LabSkills(chat:chat) } label: {
                tile("Skills","\((chat.bot.skills ?? []).filter(\.enabled).count) aktive metoder","wand.and.stars",.teal)
            }
            Button { connections = true } label: {
                tile("Forbindelser","Konti, MCP og adgang","link",.indigo)
            }
            Button { cloud = true } label: {
                tile("Cloud",chat.cloudLabel ?? "OpenRouter og NVIDIA","cloud",.blue)
            }
            NavigationLink { LabAccessPanel(chat:chat) } label: {
                tile("Rettigheder","Vælg, hvad botten må bruge","checkmark.shield",.mint)
            }
        }.buttonStyle(.plain)
    }
    private func tile(_ title:String,_ detail:String,_ icon:String,_ tint:Color) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Image(systemName:icon).font(.title2)
            Text(title).font(.headline).minimumScaleFactor(0.8)
            Text(detail).font(.caption).lineLimit(2)
        }.padding(14).frame(maxWidth:.infinity,minHeight:132,alignment:.topLeading)
         .background(LinearGradient(colors:[tint.opacity(0.62),tint.opacity(0.2)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:20))
    }
    @ViewBuilder private func activity(_ items:[AgentRecord]) -> some View {
        if items.isEmpty {
            ContentUnavailableView(tab == .approvals ? "Intet afventer godkendelse" : "Ingen aktivitet endnu",systemImage:tab.icon)
        } else {
            LazyVStack(alignment:.leading,spacing:14) {
                ForEach(items,id:\.id) { item in
                    VStack(alignment:.leading,spacing:6) {
                        Text(item.goal).font(.headline).lineLimit(3)
                        Text(item.created,format:.dateTime.day().month().hour().minute()).foregroundStyle(.secondary)
                        Text(item.message).font(.callout)
                        if let action = item.pending, item.state == .awaitingApproval {
                            Text(action.tool + "\n" + action.input).font(.body.monospaced()).textSelection(.enabled)
                        }
                        if !item.receipts.isEmpty {
                            DisclosureGroup("Udførte trin · \(item.receipts.count)") {
                                ForEach(item.receipts) { r in
                                    Label(r.tool,systemImage:r.verified ? "checkmark.circle" : "questionmark.circle")
                                        .frame(maxWidth:.infinity,alignment:.leading)
                                }
                            }
                        }
                        Button(tab == .approvals ? "Gennemgå i chatten" : "Vis i tråd",systemImage:"arrow.up.right") {
                            if chat.openTask(item) { dismiss() }
                        }.buttonStyle(.bordered)
                    }.padding().frame(maxWidth:.infinity,alignment:.leading).labGlass(in:RoundedRectangle(cornerRadius:18))
                }
            }
        }
    }
    private var workspace: some View {
        VStack(alignment:.leading,spacing:14) {
            Label("Lokalt arbejdsrum på iPhone",systemImage:"iphone").font(.headline)
            Text("Åbn en midlertidig browser. Sider og login deles ikke med chatten eller andre bots. Sessionen lukkes, når du går tilbage.").font(.footnote).foregroundStyle(.secondary)
            Button("Åbn browser",systemImage:"safari") { browser = true }.buttonStyle(.borderedProminent)
            Divider()
            NavigationLink { LabComputerView(owner:chat.bot.id).onDisappear { chat.refreshCloud() } } label: {
                Label("Bottens computer på PC",systemImage:"desktopcomputer")
            }
            Text("Bottens Linux-skrivebord kræver en tændt, parret PC. Du kan fortsætte med iPhone, direkte forbindelser og Cloud uden den.").font(.footnote).foregroundStyle(.secondary)
            Divider()
            Text("Opgaver med bilag eller dokumenter").font(.headline)
            activity(chat.ownerRows.reversed().filter { $0.hasSharedFile == true || $0.receipts.contains { $0.tool == "document_create" && $0.verified } })
        }
    }
}

private struct LabPrivateBrowser: View {
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var destination: URL?
    var body: some View {
        NavigationStack {
            VStack {
                HStack {
                    TextField("https://…",text:$address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                    Button("Åbn") { destination = valid }.disabled(valid == nil)
                }.padding(.horizontal)
                if let destination { LabBrowserPage(address:destination).id(destination) }
                else { ContentUnavailableView("Indtast en HTTPS-adresse",systemImage:"safari") }
            }.navigationTitle("Midlertidig browser").navigationBarTitleDisplayMode(.inline)
             .toolbar { Button("Luk") { dismiss() } }
        }
    }
    private var valid: URL? {
        guard let url = URL(string:address), url.scheme?.lowercased() == "https",url.host != nil,url.user == nil,url.password == nil else { return nil }
        return url
    }
}

private struct LabBrowserPage: UIViewRepresentable {
    let address:URL
    func makeUIView(context:Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame:.zero,configuration:config)
        view.allowsBackForwardNavigationGestures = true
        view.load(URLRequest(url:address))
        return view
    }
    func updateUIView(_ uiView:WKWebView,context:Context) {}
    static func dismantleUIView(_ uiView:WKWebView,coordinator:()) { uiView.stopLoading() }
}
