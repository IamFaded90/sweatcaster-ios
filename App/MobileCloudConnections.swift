import SwiftUI

@MainActor struct MobileCloudConnections: View {
    let api: LiveAPI?
    @ObservedObject private var direct = DirectCloudAccounts.shared
    @ObservedObject private var nvidia = NvidiaCloudAccount.shared
    @ObservedObject private var openRouter = OpenRouterCloudAccount.shared
    @ObservedObject private var composio = ComposioCloudAccount.shared
    @State private var grokEnabled = CloudModelKey.exists()

    private enum Service: String, CaseIterable, Identifiable {
        case openAI = "OpenAI"
        case anthropic = "Claude"
        case grok = "Grok"
        case nvidia = "NVIDIA"
        case openRouter = "OpenRouter"
        case composio = "Composio"
        var id: Self { self }
    }

    var body: some View {
        List {
            Section("Internet uden PC") {
                NavigationLink {
                    ScrollView { PhoneWebSearchSettings().padding(FadedSpacing.edge) }
                        .background { FadedBackground() }
                        .navigationTitle("Offentlig websøgning")
                } label: { Label("Offentlig websøgning", systemImage: "magnifyingglass") }
            }
            let connected = Service.allCases.filter(isConnected)
            if !connected.isEmpty {
                Section("Forbundne tjenester") {
                    ForEach(connected) { service in row(service) }
                }
            }
            let available = Service.allCases.filter { !isConnected($0) }
            if !available.isEmpty {
                Section("Tilføj tjeneste") {
                    ForEach(available) { service in row(service) }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background { FadedBackground() }
        .navigationTitle("API-nøgler")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { direct.reload(); grokEnabled = CloudModelKey.exists() }
        .onReceive(NotificationCenter.default.publisher(for: CloudModelKey.didChange)) { _ in
            grokEnabled = CloudModelKey.exists()
        }
    }

    private func settings(for service: Service) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                switch service {
                case .openAI: DirectCloudSetup(provider: .openAI)
                case .anthropic: DirectCloudSetup(provider: .anthropic)
                case .grok: CloudModelSettings()
                case .nvidia: NvidiaCloudSetup(api: api)
                case .openRouter: OpenRouterCloudSetup(api: api)
                case .composio: ComposioCloudSetup(api: api)
                }
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background { FadedBackground() }
        .navigationTitle(service.rawValue)
    }

    private func row(_ service: Service) -> some View {
        NavigationLink { settings(for: service) } label: {
            HStack {
                Label(service.rawValue, systemImage: isConnected(service) ? "checkmark.icloud" : "plus.circle")
                Spacer()
                if let suffix = suffix(service) {
                    Text("•••• \(suffix)").foregroundStyle(.secondary).font(.footnote.monospaced())
                        .accessibilityLabel("Nøglen ender på \(suffix)")
                }
            }.frame(minHeight: 44)
        }
    }

    private func isConnected(_ service: Service) -> Bool {
        switch service {
        case .openAI: !direct.models(for: .openAI).isEmpty
        case .anthropic: !direct.models(for: .anthropic).isEmpty
        case .grok: grokEnabled
        case .nvidia: nvidia.enabled
        case .openRouter: openRouter.enabled
        case .composio: composio.enabled
        }
    }

    private func suffix(_ service: Service) -> String? {
        guard isConnected(service) else { return nil }
        let key: String?
        switch service {
        case .openAI: return direct.keySuffix(for: .openAI)
        case .anthropic: return direct.keySuffix(for: .anthropic)
        case .grok: key = try? CloudModelKey.load()
        case .nvidia: key = NvidiaKey.load()
        case .openRouter: key = OpenRouterKey.load()
        case .composio: key = try? ComposioPhoneKey.load()
        }
        return key.map { String($0.suffix(4)) }
    }
}

@MainActor private struct DirectCloudSetup: View {
    let provider: DirectCloudProvider
    @ObservedObject private var accounts = DirectCloudAccounts.shared
    @State private var key = ""
    @State private var busy = false
    @State private var confirmsRemoval = false
    @State private var notice: String?

    private var connected: Bool { !accounts.models(for: provider).isEmpty }

    var body: some View {
        FadedCard(accent: FadedBrand.pc) {
            VStack(alignment: .leading, spacing: FadedSpacing.m) {
                if let suffix = accounts.keySuffix(for: provider) {
                    Label("Forbundet · •••• \(suffix)", systemImage: "checkmark.icloud").font(.headline)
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
        }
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
