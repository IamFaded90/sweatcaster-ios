import SwiftUI

@MainActor struct AgentSaleConnection: View {
    let api: LiveAPI
    @State var access: AgentSaleAccess?
    @State private var appID = ""
    @State private var appKey = ""
    @State private var publicKey = ""
    @State private var alias = ""
    @State private var busy = false
    @State private var notice: String?
    @State private var waiting = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Form {
                if let picture = MusePlace.shop.artwork {
                    MuseThumbnail(image: picture, height: 118, radius: 16)
                        .accessibilityHidden(true).museRowSurface()
                }
                if access?.authorized == true {
                    Section {
                        Label("Tradera er forbundet", systemImage: "checkmark.circle.fill")
                        if let name = access?.alias { Text(name) }
                        Text("Salgsagenten kan klargøre dine annoncer og følge deres salgsstatus.")
                    }.museRowSurface()
                } else {
                    if access?.hasPublicKey != true {
                        Section("1 · Forbind Tradera på PC’en") {
                            Text("Har du allerede koblet Tradera til prisvagter, genbruges forbindelsen.")
                            if access?.configured != true {
                                TextField("Tradera-appens ID", text: $appID).keyboardType(.numberPad)
                                SecureField("Appnøgle", text: $appKey)
                            }
                            SecureField("Offentlig nøgle fra Tradera-appen", text: $publicKey)
                            Button("Gem forbindelse krypteret på PC’en") { configure() }
                                .disabled(publicKey.isEmpty || busy)
                            Link("Åbn Traderas udviklerside", destination: URL(string: "https://api.tradera.com/")!)
                        }.museRowSurface()
                    }
                    Section(access?.hasPublicKey == true ? "Log ind hos Tradera" : "2 · Log ind hos Tradera") {
                        TextField("Dit Tradera-brugernavn", text: $alias).textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Log ind hos Tradera", systemImage: "arrow.up.forward.app") { login() }
                            .disabled(alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                      access?.hasPublicKey != true || busy)
                        if waiting {
                            Text("Godkend adgangen hos Tradera, og vend tilbage.")
                            Button("Jeg har godkendt · Opdatér") { finish() }.disabled(busy)
                        }
                    }.museRowSurface()
                    Section {
                        Label("Du kan også bruge Tradera på PC’en via salgsagentens PC-knap.", systemImage: "desktopcomputer")
                            .font(.callout)
                    }.museRowSurface()
                }
                if busy { ProgressView("Forbinder…").museRowSurface() }
                if let notice { Text(notice).foregroundStyle(.secondary).museRowSurface() }
            }
            .musePageSurface()
            .navigationTitle("Forbind Tradera").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { dismiss() } } }
            .task { access = try? await api.moduleJSON("sales/access") }
        }
    }

    private func configure() {
        run {
            let body = ["action": "configure", "appID": appID, "appKey": appKey, "publicKey": publicKey]
            access = try await api.moduleJSON("sales/access", upload: JSONEncoder().encode(body))
            appKey = ""; publicKey = ""
        }
    }

    private func login() {
        run {
            struct Login: Decodable { let url: URL }
            let response: Login = try await api.moduleJSON("sales/access", upload:
                JSONEncoder().encode(["action": "login", "alias": alias.trimmingCharacters(in: .whitespacesAndNewlines)]))
            guard response.url.scheme == "https", response.url.host == "api.tradera.com",
                  response.url.path == "/token-login" else { throw APIError.malformed }
            waiting = true
            openURL(response.url)
        }
    }

    private func finish() {
        run {
            access = try await api.moduleJSON("sales/access", upload: JSONEncoder().encode(["action": "finish"]))
            if access?.authorized == true { waiting = false }
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        notice = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await work() }
            catch { notice = (error as? APIError)?.title ?? "Tradera-forbindelsen kunne ikke godkendes." }
        }
    }
}
