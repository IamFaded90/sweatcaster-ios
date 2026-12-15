import Foundation
import SwiftUI

@MainActor final class ComposioCloudAccount: ObservableObject {
    static let shared = ComposioCloudAccount()
    @Published private(set) var enabled = ComposioPhoneKey.exists()
    @Published private(set) var toolkits: Set<String>
    private let cacheKey = "fadedai.composio.phone.toolkits.v1"

    private init() {
        toolkits = Set(UserDefaults.standard.stringArray(forKey: "fadedai.composio.phone.toolkits.v1") ?? [])
    }

    func refresh() async throws {
        guard let key = try? ComposioPhoneKey.load() else { throw APIError.input }
        try await install(key, refreshing: true)
    }

    func install(_ key: String, refreshing: Bool = false) async throws {
        let attempt = ConnectionLedger.shared.begin(.composio)
        guard key.range(of: #"^ck_[A-Za-z0-9_-]{8,1021}$"#, options: .regularExpression) != nil else { throw APIError.input }
        let client = ComposioCloud(key: key)
        try await client.initialize()
        let search = try await client.discover("List DeepSeek, Grok and Veo connection status and available chat or video models.")
        guard let rows = search["toolkit_connection_statuses"] as? [[String: Any]] else { throw ComposioCloudError.invalidResponse }
        let extras = try? await client.discover("Check Gmail read tools and Tavily web search connection status.")
        try Task.checkCancellation()
        let toolRows = extras?["toolkit_connection_statuses"] as? [[String: Any]] ?? []
        let active = Set((rows + toolRows).compactMap { row -> String? in
            guard row["has_active_connection"] as? Bool == true, let name = row["toolkit"] as? String,
                  ["deepseek", "grok", "veo", "gmail", "tavily"].contains(name) else { return nil }
            return name
        })
        try ConnectionLedger.shared.validate(.composio, attempt)
        if refreshing {
            guard (try? ComposioPhoneKey.load()) == key else { throw CancellationError() }
        } else {
            let replaced = (try? ComposioPhoneKey.load()) != key
            try ComposioPhoneKey.save(key)
            if replaced { clearLinkedAccess() }
        }
        UserDefaults.standard.set(Array(active).sorted(), forKey: cacheKey)
        toolkits = active
        enabled = true
        ConnectionLedger.shared.record(refreshing ? .checked : .installed, for: .composio)
    }

    func remove() {
        ConnectionLedger.shared.begin(.composio)
        ComposioPhoneKey.remove()
        enabled = ComposioPhoneKey.exists()
        if !enabled {
            ConnectionLedger.shared.record(.forget, for: .composio)
            clearLinkedAccess()
            toolkits = []
            UserDefaults.standard.removeObject(forKey: cacheKey)
        }
    }

    private func clearLinkedAccess() {
        UserDefaults.standard.removeObject(forKey: AgentInternetTools.paidSearchKey)
        for owner in PhoneServiceAccess.owners where PhoneServiceAccess.saved(owner, .gmail) != nil ||
            PhoneServiceAccess.hasTemporary(owner, .gmail) {
            PhoneServiceAccess.revoke(owner, .gmail)
        }
    }

    func allows(_ toolkit: String) -> Bool { enabled && toolkits.contains(toolkit) }
}

@MainActor struct ComposioCloudSetup: View {
    let api: LiveAPI?
    @ObservedObject private var account = ComposioCloudAccount.shared
    @State private var busy = false
    @State private var key = ""
    @State private var notice: String?
    @AppStorage(AgentInternetTools.paidSearchKey) private var paidSearch = false

    var body: some View {
        FadedCard(accent: FadedBrand.pc) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ComposioLogo(slug: "grok")
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Composio på iPhone").font(.headline)
                        FadedDetailText(account.enabled ? "Bruger Wi-Fi eller mobildata, også når PC’en er slukket." : "Forbind Gmail, websøgning og dine cloudmodeller direkte fra telefonen.")
                    }
                }
                if account.enabled {
                    FadedDetailText("Ved skift eller fjernelse af nøgle nulstilles AI’ernes Gmail-læseadgang i iPhone-opgaver og tilladelsen til betalt søgning.")
                }
                if let api {
                    FadedSecondaryButton(account.enabled ? "Opdatér fra denne PC" : "Forbind via denne PC",
                                         icon: "iphone.and.arrow.right.inward") {
                        begin {
                            let transfer = ConnectionLedger.shared.begin(.composio)
                            struct Credential: Decodable { let key: String }
                            let credential: Credential = try await api.moduleJSON("composio/phone-connection",
                                upload: Data("{}".utf8), timeout: 10, maximumBytes: 1500)
                            try ConnectionLedger.shared.validate(.composio, transfer)
                            try await account.install(credential.key)
                        }
                    }.disabled(busy)
                }
                DisclosureGroup("Brug Composio-nøgle") {
                    SecureField("Composio For You-nøgle", text: $key)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Forbind") { begin { try await account.install(key.trimmingCharacters(in: .whitespacesAndNewlines)); key = "" } }
                        .frame(minHeight: 44).disabled(busy || key.isEmpty)
                }
                FadedDetailText("Gmail-opslag og websøgning kan køre uden PC. Tjenesterne skal være tilsluttet i Composio. Søgning og modelkald kan bruge tjenestens saldo.")
                if busy { ProgressView("Tjekker Composio…") }
                if let notice { FadedDetailText(notice) }
                if account.enabled {
                    Toggle("Tillad websøgning med Composio-saldo", isOn: $paidSearch)
                    FadedDetailText("Slå kun til, hvis du vil bruge saldo på søgninger uden PC. En egen tilsluttet søgekonto bruger den kontos vilkår og kvote.")
                    RemoveConnectionButton(service: .composio) {
                        account.remove()
                        notice = account.enabled ? "Forbindelsen kunne ikke fjernes." : "Forbindelsen er fjernet fra telefonen."
                    }.frame(minHeight: 44).disabled(busy)
                }
            }
        }
    }

    private func begin(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await operation()
                notice = account.toolkits.isEmpty ? "Nøglen er gemt. Ingen understøttede konti blev bekræftet." : "Registreret hos Composio · " + account.toolkits.sorted().joined(separator: ", ")
            } catch { notice = error.localizedDescription }
        }
    }
}

@MainActor struct PhoneWebSearchSettings: View {
    @AppStorage(AgentInternetTools.webProviderKey) private var provider = AgentInternetTools.WebProvider.exa

    var body: some View {
        FadedCard(accent: FadedBrand.pc) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Offentlig websøgning", systemImage: "magnifyingglass").font(.headline)
                Picker("Søg fra iPhone med", selection: $provider) {
                    ForEach(AgentInternetTools.WebProvider.allCases, id: \.self) { service in
                        Text(service.title).tag(service)
                    }
                }
                FadedDetailText("Exa søger på nettet og læser offentlige links over Wi-Fi eller mobildata. Det kræver ingen konto eller API-nøgle og har en gratis brugsgrænse.")
                if provider == .composio {
                    FadedDetailText("Tavily bruger din Composio-forbindelse og kan bruge saldo, hvis du har tilladt det.")
                }
            }
        }
    }
}

@MainActor struct AgentPhoneConnections: View {
    let api: LiveAPI?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("PC slukket? Telefonen kan stadig være på nettet.").font(.title2.bold())
                    FadedDetailText("Brug samme chat med Wi-Fi eller mobildata. Hentede modeller og telefonens værktøjer kan bruges helt offline.")
                    PhoneWebSearchSettings()
                    ComposioCloudSetup(api: api)
                    FadedDetailText("PC-programmer, PC-filer og de store PC-modeller kræver stadig en tændt computer. De flytter ikke automatisk over på telefonen.")
                }.padding(FadedSpacing.edge)
            }
            .background { FadedBackground() }
            .navigationTitle("Internet uden PC")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Luk") { dismiss() } }
        }
    }
}
