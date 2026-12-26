import Foundation
import SwiftUI

@MainActor final class ComposioCloudAccount: ObservableObject {
    static let shared = ComposioCloudAccount()
    @Published private(set) var enabled = ComposioPhoneKey.exists()
    @Published private(set) var toolkits: Set<String>
    private let cacheKey = "fadedai.composio.phone.toolkits.v1"

    // Aliases, account IDs, sessions and redirect links are never written to defaults.
    @Published private(set) var accounts: [String: [ComposioLinkedAccount]] = [:]
    @Published private(set) var generation = UUID()
    private struct Pending {
        let session: String
        let expected: String?
        let existing: Set<String>
    }
    private var pending: [String: Pending] = [:]
    private var inFlight = Set<String>()

    private func check(_ version: UUID) throws {
        try Task.checkCancellation()
        guard version == generation, enabled else { throw CancellationError() }
    }

    private func begin(_ toolkit: String) throws -> UUID {
        guard enabled else { throw ComposioCloudError.missingKey }
        guard ComposioDirectory.valid(toolkit) else { throw APIError.input }
        guard inFlight.insert(toolkit).inserted else {
            throw ComposioCloudError.unavailable("Tjenesten er allerede ved at blive tjekket.")
        }
        return generation
    }

    private func publish(_ rows: [ComposioLinkedAccount], for toolkit: String) {
        accounts[toolkit] = rows
        if rows.contains(where: \.active) { toolkits.insert(toolkit) }
        else { toolkits.remove(toolkit) }
        UserDefaults.standard.set(Array(toolkits).sorted(), forKey: cacheKey)
    }

    func search(_ query: String) async throws -> [String] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...100).contains(term.count), !term.contains("\n") else { throw APIError.input }
        let version = generation
        let client = try await ComposioCloud.client()
        try check(version)
        let data = try await client.discover("Find available tools to list records in this app: \(term)")
        try check(version)
        return try ComposioDirectory.discovered(data).keys.sorted()
    }

    private struct Selection {
        let client: ComposioCloud
        let data: [String: Any]
        let session: String
        let rows: [ComposioLinkedAccount]
    }

    private func select(_ toolkit: String, version: UUID, read: String? = nil) async throws -> Selection {
        let client = try await ComposioCloud.client()
        try check(version)
        let task = read ?? "list available records or retrieve my current user profile"
        let data = try await client.discover("Use \(ComposioDirectory.name(for: toolkit)) (\(toolkit)) to \(task).")
        try check(version)
        let session = try ComposioDirectory.session(data)
        guard let status = try ComposioDirectory.discovered(data)[toolkit] else {
            throw ComposioCloudError.unavailable("Composio fandt ikke den valgte tjeneste. Prøv at søge efter den igen.")
        }
        let rows: [ComposioLinkedAccount]
        if status["accounts"] != nil || status["connected_accounts"] != nil {
            rows = try ComposioDirectory.accounts(status, toolkit: toolkit)
        } else {
            let listing = try await client.manage(toolkit, action: .list, session: session)
            try check(version)
            rows = try ComposioDirectory.accounts(ComposioDirectory.result(listing, for: toolkit), toolkit: toolkit)
        }
        publish(rows, for: toolkit)
        return Selection(client: client, data: data, session: session, rows: rows)
    }

    func refresh(_ toolkit: String) async throws {
        let version = try begin(toolkit)
        defer { inFlight.remove(toolkit) }
        _ = try await select(toolkit, version: version)
    }

    func connect(_ toolkit: String) async throws -> URL {
        let version = try begin(toolkit)
        defer { inFlight.remove(toolkit) }
        let source = try await select(toolkit, version: version)
        try check(version)
        let data = try await source.client.manage(toolkit, action: .add, session: source.session)
        try check(version)
        let result = try ComposioDirectory.result(data, for: toolkit)
        let (url, id) = try ComposioDirectory.login(result)
        pending[toolkit] = Pending(session: source.session, expected: id, existing: Set(source.rows.map(\.id)))
        return url
    }

    func wait(_ toolkit: String) async throws {
        let version = try begin(toolkit)
        defer { inFlight.remove(toolkit) }
        guard let login = pending[toolkit] else {
            throw ComposioCloudError.unavailable("Der er intet igangværende login. Opdatér forbindelsen.")
        }
        let client = try await ComposioCloud.client()
        try check(version)
        // The wait tool can finish as soon as an *older* account is active.
        // Confirm the new ID separately, even on a timeout or a failed wait.
        _ = try? await client.call("COMPOSIO_WAIT_FOR_CONNECTIONS", [
            "session_id": login.session, "toolkits": [toolkit], "mode": "all"
        ])
        try check(version)
        let source = try await select(toolkit, version: version)
        guard ComposioDirectory.confirmed(source.rows, existing: login.existing, expected: login.expected) else {
            throw ComposioCloudError.unavailable("Den nye konto er endnu ikke bekræftet. Fuldfør login, og tjek igen.")
        }
        pending[toolkit] = nil
    }

    func disconnect(_ toolkit: String, accountID: String) async throws {
        let version = try begin(toolkit)
        defer { inFlight.remove(toolkit) }
        let displayed = accounts[toolkit] ?? []
        let source = try await select(toolkit, version: version)
        try ComposioDirectory.requireRemoval(accountID, displayed: displayed, current: source.rows)
        try check(version)
        // Drop stale access before an irreversible request. Never retry a removal.
        publish(source.rows.filter { $0.id != accountID }, for: toolkit)
        AgentConnectionAccess.shared.clearComposio(accountID: accountID)
        if toolkit == "gmail" { PhoneServiceAccess.revokeComposioMailboxes() }
        do {
            _ = try await source.client.manage(toolkit, action: .remove(accountID), session: source.session)
            try check(version)
            let current = try await select(toolkit, version: version)
            guard !current.rows.contains(where: { $0.id == accountID }) else { throw ComposioCloudError.invalidResponse }
        } catch {
            try check(version)
            throw ComposioCloudError.unavailable("Fjernelsen kunne ikke bekræftes. Tjek status hos Composio, før du prøver igen.")
        }
    }

    func read(_ toolkit: String, accountID: String, query: String = "") async throws -> String {
        let slug = try ComposioDirectory.readSlug(toolkit)
        let version = try begin(toolkit)
        defer { inFlight.remove(toolkit) }
        let source = try await select(toolkit, version: version, read: slug)
        guard source.rows.contains(where: { $0.active && $0.id == accountID }) else {
            throw ComposioCloudError.unavailable("Den valgte konto er ikke aktiv. Vælg en konto igen.")
        }
        let schema = try await source.client.readSchema(slug, discovery: source.data)
        try check(version)
        let arguments = try ComposioDirectory.arguments(toolkit, schema: schema, query: query)
        let output = try await source.client.execute(slug, arguments: arguments, discovery: source.data, accountID: accountID)
        try check(version)
        let text = try ComposioDirectory.preview(output)
        ConnectionLedger.shared.record(.used, for: .composio)
        return text
    }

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
        var active = Set((rows + toolRows).compactMap { row -> String? in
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
        // A legacy model refresh should not discard unrelated, verified services.
        active.formUnion(toolkits.subtracting(["gmail", "tavily", "veo", "grok", "deepseek"]))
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
        generation = UUID()
        accounts = [:]
        pending = [:]
        toolkits = []
        PhoneServiceAccess.revokeComposioMailboxes()
        AgentConnectionAccess.shared.clearComposio()
        UserDefaults.standard.removeObject(forKey: AgentInternetTools.paidSearchKey)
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
                MuseControlLabel(title: "Composio på iPhone", icon: "link")
                FadedDetailText(account.enabled ? "Bruger Wi-Fi eller mobildata, også når PC’en er slukket." : "Forbind Gmail, websøgning og cloudmodeller fra iPhone.")
                FadedDetailText("Tilslut tjenesterne hos Composio. Søgning og modelkald kan bruge din saldo.")
                if account.enabled {
                    FadedDetailText("Når du skifter eller fjerner nøglen, slettes gemte forbindelser og AI-tilladelser på denne iPhone. Konti hos Composio bevares. Fjern en enkelt konto under den valgte tjeneste.")
                }
                if let api {
                    FadedSecondaryButton(account.enabled ? "Opdatér fra denne PC" : "Forbind via denne PC",
                                         icon: "desktopcomputer") {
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
                MusePanel("Brug Composio-nøgle", icon: "key") {
                    SecureField("Composio For You-nøgle", text: $key)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    FadedPrimaryButton("Forbind", icon: "key") {
                        begin { try await account.install(key.trimmingCharacters(in: .whitespacesAndNewlines)); key = "" }
                    }.disabled(busy || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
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
    @ObservedObject private var account = ComposioCloudAccount.shared
    @AppStorage(AgentInternetTools.paidSearchKey) private var paidSearch = false
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        FadedCard(accent: FadedBrand.pc) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Søg fra iPhone").font(.headline).accessibilityAddTraits(.isHeader)
                FadedDetailText("Ved opslag sendes din søgning eller dit offentlige link til søgetjenesten.")
                option(.exa, "Gratis med grænse", "globe", "Exa · Ingen konto eller nøgle. Kræver Wi-Fi eller mobildata.")
                Divider()
                option(.composio, "Brug Composio", "link",
                       "Tavily · Egen konto følger din kvote. Søgning kan bruge Composio-saldo, hvis du tillader det.")
                if account.enabled {
                    Label(paidSearch ? "Brug af Composio-saldo er tilladt" : "Brug af Composio-saldo er slået fra",
                          systemImage: paidSearch ? "exclamationmark.triangle" : "info.circle").font(.subheadline)
                } else {
                    Label("Kræver en Composio-nøgle på iPhone.", systemImage: "key").font(.subheadline)
                }
                Divider()
                option(.disabled, "Slå fra på iPhone", "iphone", "En tilsluttet PC kan stadig bruges til opslag.")
            }
        }
    }

    private func option(_ choice: AgentInternetTools.WebProvider, _ title: String, _ symbol: String, _ detail: String) -> some View {
        Button { provider = choice } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    MuseControlLabel(title: title, icon: symbol)
                    Image(systemName: provider == choice ? "checkmark.circle.fill" : "circle")
                        .font(.title2).foregroundStyle(provider == choice ? palette.green : palette.secondary)
                        .accessibilityHidden(true)
                }
                FadedDetailText(detail)
            }.contentShape(Rectangle())
        }.buttonStyle(MusePress()).accessibilityElement(children: .combine)
            .accessibilityAddTraits(provider == choice ? .isSelected : [])
    }
}

@MainActor struct AgentPhoneConnections: View {
    @Environment(\.fadedPalette) private var palette
    let api: LiveAPI?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if palette.theme == .faded, let art = MuseBoardPhoto.connections {
                        MuseThumbnail(image: art, height: 198)
                    }
                    FadedDetailText("Søg fra chatten via Wi-Fi eller mobildata.")
                    PhoneWebSearchSettings()
                    ComposioCloudSetup(api: api)
                    FadedDetailText("Lokale modeller virker offline. Tænd PC’en for at bruge dens filer, programmer og modeller.")
                }.padding(FadedSpacing.edge)
            }
            .background { FadedBackground() }
            .navigationTitle("Forbindelser")
            .navigationBarTitleDisplayMode(.large)
            .toolbar { Button("Luk") { dismiss() } }
        }
    }
}
