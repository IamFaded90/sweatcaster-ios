import SwiftUI

@MainActor struct MobileCloudConnections: View {
    let api: LiveAPI?
    @ObservedObject private var direct = DirectCloudAccounts.shared
    @State private var accountEnds = [PhoneConnection: String]()

    private typealias Service = PhoneConnection
    @State private var evidence = [PhoneConnection: PhoneConnection.Evidence]()
    @State private var query = ""
    @State private var selected: PhoneConnection?
    @Environment(\.fadedPalette) private var palette
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let showSearch = Service.matchesPublicSearch(term)
        let visible = Service.allCases.filter { term.isEmpty || $0.rawValue.localizedStandardContains(term) || $0.purpose.localizedStandardContains(term) }
        let configured = visible.filter(isConnected)
        let review = configured.filter {
            let state = evidence[$0]?.state(configured: true, now: Date())
            return state == .review || state == .retry
        }
        List {
            Section {
                NavigationLink { PhoneAPIKeyView() } label: {
                    MuseControlLabel(title: "Tilføj API-nøgle", icon: "key")
                }
            }.museRowSurface()
            if showSearch {
                Section("Internet uden PC") {
                    NavigationLink {
                        ScrollView { PhoneWebSearchSettings().padding(FadedSpacing.edge) }
                            .background { FadedBackground() }
                            .navigationTitle("Websøgning")
                    } label: {
                        MuseChoice(title: "Vælg websøgning", icon: "globe", height: 85)
                    }
                }.museRowSurface()
            }
            if !review.isEmpty {
                Section {
                    ForEach(review) { service in row(service) }
                } header: { Text("Gennemgå") } footer: {
                    Text("Sidste tjek mislykkedes, eller der er gået 90 dage siden seneste registrerede tjek eller chatsvar. Intet fjernes automatisk.")
                }
            }
            let ready = configured.filter { !review.contains($0) }
            if !ready.isEmpty {
                Section {
                    ForEach(ready) { service in row(service) }
                } header: { Text("På denne iPhone") } footer: {
                    Text("Du ser seneste kendte status. Et opslag i modellisten siger ikke noget om saldo eller adgang til den enkelte model.")
                }
            }
            let available = visible.filter { !configured.contains($0) }
            if !available.isEmpty {
                Section("Tilføj tjeneste") {
                    ForEach(available) { service in row(service) }
                }
            }
            if visible.isEmpty && !showSearch && !"API-nøgle".localizedStandardContains(term) { ContentUnavailableView.search(text: term) }
        }
        .scrollContentBackground(.hidden)
        .background { FadedBackground() }
        .navigationTitle("Cloud og API-nøgler")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Søg navn eller funktion")
        .navigationDestination(item: $selected) { service in
            PhoneServiceSetup(service: service, api: api)
        }
        .onAppear { reload() }
        .onChange(of: phase) { _, value in if value == .active { reload() } }
        .onReceive(NotificationCenter.default.publisher(for: CloudModelKey.didChange)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: ConnectionLedger.changed)) { _ in reload() }
    }

    private func reload() {
        direct.reload()
        var snapshot = [Service: String]()
        for service in Service.allCases {
            if let value = suffix(service) { snapshot[service] = value }
        }
        accountEnds = snapshot
        evidence = Dictionary(uniqueKeysWithValues: Service.allCases.map { ($0, ConnectionLedger.shared.evidence($0)) })
    }

    private func row(_ service: Service) -> some View {
        // The row may move from “Tilføj” to “På denne iPhone” while its
        // destination is open. Keep navigation outside both lazy sections.
        Button { selected = service } label: {
            HStack {
                ServiceConnection(service: service, evidence: evidence[service] ?? .init(),
                                  configured: isConnected(service), account: accountEnds[service])
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.secondary).accessibilityHidden(true)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).listRowBackground(palette.card)
    }

    private func isConnected(_ service: Service) -> Bool { accountEnds[service] != nil }

    private func suffix(_ service: Service) -> String? {
        let key: String?
        switch service {
        case .openAI: return direct.keySuffix(for: .openAI)
        case .anthropic: return direct.keySuffix(for: .anthropic)
        case .grok: key = try? CloudModelKey.load()
        case .nvidia: key = PhoneProviderKey.nvidia.load()
        case .openRouter: key = PhoneProviderKey.openRouter.load()
        case .composio: key = try? ComposioPhoneKey.load()
        }
        return key.flatMap(PhoneConnection.visibleSuffix)
    }
}

/// Local format check only. A pasted value never picks its network destination.
enum PhoneAPIKey {
    static func provider(_ input: String) -> PhoneConnection? {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...1024).contains(key.utf8.count),
              key.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        if DirectCloudProvider.anthropic.acceptsKey(key) { return .anthropic }
        if key.hasPrefix("sk-or-v1-"), (21..<1024).contains(key.count) { return .openRouter }
        if key.hasPrefix("nvapi-"), (21..<1024).contains(key.count) { return .nvidia }
        if key.hasPrefix("xai-"), key.count > 4, CloudModelKey.isValid(key) { return .grok }
        if key.range(of: #"\Ack_[A-Za-z0-9_-]{8,1021}\z"#, options: .regularExpression) != nil { return .composio }
        if DirectCloudProvider.openAI.acceptsKey(key) { return .openAI }
        return nil
    }

    static func checked(_ input: String, for service: PhoneConnection) throws -> String {
        guard provider(input) == service else { throw APIError.input }
        return input.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func grokRequest(_ key: String) throws -> URLRequest {
        let value = try checked(key, for: .grok)
        var request = URLRequest(url: URL(string: "https://api.x.ai/v1/api-key")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "GET"
        request.setValue("Bearer " + value, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    // The account endpoint supplies metadata only. Never log or cache its response.
    static func checkGrok(_ data: Data, status: Int) throws {
        struct Status: Decodable {
            let api_key_id: String
            let api_key_blocked, api_key_disabled, team_blocked: Bool
        }
        guard status == 200 else { throw GrokFailure.http(status) }
        guard let state = try? JSONDecoder().decode(Status.self, from: data),
              !state.api_key_id.isEmpty else { throw GrokFailure.invalidResponse }
        guard !state.api_key_blocked, !state.api_key_disabled, !state.team_blocked else {
            throw GrokFailure.http(403)
        }
    }

    static func metadataRequest(_ service: PhoneConnection, key: String) throws -> URLRequest {
        let value = try checked(key, for: service)
        let endpoint: String
        switch service {
        case .grok: return try grokRequest(value)
        case .nvidia: endpoint = "https://integrate.api.nvidia.com/v1/models"
        case .openRouter: endpoint = "https://openrouter.ai/api/v1/key"
        default: throw APIError.input
        }
        var request = URLRequest(url: URL(string: endpoint)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.setValue("Bearer " + value, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    static func metadataResult(_ service: PhoneConnection, data: Data, status: Int) throws -> String {
        if service == .grok {
            try checkGrok(data, status: status)
            return "xAI bekræftede, at nøglen er aktiv. Chatadgang er ikke testet."
        }
        guard status == 200 else { throw APIError.http(status, nil) }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        switch service {
        case .nvidia:
            guard let models = json?["data"] as? [[String: Any]],
                  models.contains(where: { ($0["id"] as? String)?.isEmpty == false }) else { throw APIError.input }
            return "Modellisten blev hentet. Adgang til en bestemt model er ikke testet."
        case .openRouter:
            guard let account = json?["data"] as? [String: Any], !account.isEmpty else { throw APIError.input }
            return "OpenRouter returnerede status for nøglen."
        default: throw APIError.input
        }
    }

    @MainActor static func diagnose(_ service: PhoneConnection) async throws -> String {
        try Task.checkCancellation()
        switch service {
        case .openAI, .anthropic:
            let count = try await DirectCloudAccounts.shared.diagnose(service == .openAI ? .openAI : .anthropic)
            return "Modellisten indeholder \(count) understøttede modeller."
        case .composio:
            let key = try checked(ComposioPhoneKey.load(), for: .composio)
            try await ComposioCloud(key: key, checking: true).verifyCatalog()
            guard (try? ComposioPhoneKey.load()) == key else { throw CancellationError() }
            return "Værktøjslisten blev hentet. Tilknyttede konti er ikke testet."
        case .nvidia, .openRouter, .grok:
            func stored() -> String? {
                switch service {
                case .grok: try? CloudModelKey.load()
                case .nvidia: PhoneProviderKey.nvidia.load()
                case .openRouter: PhoneProviderKey.openRouter.load()
                default: nil
                }
            }
            guard let key = stored() else { throw APIError.input }
            let request = try metadataRequest(service, key: key)
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.urlCredentialStorage = nil
            config.httpShouldSetCookies = false
            config.timeoutIntervalForResource = 20
            let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            let (data, reply) = try await session.data(for: request)
            try Task.checkCancellation()
            guard stored() == key else { throw CancellationError() }
            guard let http = reply as? HTTPURLResponse, http.url == request.url, data.count <= 2_000_000 else { throw APIError.input }
            return try metadataResult(service, data: data, status: http.statusCode)
        }
    }

    @MainActor static func install(_ input: String, for service: PhoneConnection) async throws {
        let key = try checked(input, for: service)
        try Task.checkCancellation()
        switch service {
        case .openAI: try await DirectCloudAccounts.shared.install(.openAI, key: key)
        case .anthropic: try await DirectCloudAccounts.shared.install(.anthropic, key: key)
        case .openRouter: try await OpenRouterCloudAccount.shared.install(key)
        case .nvidia: try await NvidiaCloudAccount.shared.install(key)
        case .composio: try await ComposioCloudAccount.shared.install(key)
        case .grok:
            let ticket = ConnectionLedger.shared.begin(.grok)
            let request = try grokRequest(key)
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.urlCredentialStorage = nil
            config.httpShouldSetCookies = false
            let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            let (data, reply) = try await session.data(for: request)
            guard let http = reply as? HTTPURLResponse, http.url == request.url else { throw GrokFailure.invalidResponse }
            try checkGrok(data, status: http.statusCode)
            try ConnectionLedger.shared.validate(.grok, ticket)
            try CloudModelKey.save(key)
            // Confirming the key doesn't prove a chat response or sufficient credit.
            ConnectionLedger.shared.record(.forget, for: .grok)
        }
    }
}

@MainActor struct PhoneAPIKeyView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                FadedCard(accent: FadedBrand.pc) { PhoneAPIKeyForm() }
                FadedDetailText("Google- eller Microsoft-login? Vælg tjenesten under Forbindelser. Her skal du bruge en API-nøgle.")
            }
            .padding(FadedSpacing.edge).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .background { FadedBackground() }
        .navigationTitle("Tilføj API-nøgle")
        .navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor struct PhoneAPIKeyForm: View {
    var fixed: PhoneConnection? = nil
    @State private var selection: PhoneConnection?
    @State private var draft = ""
    @State private var saved = Set<PhoneConnection>()
    @State private var notice: String?
    @State private var replacing = false
    @State private var request: UUID?
    @Environment(\.scenePhase) private var phase

    private var service: PhoneConnection? { fixed ?? selection }
    private var matched: PhoneConnection? { PhoneAPIKey.provider(draft) }
    private var busy: Bool { request != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.m) {
            if fixed == nil {
                Menu {
                    Picker("Udbyder", selection: $selection) {
                        Text("Vælg udbyder").tag(PhoneConnection?.none)
                        ForEach(PhoneConnection.allCases) { item in
                            Text(item.rawValue + (saved.contains(item) ? " · Gemt" : "")).tag(Optional(item))
                        }
                    }.pickerStyle(.inline)
                } label: {
                    HStack {
                        MuseControlLabel(title: selection?.rawValue ?? "Vælg udbyder", icon: "icloud")
                        Image(systemName: "chevron.up.chevron.down").accessibilityHidden(true)
                    }
                }.disabled(busy)
            }
            SecureField("Indsæt API-nøgle", text: $draft)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .textFieldStyle(.fadedTask).privacySensitive().disabled(busy)
                .onChange(of: draft) { _, value in if !busy && !value.isEmpty { notice = nil } }
            if let service {
                controls(service)
            } else if let matched {
                Button { selection = matched } label: {
                    MuseControlLabel(title: "Vælg \(matched.rawValue)", icon: "icloud")
                }.buttonStyle(MusePress())
            } else {
                FadedDetailText("Indsæt nøglen, og vælg udbyderen. Først når du trykker på gem, sendes nøglen til den valgte udbyder.")
            }
            if busy { ProgressView("Tjekker nøglen…") }
            if let notice { Text(notice).font(.callout) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { reload() }
        .onChange(of: selection) { _, _ in notice = nil }
        .onChange(of: phase) { _, next in
            if next == .background { reset() }
            if next == .active { reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: ConnectionLedger.changed)) { _ in reload() }
        .onDisappear { reset() }
        .task(id: request) {
            guard let id = request, let service else { return }
            defer { if request == id { request = nil } }
            do {
                try await PhoneAPIKey.install(draft, for: service)
                guard !Task.isCancelled, request == id else { return }
                draft = ""
                reload()
                notice = service == .grok
                    ? "xAI-nøglen er gemt. Et svar fra Grok bekræfter chatadgang."
                    : "Nøglen til \(service.rawValue) er gemt på denne iPhone."
            } catch {
                guard !Task.isCancelled, request == id else { return }
                reload()
                let reason = (error as? GrokFailure)?.message
                    ?? (error is URLError ? "Tjek internetforbindelsen." : "Tjek nøglen og adgangen hos \(service.rawValue).")
                notice = reason + (saved.contains(service) ? " Den gemte nøgle er bevaret." : " Ingen nøgle er gemt.")
            }
        }
    }

    @ViewBuilder private func controls(_ service: PhoneConnection) -> some View {
        let exists = saved.contains(service)
        if !draft.isEmpty && matched != service {
            FadedDetailText("Nøglens format passer ikke til \(service.rawValue). Tjek udbyderen og hele nøglen.")
        }
        if service == .composio {
            FadedDetailText("Brug en Composio For You-nøgle, der begynder med ck_. Login til de enkelte tjenester foregår separat.")
        }
        FadedDetailText("Kun \(service.rawValue) modtager nøglen til kontrol. Den gemmes i iPhones nøglering. Du kan have én nøgle pr. udbyder.")
        FadedPrimaryButton(exists ? "Udskift nøgle til \(service.rawValue)" : "Tjek og gem til \(service.rawValue)", icon: "key") {
            if service.hasCredential { replacing = true } else { begin() }
        }.disabled(matched != service || busy)
        .confirmationDialog("Udskift nøglen til \(service.rawValue)?", isPresented: $replacing, titleVisibility: .visible) {
            Button("Tjek og udskift") { begin() }
            Button("Annuller", role: .cancel) {}
        } message: {
            Text(service == .composio
                 ? "Når den nye nøgle er godkendt, nulstilles AI-adgang via Composio og tilladelsen til betalt søgning. Dine konti hos Composio bevares."
                 : "Den gemte nøgle erstattes først, når den nye er kontrolleret. Kontoen hos udbyderen bevares.")
        }
        if exists {
            RemoveConnectionButton(service: service) { remove(service) }.disabled(busy).frame(minHeight: 44)
        }
    }

    private func reload() { saved = Set(PhoneConnection.allCases.filter { $0.hasCredential }) }
    private func reset() { request = nil; draft = ""; replacing = false }
    private func begin() { notice = nil; request = UUID() }

    private func remove(_ service: PhoneConnection) {
        do {
            switch service {
            case .openAI: try DirectCloudAccounts.shared.remove(.openAI)
            case .anthropic: try DirectCloudAccounts.shared.remove(.anthropic)
            case .nvidia: NvidiaCloudAccount.shared.remove()
            case .openRouter: OpenRouterCloudAccount.shared.remove()
            case .composio: ComposioCloudAccount.shared.remove()
            case .grok:
                CloudModelKey.remove()
                if !CloudModelKey.exists() { ConnectionLedger.shared.record(.forget, for: .grok) }
            }
            draft = ""
            reload()
            notice = saved.contains(service) ? "Nøglen kunne ikke fjernes." : "Nøglen er fjernet fra denne iPhone."
        } catch { notice = "Nøglen kunne ikke fjernes." }
    }
}

@MainActor struct PhoneServiceSetup: View {
    let service: PhoneConnection
    let api: LiveAPI?
    @Environment(\.fadedPalette) private var palette
    @State private var checking = false
    @State private var notice: String?
    @State private var installed = false
    @State private var evidence = PhoneConnection.Evidence()
    @State private var forget = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                FadedCard(accent: palette.iris) {
                    VStack(alignment: .leading, spacing: 12) {
                        ServiceConnection(service: service, evidence: evidence, configured: installed, busy: checking)
                        if !installed || evidence == .init() {
                            ConnectionSteps(steps: ["Vælg en konto og indsæt nøglen",
                                service == .grok ? "Vælg Grok under Cloud og prøv en besked" : "Kontrollér forbindelsen",
                                "Se det bekræftede resultat"], current: installed ? 1 : 0)
                        }
                        if installed { checkSummary }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    .animation(reduced || calm ? nil : .easeInOut(duration: 0.18), value: installed)
                }
                Group {
                    switch service {
                    case .openAI: DirectCloudSetup(provider: .openAI)
                    case .anthropic: DirectCloudSetup(provider: .anthropic)
                    case .grok: CloudModelSettings()
                    case .nvidia: NvidiaCloudSetup(api: api)
                    case .openRouter: OpenRouterCloudSetup(api: api)
                    case .composio: ComposioCloudSetup(api: api)
                    }
                }.disabled(checking)
            }.padding(FadedSpacing.edge).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .background { FadedBackground() }
        .navigationTitle(service.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: ConnectionLedger.changed)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: CloudModelKey.didChange)) { _ in reload() }
        .task(id: checking) { if checking { await check() } }
        .onDisappear { checking = false }
    }

    @ViewBuilder private var checkSummary: some View {
        if let date = evidence.checked {
            FadedDetailText("\(service.proof) · \(date.formatted(date: .abbreviated, time: .shortened))")
        }
        if let date = evidence.used {
            FadedDetailText("Sidste chatsvar · \(date.formatted(date: .abbreviated, time: .shortened))")
        }
        if let date = evidence.failed {
            FadedDetailText("Tjek mislykkedes · \(date.formatted(date: .abbreviated, time: .shortened))")
        }
        if service == .grok {
            FadedDetailText("Vælg Grok i Cloud. Først et modtaget svar bekræfter chatadgang. Forbrug kan koste penge.")
        } else {
            if service == .composio {
                let names = ComposioCloudAccount.shared.toolkits.sorted().joined(separator: ", ")
                FadedDetailText(names.isEmpty ? "Ingen bekræftede tjenester i den gemte liste." : "Registreret hos Composio · \(names)")
            }
            FadedDetailText("Tjek henter \(service == .composio ? "tjenestestatus" : "modellisten") fra udbyderen uden at sende chat, filer eller mail.")
            let retry = evidence.state(configured: installed, now: Date()) == .retry
            FadedSecondaryButton(checking ? "Tjekker…" : (retry ? "Prøv igen" : "Tjek forbindelse"), icon: "network") {
                checking = true
            }.disabled(checking)
        }
        if let notice { Text(notice).font(.callout) }
        if evidence != .init() {
            Button("Ryd tjekhistorik", role: .destructive) { forget = true }
                .disabled(checking).frame(minHeight: 44)
                .confirmationDialog("Ryd kun de lokale tidspunkter for \(service.rawValue)?",
                                    isPresented: $forget, titleVisibility: .visible) {
                    Button("Ryd historik", role: .destructive) {
                        ConnectionLedger.shared.record(.forget, for: service)
                        notice = nil
                    }
                    Button("Annuller", role: .cancel) {}
                } message: { Text("Nøglen, kontoen, opgaver og samtaler bevares.") }
        }
    }

    private func reload() {
        installed = service.hasCredential
        evidence = ConnectionLedger.shared.evidence(service)
        if !checking { notice = nil }
    }

    private func check() async {
        defer { if !Task.isCancelled { checking = false } }
        notice = nil
        let ticket = ConnectionLedger.shared.startCheck(service)
        do {
            switch service {
            case .openAI: try await DirectCloudAccounts.shared.refresh(.openAI)
            case .anthropic: try await DirectCloudAccounts.shared.refresh(.anthropic)
            case .nvidia: try await NvidiaCloudAccount.shared.refresh()
            case .openRouter: try await OpenRouterCloudAccount.shared.refresh()
            case .composio: try await ComposioCloudAccount.shared.refresh()
            case .grok: return
            }
            try Task.checkCancellation()
            reload()
            notice = "Tjek gennemført."
        } catch is CancellationError { return }
        catch {
            guard installed, service.hasCredential,
                  ConnectionLedger.shared.reportFailure(service, ticket: ticket) else { return }
            notice = error is URLError ? "Tjek internetforbindelsen og prøv igen." : error.localizedDescription
        }
    }
}

@MainActor private struct DirectCloudSetup: View {
    let provider: DirectCloudProvider
    @ObservedObject private var accounts = DirectCloudAccounts.shared
    @State private var key = ""
    @State private var busy = false
    @State private var confirmsRemoval = false
    @State private var notice: String?

    private var connected: Bool { accounts.keySuffix(for: provider) != nil }

    var body: some View {
        FadedCard(accent: FadedBrand.pc) {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                if let suffix = accounts.keySuffix(for: provider) {
                    Label(suffix.isEmpty ? "Nøgle gemt" : "Nøgle gemt · •••• \(suffix)", systemImage: "checkmark.icloud").font(.headline).privacySensitive()
                }
                FadedDetailText(provider == .openAI
                    ? "Vælg en API-nøgle fra det OpenAI-projekt, der skal betale for chatten. Når du sender, får OpenAI beskeden og den relevante samtalekontekst."
                    : "Brug en Anthropic API-nøgle til Claude. Når du sender, får Anthropic beskeden og den relevante samtalekontekst.")
                Link(destination: provider.keyPage) {
                    MuseControlLabel(title: "Hent nøgle hos \(provider.title)", icon: "key")
                }
                SecureField(connected ? "Ny API-nøgle" : "API-nøgle", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .textFieldStyle(.fadedTask).privacySensitive()
                    .accessibilityLabel("\(provider.title) API-nøgle")
                FadedPrimaryButton(connected ? "Udskift nøgle" : "Forbind \(provider.title)", icon: "key") {
                    update(reuseKey: false)
                }.disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
                if connected {
                    Button { update(reuseKey: true) } label: {
                        MuseControlLabel(title: "Opdatér modelliste", icon: "network")
                    }.buttonStyle(MusePress()).disabled(busy)
                    FadedSecondaryButton("Fjern nøgle", icon: "trash", role: .destructive) { confirmsRemoval = true }
                        .disabled(busy)
                }
                if busy { ProgressView("Tjekker modellisten…") }
                if let notice { Text(notice).font(.callout) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog("Fjern \(provider.title) fra denne iPhone?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("Fjern nøgle", role: .destructive) {
                do {
                    try accounts.remove(provider)
                    key = ""
                    notice = "Nøglen er fjernet."
                } catch { notice = "Nøglen kunne ikke fjernes. Prøv igen." }
            }
            Button("Annuller", role: .cancel) {}
        } message: { Text("Fjerner nøglen, den lokale modelliste og tjekhistorikken. Konto, samtaler og PC bevares.") }
    }

    private func update(reuseKey: Bool) {
        busy = true
        notice = nil
        Task {
            defer { busy = false }
            do {
                if reuseKey { try await accounts.refresh(provider) }
                else { try await accounts.install(provider, key: key) }
                key = ""
                notice = "\(accounts.models(for: provider).count) chatmodeller klar på din iPhone via internet."
            } catch {
                notice = error.localizedDescription
            }
        }
    }
}

@MainActor struct PhoneConnectionSummary: View {
    let api: LiveAPI?
    @Environment(\.fadedPalette) private var palette
    @Environment(\.scenePhase) private var phase
    @State private var names: [String] = []
    @State private var review: [String] = []

    var body: some View {
        NavigationLink { MobileCloudConnections(api: api) } label: {
            HStack(spacing: 12) {
                if let image = MusePlace.buttonImage("icloud", palette: palette) {
                    MuseThumbnail(image: image, height: 54, radius: 11)
                        .frame(width: 68).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Cloud og API-nøgler").font(.headline)
                    FadedDetailText(names.isEmpty ? "Tilføj en tjeneste til brug over internet" :
                                    "Gemt · " + names.joined(separator: ", "))
                    if !review.isEmpty {
                        Label("Tjek " + review.joined(separator: ", "), systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(palette.warning)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.secondary).accessibilityHidden(true)
            }.frame(minHeight: 52).padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .onAppear { reload() }
        .onChange(of: phase) { _, value in if value == .active { reload() } }
        .onReceive(NotificationCenter.default.publisher(for: ConnectionLedger.changed)) { _ in reload() }
    }

    private func reload() {
        let saved = PhoneConnection.allCases.filter { $0.hasCredential }
        names = saved.map(\.rawValue)
        review = saved.filter {
            let state = ConnectionLedger.shared.evidence($0).state(configured: true, now: Date())
            return state == .review || state == .retry
        }.map(\.rawValue)
    }
}

extension PhoneConnection {
    @MainActor var hasCredential: Bool {
        switch self {
        case .openAI: DirectCloudAccounts.shared.keySuffix(for: .openAI) != nil
        case .anthropic: DirectCloudAccounts.shared.keySuffix(for: .anthropic) != nil
        case .nvidia: PhoneProviderKey.nvidia.load() != nil
        case .openRouter: PhoneProviderKey.openRouter.load() != nil
        case .composio: ComposioPhoneKey.exists()
        case .grok: CloudModelKey.exists()
        }
    }
}
