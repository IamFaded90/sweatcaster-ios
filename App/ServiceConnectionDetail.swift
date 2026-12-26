import SwiftUI

struct ServiceConnectionDetail<Destination: View>: View {
    let entry: FadedServiceCatalog
    let pcAPI: LiveAPI?
    let pcConnected: Bool?
    let provider: ComposioProviders.Provider?
    @ObservedObject var session: CatalogSession
    @Binding var favorite: Bool
    let phoneOnly: Bool
    let destination: (FadedCatalogRoute) -> Destination

    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @ObservedObject private var direct = PhoneDirectStore.shared
    @ObservedObject private var cloud = ComposioCloudAccount.shared

    init(entry: FadedServiceCatalog, pcAPI: LiveAPI?, pcConnected: Bool?, provider: ComposioProviders.Provider?,
         session: CatalogSession, favorite: Binding<Bool>, phoneOnly: Bool = false,
         @ViewBuilder destination: @escaping (FadedCatalogRoute) -> Destination) {
        self.entry = entry
        self.pcAPI = pcAPI
        self.pcConnected = pcConnected
        self.provider = provider
        self.session = session
        _favorite = favorite
        self.phoneOnly = phoneOnly
        self.destination = destination
    }

    private var permissionID: String? {
        let id = AgentConnectionAccess.normalize(entry.toolkit ?? entry.id)
        return AgentConnectionAccess.names[id] == nil ? nil : id
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                HStack(spacing: FadedSpacing.m) {
                    ServiceBadge(entry: entry)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.category.title).font(.caption.weight(.semibold)).foregroundStyle(palette.iris)
                        Text(entry.summary).font(.headline)
                    }
                }
                if let id = entry.directID {
                    connectionGroup(accent: palette.green) {
                        VStack(alignment: .leading, spacing: 8) {
                            link(id == "mcp" ? "Tilføj eller test server" : "Forbind direkte på iPhone", icon: "iphone") {
                                PhoneDirectConnectionsView(serviceID: id)
                            }
                            if let reader = DirectRead(rawValue: id) { FadedDetailText(reader.purpose) }
                            if let checked = direct.checkedAt(id) {
                                FadedDetailText("Senest kontrolleret \(checked.formatted(date: .abbreviated, time: .shortened))")
                            }
                        }
                    }
                }
                if entry.id == "exa" || entry.id == "tavily" { PhoneWebSearchSettings() }
                if entry.id == "composio" { ComposioCloudSetup(api: pcAPI) }
                if let toolkit = entry.toolkit {
                    CatalogAccounts(toolkit: toolkit, title: entry.name, api: pcAPI, session: session)
                        .id(toolkit)
                }
                if let server = entry.server {
                    connectionGroup {
                        VStack(alignment: .leading, spacing: 8) {
                            MuseControlLabel(title: "Udbyderens MCP-server", icon: "network")
                            Text(server.url).font(.footnote.monospaced()).textSelection(.enabled)
                            FadedDetailText(server.note)
                            FadedDetailText("Direkte MCP kræver offentlig adgang eller et personligt Bearer-token til denne server. Browserlogin til MCP understøttes ikke her. Hvert værktøjskald kræver dit ja.")
                            link("Åbn serveropsætning", icon: "network") {
                                PhoneDirectConnectionsView(serviceID: "mcp", suggestedURL: server.url)
                            }
                        }
                    }
                }
                if let route = entry.route, (entry.directID == nil || entry.usesPC) && !phoneOnly {
                    builtIn(route)
                }
                if phoneOnly && entry.id == "gmail" && cloud.enabled {
                    link("Åbn Gmail via Composio", icon: "envelope") { GmailReadView(api: nil, onUse: nil) }
                }
                if !entry.hasPhoneRoute && entry.server == nil && !entry.usesPC {
                    connectionGroup {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Ingen indbygget forbindelse", systemImage: "info.circle").font(.headline)
                            FadedDetailText("FadedAI har ingen bekræftet integration til \(entry.name). Hvis udbyderen tilbyder en ekstern MCP-server, kan du selv angive dens adresse.")
                            link("Tilføj en anden server", icon: "network") { PhoneDirectConnectionsView(serviceID: "mcp") }
                        }
                    }
                }
                if permissionID != nil || entry.id == "gmail" {
                    connectionGroup {
                        VStack(alignment: .leading, spacing: 8) {
                            if let permissionID {
                                link("Vælg konto og AI-adgang", icon: "lock.shield") {
                                    AgentConnectionPermissionsView(serviceID: permissionID)
                                }
                                FadedDetailText("Vælg, hvilke AI’er der må læse fra kontoen. Du kan trække en tilladelse tilbage samme sted.")
                            }
                            if entry.id == "gmail" {
                                link("Adgang til Gmail i opgaver", icon: "envelope") { PhoneServiceAccessView() }
                            }
                        }
                    }
                }
            }
            .padding(FadedSpacing.edge).frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background { FadedBackground() }
        .navigationTitle(entry.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !phoneOnly {
                Button { favorite.toggle() } label: {
                    Label(favorite ? "Fjern fra favoritter" : "Gem som favorit", systemImage: favorite ? "star.fill" : "star")
                        .contentTransition(reduceMotion || calmMotion ? .identity : .opacity)
                        .animation(reduceMotion || calmMotion ? nil : .easeInOut(duration: 0.16), value: favorite)
                }
            }
        }
    }

    @ViewBuilder private func connectionGroup<Content: View>(accent: Color? = nil, @ViewBuilder content: () -> Content) -> some View {
        if palette.isDark {
            VStack(alignment: .leading, spacing: 12) {
                Divider().overlay(palette.border)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            FadedCard(accent: accent) { content() }
        }
    }

    private func builtIn(_ route: FadedCatalogRoute) -> some View {
        connectionGroup {
            VStack(alignment: .leading, spacing: 8) {
                if entry.id == "gmail", cloud.enabled {
                    link("Åbn Gmail via Composio", icon: "envelope") { GmailReadView(api: nil, onUse: nil) }
                    Divider()
                }
                link(entry.usesPC ? "Åbn på PC-forbindelsen" : route.label,
                     icon: entry.usesPC ? "desktopcomputer" : "iphone") { destination(route) }
                if entry.usesPC {
                    if pcConnected == false || pcAPI == nil {
                        FadedDetailText("Denne mulighed kræver en tilsluttet PC.")
                    } else if let provider {
                        FadedDetailText("Sidste PC-kontrol · " + provider.status)
                    }
                }
                if let example = entry.example { FadedDetailText(example) }
            }
        }
    }

    private func link<Content: View>(_ title: String, icon: String, @ViewBuilder next: @escaping () -> Content) -> some View {
        NavigationLink(destination: next) {
            HStack {
                MuseControlLabel(title: title, icon: icon)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.footnote).accessibilityHidden(true)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(MusePress()).tint(palette.cyan)
    }
}

@MainActor struct AgentConnectSheet: View {
    let toolkit: String
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = CatalogSession()

    var body: some View {
        NavigationStack {
            Group {
                if let entry = FadedServiceCatalog.resolve(toolkit), entry.hasPhoneRoute,
                   entry.toolkit != nil || entry.directID != nil || entry.id == "composio" {
                    ServiceConnectionDetail(entry: entry, pcAPI: nil, pcConnected: false, provider: nil,
                                            session: session, favorite: .constant(false), phoneOnly: true) { _ in
                        EmptyView()
                    }
                } else {
                    ContentUnavailableView("Ingen tilgængelig forbindelse", systemImage: "link",
                                           description: Text("Vælg en understøttet tjeneste i Forbindelser."))
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Luk") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text("Når du er færdig, kan du lukke vinduet og genoptage opgaven i chatten.")
                    .font(.footnote).padding().frame(maxWidth: .infinity).background(.regularMaterial)
            }
        }
    }
}

struct CatalogAccounts: View {
    let toolkit: String
    let title: String
    let api: LiveAPI?
    @ObservedObject var session: CatalogSession
    @ObservedObject private var cloud = ComposioCloudAccount.shared
    @Environment(\.openURL) private var openURL
    @Environment(\.fadedPalette) private var palette
    @Environment(\.scenePhase) private var phase
    @State private var removal: ComposioLinkedAccount?
    @State private var preview: String?
    @State private var awaitingLogin = false
    @State private var operation: Operation?
    @State private var request: UUID?

    init(toolkit: String, title: String, api: LiveAPI?, session: CatalogSession) {
        self.toolkit = toolkit
        self.title = title
        self.api = api
        self.session = session
    }

    private enum Operation: Equatable {
        case refresh, add, wait, preview(ComposioLinkedAccount), remove(ComposioLinkedAccount)
    }

    private var accounts: [ComposioLinkedAccount] { cloud.accounts[toolkit] ?? [] }
    private var canRead: Bool { ComposioDirectory.canRead(toolkit) }

    var body: some View {
        FadedCard(accent: palette.cyan) {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                MuseControlLabel(title: "Composio på iPhone", icon: "link")
                FadedDetailText("Composio modtager tjenestens navn ved kontrol. Login foregår i browseren. Se tilladelserne dér. Udbyderen kan kræve betaling.")
                if !canRead && toolkit != "gmail" {
                    FadedDetailText("Her kan du tjekke og administrere konti. FadedAI har endnu ingen læsefunktion via Composio til \(title).")
                }
                if cloud.enabled {
                    controls
                    if let check = session.checks[toolkit] {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(check.message, systemImage: check.error ? "exclamationmark.triangle" : "info.circle")
                                .font(.subheadline).foregroundStyle(check.error ? palette.coralText : palette.text)
                            Text(check.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(palette.secondary)
                        }.accessibilityElement(children: .combine)
                    }
                    ForEach(accounts) { account in
                        Divider()
                        accountRow(account)
                    }
                    if let preview {
                        Divider()
                        Text("Prøvelæsning").font(.headline)
                        Text(preview).font(.subheadline).textSelection(.enabled).privacySensitive()
                        Button("Fjern resultat fra skærmen") { self.preview = nil }.frame(minHeight: 44)
                    }
                }
                NavigationLink {
                    ScrollView { ComposioCloudSetup(api: api).padding() }
                        .navigationTitle("Composio på iPhone").background { FadedBackground() }
                } label: {
                    MuseControlLabel(title: cloud.enabled ? "Administrer eller fjern Composio-nøglen" : "Tilføj Composio-nøgle",
                                     icon: "key")
                }.disabled(operation != nil)
            }
        }
        .task(id: request) {
            if let request, let operation { await perform(operation, request: request) }
        }
        .onChange(of: cloud.generation) { _, _ in
            request = nil; operation = nil; preview = nil; awaitingLogin = false; removal = nil
            session.checks[toolkit] = nil
        }
        .onChange(of: phase) { _, next in
            if next == .background { preview = nil }
        }
        .onDisappear {
            request = nil; operation = nil; preview = nil
        }
        .alert("Fjern konto fra Composio?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
               presenting: removal) { account in
            Button("Fjern forbindelse", role: .destructive) { begin(.remove(account)) }
            Button("Annuller", role: .cancel) {}
        } message: { account in
            Text("Du afbryder \(account.label) hos \(title) for alle, der bruger denne Composio-forbindelse. Din konto og dine filer hos udbyderen bevares. Du kan forbinde kontoen igen.")
        }
    }

    @ViewBuilder private var controls: some View {
        if let operation {
            ProgressView(operation == .wait ? "Venter på login…" : "Kontakter Composio…")
            if case .remove = operation {
                FadedDetailText("Tjek status igen, hvis forbindelsen afbrydes.")
            } else {
                Button("Stop kontrol") {
                    self.operation = nil; request = nil
                    session.checks[toolkit] = .init(message: "Afbrudt. Tjek konti, før du prøver igen.", error: true)
                }.frame(minHeight: 44)
            }
        } else {
            if awaitingLogin {
                FadedPrimaryButton("Jeg har logget ind", icon: "checkmark") { begin(.wait) }
                Button("Stop med at vente") { awaitingLogin = false }.frame(minHeight: 44)
            } else {
                Button { begin(.add) } label: {
                    MuseChoice(title: accounts.isEmpty ? "Forbind konto" : "Tilføj en konto", icon: "person.2", height: 75)
                }.buttonStyle(MusePress())
            }
            Button { begin(.refresh) } label: {
                MuseControlLabel(title: "Tjek konti hos Composio", icon: "network")
            }.buttonStyle(MusePress())
        }
    }

    private func accountRow(_ account: ComposioLinkedAccount) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(account.label).font(.headline).privacySensitive()
            Text(account.active ? "Aktiv ved sidste kontrol hos Composio" : "Inaktiv · \(account.status)")
                .font(.footnote).foregroundStyle(palette.secondary)
            if account.active && canRead {
                FadedDetailText("En prøve henter oplysninger fra denne konto gennem Composio. Resultatet vises kun her.")
                Button { begin(.preview(account)) } label: {
                    MuseControlLabel(title: "Test læsning", icon: "doc")
                }.buttonStyle(MusePress())
            }
            Button("Fjern fra Composio", systemImage: "link.badge.minus", role: .destructive) { removal = account }
                .frame(minHeight: 44)
        }.disabled(operation != nil)
    }

    private func begin(_ next: Operation) {
        guard operation == nil else { return }
        preview = nil
        operation = next
        request = UUID()
    }

    @MainActor private func perform(_ action: Operation, request id: UUID) async {
        let version = cloud.generation
        defer {
            if request == id { request = nil; operation = nil }
        }
        do {
            let result: CatalogSession.Check
            switch action {
            case .refresh:
                try await cloud.refresh(toolkit)
                let active = accounts.filter(\.active).count
                result = .init(message: active == 0 ? "Ingen aktive konti fundet." : "Aktive konti · \(active)", error: false)
            case .add:
                let url = try await cloud.connect(toolkit)
                guard !Task.isCancelled, request == id, version == cloud.generation else { return }
                awaitingLogin = true
                result = .init(message: "Fuldfør login i browseren, og vend tilbage for at bekræfte kontoen.", error: false)
                openURL(url) { opened in
                    if !opened, version == cloud.generation {
                        awaitingLogin = false
                        session.checks[toolkit] = .init(message: "Kunne ikke åbne login. Prøv igen.", error: true)
                    }
                }
            case .wait:
                try await cloud.wait(toolkit)
                guard !Task.isCancelled, request == id, version == cloud.generation else { return }
                awaitingLogin = false
                result = .init(message: "Ny konto bekræftet hos Composio.", error: false)
            case .preview(let account):
                let text = try await cloud.read(toolkit, accountID: account.id)
                guard !Task.isCancelled, request == id, version == cloud.generation else { return }
                if phase == .active { preview = text }
                result = .init(message: "Læsning lykkedes.", error: false, readAccountID: account.id)
            case .remove(let account):
                try await cloud.disconnect(toolkit, accountID: account.id)
                result = .init(message: "Forbindelsen er fjernet hos Composio.", error: false)
            }
            guard !Task.isCancelled, request == id, version == cloud.generation else { return }
            session.checks[toolkit] = result
        } catch {
            guard !Task.isCancelled, request == id, version == cloud.generation else { return }
            let message = (error as? ComposioCloudError)?.errorDescription ?? "Tjek din internetforbindelse og din Composio-nøgle, og prøv igen."
            session.checks[toolkit] = .init(message: message, error: true)
        }
    }
}
