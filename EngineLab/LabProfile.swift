import SwiftUI
import PhoneAgentCore
import WebKit

private enum LabProfileTab: String, CaseIterable {
    case history = "Aktivitet", approvals = "Godkendelser", computer = "Computer", plans = "Planer", personal = "Profil"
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
    private var waiting: [AgentRecord] { chat.ownerRows.filter { $0.state == .awaitingApproval } }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing:18) {
                    Button { editing = true } label: {
                        LabCompanion(look:chat.bot.look,mood:waiting.isEmpty ? .idle : .waiting,animate:!editing && !connections && !browser,appearance:chat.bot.appearance)
                            .scaleEffect(1.48).frame(width:116,height:110)
                            .overlay(alignment:.bottomTrailing) { Image(systemName:"pencil").padding(9).background(.thinMaterial,in:Circle()) }
                    }.accessibilityLabel("Rediger udseende")
                    VStack(spacing:4) {
                        Text(chat.bot.name).font(.title.bold())
                        Label(chat.cloudLabel ?? chat.current?.name ?? "Vælg en lokal model",systemImage:chat.cloudLabel == nil ? "iphone":"cloud").font(.caption).foregroundStyle(.secondary)
                    }
                    Picker("Botprofil",selection:$tab) {
                        ForEach(LabProfileTab.allCases,id:\.self) { section in
                            Image(systemName:section.icon).accessibilityLabel(section.rawValue).tag(section)
                        }
                    }.pickerStyle(.segmented)
                    Text(tab.rawValue).font(.title2.bold()).frame(maxWidth:.infinity,alignment:.leading)
                    switch tab {
                    case .personal: personal
                    case .history: activity(Array(chat.ownerRows.reversed()))
                    case .approvals: activity(waiting)
                    case .computer: workspace
                    case .plans: LabPlans(chat:chat,leave:{ dismiss() })
                    }
                }.padding(.horizontal).padding(.bottom,32)
            }
            .background(LinearGradient(colors:[Color.indigo.opacity(0.18),Color.black],startPoint:.top,endPoint:.center).ignoresSafeArea())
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
                    }.padding().frame(maxWidth:.infinity,alignment:.leading).background(.thinMaterial,in:RoundedRectangle(cornerRadius:18))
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
