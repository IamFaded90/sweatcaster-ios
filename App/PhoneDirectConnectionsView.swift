import SwiftUI

@MainActor struct PhoneDirectConnectionsView: View {
    private let serviceID: String?
    private let suggestedURL: String
    @ObservedObject private var store = PhoneDirectStore.shared
    @State private var client = ""
    @State private var endpoint = ""
    @State private var secret = ""
    @State private var removing: PhoneDirectAccount?
    @State private var output = ""
    @State private var operation: Task<Void,Never>?
    @State private var failure = false
    @State private var invocation: Invocation?
    private struct Invocation: Identifiable {
        let row: PhoneDirectAccount
        let name: String
        var id: String { row.id + name }
    }

    init(serviceID: String? = nil, suggestedURL: String = "") {
        self.serviceID = serviceID
        self.suggestedURL = suggestedURL
        _endpoint = State(initialValue: suggestedURL)
    }
    private var service: DirectRead? { serviceID.flatMap(DirectRead.init(rawValue:)) }
    private var visible: [PhoneDirectAccount] {
        store.accounts.filter { $0.service == serviceID && (suggestedURL.isEmpty || $0.endpoint == suggestedURL) }
    }
    var body: some View {
        List {
            if serviceID == nil {
                ForEach([false,true], id:\.self) { ms in
                    Section(ms ? "Microsoft" : "Google") {
                        ForEach(DirectRead.allCases.filter { $0.microsoft == ms }) { item in
                            NavigationLink {
                                PhoneDirectConnectionsView(serviceID:item.id)
                            } label: {
                                VStack(alignment:.leading,spacing:4) {
                                    MuseControlLabel(title: item.title, icon: illustration(item))
                                    if let time = store.checkedAt(item.id) {
                                        Text("Senest læst " + time.formatted()).font(.caption).foregroundStyle(.secondary)
                                    } else { Text(item.purpose).font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }.museRowSurface()
                }
                Section("Egne forbindelser") {
                    MuseRoute("MCP-server via HTTPS", icon: "network") { PhoneDirectConnectionsView(serviceID:"mcp") }
                }.museRowSurface()
            } else {
                if let service { setup(service) } else { serverForm }
                if operation != nil {
                    HStack { ProgressView(); Text("Kontrollerer…"); Spacer(); Button("Stop") { operation?.cancel() } }
                }
                if !output.isEmpty {
                    Section(failure ? "Kræver hjælp" : "Resultat") {
                        Text(verbatim:output).font(.callout).textSelection(.enabled).privacySensitive()
                        Button("Luk resultat") { output = "" }
                    }
                }
                ForEach(visible) { row in account(row) }
                if let service, service != .gmail, !visible.isEmpty {
                    MuseRoute("Adgang pr. AI", icon: "lock.shield") { AgentConnectionPermissionsView(serviceID:service.id) }
                }
            }
        }
        .scrollContentBackground(.hidden).background { FadedBackground() }
        .navigationTitle(service?.title ?? (serviceID == nil ? "Direkte på iPhone" : "MCP-server"))
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { operation?.cancel(); secret = ""; output = "" }
        .alert("Fjern fra iPhone?", isPresented: Binding(get:{removing != nil}, set:{if !$0 { removing = nil }}), presenting:removing) { row in
            Button("Fjern",role:.destructive) {
                do { try store.remove(row.id); output = "" }
                catch { failure = true; output = error.localizedDescription }
            }
            Button("Annuller",role:.cancel) {}
        } message: { row in
            Text("Fjern lokal adgang til \(row.label) for denne tjeneste og tilknyttede AI’er. Gemte opgaver og originaler bevares. Tilbagekald også adgangen hos udbyderen, hvis du ønsker det.")
        }
        .sheet(item:$invocation) { item in
            NavigationStack { DirectToolPrompt(row:item.row, name:item.name) }
        }
    }

    private func illustration(_ item: DirectRead) -> String {
        switch item {
        case .gmail, .outlook: "envelope.fill"
        case .googlecontacts: "person.2"
        case .googlecalendar, .microsoftcalendar: "calendar"
        case .googledrive, .onedrive: "icloud"
        case .googledocs: "doc"
        case .googlesheets: "square.grid.2x2"
        case .googleslides: "photo.stack"
        case .googletasks: "list.bullet.clipboard"
        case .googlechat: "bubble.left"
        }
    }

    private func setup(_ item: DirectRead) -> some View {
        Section {
            Text(item.purpose)
            TextField("Offentligt klient-id til iOS",text:$client)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            FadedDetailText("Kræver et registreret klient-id og den relevante API hos udbyderen. Indtast aldrig en klienthemmelighed her. Nyt login på samme konto erstatter forbindelsen og nulstiller AI-adgangen.")
            Button {
                run {
                    try await store.signIn(item, client:client.trimmingCharacters(in:.whitespacesAndNewlines))
                    return "Læseadgangen er kontrolleret. Du vælger adgangen for hver AI separat."
                }
            } label: {
                MuseControlLabel(title: visible.isEmpty ? "Forbind og kontrollér" : "Tilføj konto eller log ind igen", icon: illustration(item))
            }.buttonStyle(MusePress()).disabled(operation != nil || client.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if item.microsoft {
                Link("Registrér mobilapp hos Microsoft",destination:URL(string:"https://entra.microsoft.com/")!)
                Text("Returadresse  fadedai://oauth/microsoft").font(.caption).textSelection(.enabled)
            } else {
                Link("Opsæt iOS-klient hos Google",destination:URL(string:"https://console.cloud.google.com/auth/clients")!)
                Text("App-id  " + (Bundle.main.bundleIdentifier ?? "")).font(.caption).textSelection(.enabled)
            }
        } header: { Text("Direkte uden PC") }.museRowSurface()
        .onAppear {
            if client.isEmpty { client = store.accounts.first(where: {DirectRead(rawValue:$0.service)?.microsoft == item.microsoft})?.client ?? "" }
        }
    }

    private var serverForm: some View {
        Section {
            TextField("https://…/mcp",text:$endpoint).keyboardType(.URL).textInputAutocapitalization(.never)
                .autocorrectionDisabled().disabled(!suggestedURL.isEmpty)
            SecureField("Personligt Bearer-token, hvis krævet",text:$secret)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            FadedDetailText("Brug kun en betroet HTTPS-server uden nøgler i URL’en. Kræver offentlig adgang eller et Bearer-token udstedt til netop denne server. Samme adresse erstatter den tidligere adgang.")
            Button {
                let key = secret
                secret = ""
                run {
                    try await store.addServer(endpoint, secret:key)
                    return "Værktøjslisten blev hentet. Hvert kald kræver dit ja."
                }
            } label: {
                MuseControlLabel(title: "Kontrollér og gem server", icon: "network")
            }.buttonStyle(MusePress()).disabled(operation != nil || PhoneConnectionRules.server(endpoint) == nil)
        }.museRowSurface()
    }

    private func account(_ row: PhoneDirectAccount) -> some View {
        Section {
            Label(row.label, systemImage:"person.crop.circle").privacySensitive()
            if let endpoint = row.endpoint { Text(verbatim:endpoint).font(.caption).textSelection(.enabled) }
            if let checked = row.checked { Text("Senest kontrolleret " + checked.formatted()).font(.footnote) }
            else { Label("Kræver ny kontrol",systemImage:"exclamationmark.triangle") }
            Button("Test læseadgang",systemImage:"arrow.clockwise") {
                run { try await store.read(row) }
            }
            if !row.tools.isEmpty {
                MusePanel("Værktøjer · \(row.tools.count)", icon: "dial.medium") {
                    ForEach(row.tools,id:\.self) { name in
                        Button(name) { invocation = Invocation(row:row,name:name) }
                    }
                }
            }
            Button("Fjern fra iPhone",role:.destructive) { removing = row }
        }.museRowSurface().disabled(operation != nil)
    }

    private func run(_ action: @escaping @MainActor () async throws -> String) {
        guard operation == nil else { return }
        output = ""; failure = false
        operation = Task { @MainActor in
            defer { operation = nil }
            do { let result = try await action(); try Task.checkCancellation(); output = result }
            catch is CancellationError { output = "Afbrudt" }
            catch { failure = true; output = (error as? DirectError ?? .offline).localizedDescription }
        }
    }
}

@MainActor private struct DirectToolPrompt: View {
    let row: PhoneDirectAccount
    let name: String
    @Environment(\.dismiss) private var dismiss
    @State private var args = "{}"
    @State private var confirmed: String?
    @State private var running = false
    @State private var result = ""
    var body: some View {
        Form {
            Section("Server") {
                Text(verbatim:row.endpoint ?? "")
                Text(verbatim:name).font(.headline)
            }.museRowSurface()
            Section("Argumenter i JSON") {
                TextEditor(text:$args).font(.body.monospaced()).frame(minHeight:120)
                Button("Gennemse og godkend") { confirmed = args }
                    .disabled(running || args.utf8.count > 16000 || !result.isEmpty)
            }.museRowSurface()
            if running { ProgressView() }
            if !result.isEmpty { Text(verbatim:result).textSelection(.enabled) }
        }.musePageSurface()
        .navigationTitle("Manuelt kald")
        .toolbar { Button("Luk") { dismiss() }.disabled(running) }
        .interactiveDismissDisabled(running)
        .alert("Kør \(name) hos \(row.label)?",isPresented:Binding(get:{confirmed != nil},set:{if !$0 { confirmed = nil }}),presenting:confirmed) { frozen in
            Button("Godkend dette kald",role:.destructive) {
                guard !running else { return }
                running = true
                Task {
                    defer { running = false }
                    do { result = try await PhoneDirectStore.shared.invoke(row,name:name,arguments:frozen) }
                    catch { result = "Udfaldet er ukendt. Kontrollér serveren, før du forsøger igen." }
                }
            }
            Button("Annuller",role:.cancel) {}
        } message:{ value in
            Text("Serveren kan ændre eller slette data, sende beskeder eller bruge saldo. Kun fortsæt, hvis du kender handlingen.\n\n" + value)
        }
    }
}
