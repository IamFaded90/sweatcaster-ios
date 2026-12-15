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
            if showSearch {
                Section("Internet uden PC") {
                    NavigationLink {
                        ScrollView { PhoneWebSearchSettings().padding(FadedSpacing.edge) }
                            .background { FadedBackground() }
                            .navigationTitle("Offentlig websøgning")
                    } label: { Label("Offentlig websøgning", systemImage: "magnifyingglass") }
                }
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
            if visible.isEmpty && !showSearch { ContentUnavailableView.search(text: term) }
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

@MainActor struct PhoneServiceSetup: View {
    let service: PhoneConnection
    let api: LiveAPI?
    @Environment(\.fadedPalette) private var palette
    @State private var checking = false
    @State private var notice: String?
    @State private var installed = false
    @State private var evidence = PhoneConnection.Evidence()
    @State private var forget = false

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
            FadedSecondaryButton(checking ? "Tjekker…" : (retry ? "Prøv igen" : "Tjek forbindelse"), icon: "arrow.clockwise") {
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
                Link("Åbn \(provider.title) og hent nøgle", destination: provider.keyPage)
                SecureField(connected ? "Ny API-nøgle" : "API-nøgle", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .textFieldStyle(.fadedTask).privacySensitive()
                    .accessibilityLabel("\(provider.title) API-nøgle")
                FadedPrimaryButton(connected ? "Udskift nøgle" : "Forbind \(provider.title)", icon: "key") {
                    update(reuseKey: false)
                }.disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
                if connected {
                    FadedSecondaryButton("Opdatér modelliste", icon: "arrow.clockwise") { update(reuseKey: true) }
                        .disabled(busy)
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
                Image(systemName: "cloud").frame(width: 32, height: 36)
                    .foregroundStyle(palette.iris).accessibilityHidden(true)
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
