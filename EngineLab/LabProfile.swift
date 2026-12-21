import SwiftUI
import PhoneAgentCore
import WebKit

enum LabPalette {
    static let hueKey = "lab.appearance.hue"
    static let plum = 310.0
    @MainActor static var dusk: some View { LabWallpaper() }
    static let apricot = Color(red: 1, green: 0.62, blue: 0.31)
}

private struct LabGlass<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @AppStorage(LabPalette.hueKey) private var hue = LabPalette.plum
    @AppStorage(LabWallpaper.key) private var backdrop = LabBackdrop.tint.rawValue
    private var sheen: Color {
        backdrop == LabBackdrop.tint.rawValue
            ? Color(hue: LabBackdrop.degrees(hue) / 360, saturation: 0.46, brightness: 0.84)
            : .white
    }
    @ViewBuilder func body(content: Content) -> some View {
        if opaque {
            content.background(Color(uiColor: .secondarySystemBackground), in: shape)
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26, *) {
                content.glassEffect(.regular.tint(sheen.opacity(0.09)), in: shape)
            } else {
                fallback(content)
            }
            #else
            fallback(content)
            #endif
        }
    }

    private func fallback(_ content: Content) -> some View {
        content.background(.ultraThinMaterial, in: shape)
            .background(sheen.opacity(0.075), in: shape)
            .overlay(shape.stroke(LinearGradient(colors: [.white.opacity(0.36), .white.opacity(0.10), sheen.opacity(0.20)],
                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8).allowsHitTesting(false))
    }
}

extension View {
    func labGlass<S: Shape>(in shape: S) -> some View { modifier(LabGlass(shape: shape)) }
}

private enum LabProfileTab: String, CaseIterable {
    case personal = "Botprofil", history = "Arbejde", approvals = "Godkendelser", computer = "Computer", plans = "Planer"
    var icon: String {
        switch self {
        case .history: "calendar"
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tab: LabProfileTab
    @State private var editing = false
    @State private var connections = false
    @State private var browser = false
    @State private var cloud = false

    init(chat: LabChat, openWork: Bool = false) {
        self.chat = chat
        _tab = State(initialValue: openWork ? .history : .personal)
    }
    private var liveTasks: [AgentRecord] {
        LabWorkScope.snapshot(owner: chat.bot.id, stored: chat.ownerRows, live: chat.rows)
    }
    private var waiting: [AgentRecord] { liveTasks.filter { $0.state == .awaitingApproval } }
    private func show(_ destination: LabProfileTab) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { tab = destination }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if tab != .history && tab != .personal {
                        Text(tab.rawValue).font(.largeTitle.bold()).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    switch tab {
                    case .personal: personal
                    case .history: LabCharacterWork(chat: chat, dismissProfile: { dismiss() })
                    case .approvals: activity(waiting)
                    case .computer: workspace
                    case .plans: LabPlans(chat: chat, leave: { dismiss() })
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 32)
            }
            .id(tab)
            .background(LabPalette.dusk.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Luk", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(LabProfileTab.allCases, id: \.self) { option in
                            Button(option.rawValue, systemImage: option.icon) { show(option) }
                        }
                    } label: { Label("Skift visning", systemImage: "ellipsis") }
                }
            }
            .navigationDestination(isPresented: $editing) {
                LabCharacterStudio(chat: chat, bot: chat.bot)
            }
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

    private var profileHeader: some View {
        VStack(spacing: 12) {
            Button { editing = true } label: {
                LabCharacterPreview(bot: chat.bot, mood: chat.busy ? .working : waiting.isEmpty ? .idle : .waiting,
                                    portrait: true, animate: !editing && !connections && !browser && !cloud)
                    .frame(width: 142, height: 142)
                    .background(RadialGradient(colors: [.orange.opacity(0.28), .white.opacity(0.06)],
                                               center: .center, startRadius: 0, endRadius: 82))
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.24)))
                    .overlay(alignment: .bottomTrailing) {
                        Circle().fill(.mint).frame(width: 22, height: 22)
                            .overlay(Circle().stroke(.black.opacity(0.54), lineWidth: 3)).padding(8)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Åbn Karakterstudie")
            Text(chat.bot.name).font(.largeTitle.bold()).multilineTextAlignment(.center)
            HStack(spacing: 7) {
                Circle().fill(.mint).frame(width: 10, height: 10)
                Text(chat.busy ? "Arbejder" : "Aktiv")
                    .accessibilityLabel(chat.busy ? "Botten arbejder" : "Aktiv bot")
            }
            Button { editing = true } label: {
                Label("Rediger profil", systemImage: "pencil")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .labGlass(in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Rediger navn, personlighed, figur og bevægelse i Karakterstudie.")
            .frame(maxWidth: 268)
            .padding(.top, 6)
        }.padding(.top, 8)
    }

    private var personal: some View {
        VStack(spacing: 22) {
            profileHeader
            VStack(spacing: 0) {
                NavigationLink { LabMemory(chat: chat) } label: { row("Hukommelse", "brain") }
                    .accessibilityValue("\(chat.facts.count) gemt")
                line
                NavigationLink { LabSkills(chat: chat) } label: { row("Skills", "wand.and.stars") }
                    .accessibilityValue("\((chat.bot.skills ?? []).filter(\.enabled).count) aktive metoder")
                line
                Button { connections = true } label: { row("Forbindelser", "link") }
                line
                NavigationLink { LabVoiceStudio(chat: chat, bot: chat.bot) } label: { row("Stemme", "waveform") }
                    .accessibilityValue(chat.bot.speech.choice.name)
                line
                Button { show(.approvals) } label: { row("Godkendelser", "checkmark.shield", badge: waiting.count) }
            }.labGlass(in: RoundedRectangle(cornerRadius: 22))

            VStack(spacing: 0) {
                Button { editing = true } label: { row("Karakterstudie", "person.crop.square") }
                line
                Button { show(.history) } label: { row("Arbejde", "calendar") }
                line
                Button { show(.computer) } label: { row("Bottens computer", "desktopcomputer") }
                line
                Button { show(.plans) } label: { row("Planer", "clock.arrow.circlepath") }
                line
                NavigationLink { LabRooms(chat: chat) } label: { row("Arbejdsrum", "square.stack.3d.up") }
                line
                NavigationLink { LabRoutineCatalog(chat: chat) } label: { row("Skabeloner", "square.grid.2x2") }
                line
                NavigationLink { LabAccessPanel(chat: chat) } label: { row("Rettigheder", "lock.shield") }
                line
                Button { cloud = true } label: { row("Cloud", "cloud") }
            }.labGlass(in: RoundedRectangle(cornerRadius: 22))
            Label(chat.cloudLabel ?? chat.current?.name ?? "Vælg en lokal model",
                  systemImage: chat.cloudLabel == nil ? "iphone" : "cloud")
                .font(.caption).foregroundStyle(.secondary)
        }.buttonStyle(.plain)
    }

    private var line: some View { Divider().padding(.leading, 60) }

    private func row(_ title: String, _ symbol: String, badge: Int = 0) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).frame(width: 28).font(.title3).accessibilityHidden(true)
            Text(title)
            Spacer(minLength: 2)
            if badge > 0 {
                Text("\(badge)").font(.caption.bold()).monospacedDigit().foregroundStyle(.black)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(LabPalette.apricot, in: Capsule())
            }
            Image(systemName: "chevron.right").font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .padding(.vertical, 10).padding(.horizontal, 18)
        .frame(minHeight: 57).contentShape(Rectangle())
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
                        }.buttonStyle(.bordered).disabled(chat.busy)
                    }.padding().frame(maxWidth:.infinity,alignment:.leading).labGlass(in:RoundedRectangle(cornerRadius:18))
                }
            }
        }
    }
    private var workspace: some View {
        VStack(alignment:.leading,spacing:14) {
            Label("Lokalt arbejdsrum på iPhone",systemImage:"iphone").font(.headline)
            DisclosureGroup("Del tekst og links fra andre apps") {
                Text("I Genveje skal du oprette en genvej med handlingen Åbn kladde i FadedAI Test. Slå Vis i delingsark til under Detaljer. Vælg tekst og URL-adresser som input. Sæt handlingens Tekst til Genvejsinput. Gem genvejen som Del med FadedAI.")
                Text("Vælg Del → Del med FadedAI i Safari eller en anden app. Gennemse indholdet og vælg, om det skal lægges i kladden. Du sender selv beskeden.")
            }.font(.subheadline)
            Text("Åbn en midlertidig browser. Sider og login deles ikke med chatten eller andre bots. Sessionen lukkes, når du går tilbage.").font(.footnote).foregroundStyle(.secondary)
            Button("Åbn browser",systemImage:"safari") { browser = true }.buttonStyle(.borderedProminent)
            Divider()
            NavigationLink { LabComputerView(owner:chat.bot.id).onDisappear { chat.refreshCloud() } } label: {
                Label("Bottens computer på PC",systemImage:"desktopcomputer")
            }
            Text("Bottens Linux-skrivebord kræver en tændt, parret PC. Du kan fortsætte med iPhone, direkte forbindelser og Cloud uden den.").font(.footnote).foregroundStyle(.secondary)
            Divider()
            Text("Opgaver med bilag eller dokumenter").font(.headline)
            activity(liveTasks.filter { $0.hasSharedFile == true || $0.receipts.contains { $0.tool == "document_create" && $0.verified } }.sorted { $0.updated > $1.updated })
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
