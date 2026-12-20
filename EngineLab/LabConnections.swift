#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI

@MainActor struct LabConnections: View {
    let owner:UUID
    let servicesAllowed:Bool
    let cloudAllowed:Bool
    let allowGrant:Bool
    let onGrant:(LabServiceGrant) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var rows = [LabServiceAccount]()
    @State private var mode = LabServiceAccount.Mode.direct
    @State private var service = DirectRead.gmail
    @State private var client = ""
    @State private var user = ""
    @State private var candidates = [LabServices.Candidate]()
    @State private var dynamicCandidates = [LabServices.PrivateAccount]()
    @State private var showSearch = true
    @State private var advanced = false
    @State private var search = ""
    private func matches(_ name:String) -> Bool {
        search.isEmpty || name.localizedCaseInsensitiveContains(search)
    }
    static func googleClient(_ rows: [LabServiceAccount]) -> String? {
        let configured = Bundle.main.object(forInfoDictionaryKey:"GIDClientID") as? String
        let existing = rows.first { $0.mode == .direct && $0.service?.microsoft == false }?.client
        return [configured, existing].compactMap({ $0 }).first(where:{ $0.hasSuffix(".apps.googleusercontent.com") })
    }
    private func connectGoogle() {
        mode = .direct
        service = .gmail
        if let id = Self.googleClient(rows) {
            client = id
            add()
        } else {
            gmailSetup = true
        }
    }
    @State private var catalog = false
    @State private var exchange = false
    @State private var startGmail = false
    @State private var gmailSetup = false
    @State private var imported = [LabCatalogPackage.Service]()
    @State private var removingSuggestion:LabCatalogPackage.Service?
    @State private var showDefinitions = true
    @State private var configs = [LabServices.AuthConfig]()
    @State private var pending:LabServices.Login?
    @State private var project:UUID?
    @State private var secret = ""
    @State private var endpoint = ""
    @State private var useKey = false
    @State private var notice = ""
    @State private var failure = false
    @State private var removing:LabServiceAccount?
    @State private var configuring:LabServiceAccount?
    @State private var work:Task<Void,Never>?

    init(owner:UUID, servicesAllowed:Bool = true, allowGrant:Bool = true, cloudAllowed:Bool = false, onGrant:@escaping (LabServiceGrant) -> Void) {
        self.owner = owner
        self.cloudAllowed = cloudAllowed
        self.servicesAllowed = servicesAllowed
        self.allowGrant = allowGrant
        self.onGrant = onGrant
    }
    private func message(_ error:Error) {
        failure = true
        notice = (error as? DirectError)?.localizedDescription ?? DirectError.offline.localizedDescription
    }
    private func refresh() {
        do {
            rows = try LabServices.accounts(owner)
            imported = LabCatalogStore.pending(owner)
        }
        catch { rows = []; imported = []; message(error) }
    }
    private func run(_ operation:@escaping @MainActor () async throws -> String) {
        guard servicesAllowed, work == nil else { return }
        notice = ""
        work = Task { @MainActor in
            defer { work = nil }
            do {
                let text = try await operation()
                try Task.checkCancellation()
                failure = false
                notice = text
                refresh()
            } catch is CancellationError { }
            catch { message(error) }
        }
    }
    private var knownProject:LabServiceAccount? {
        rows.first { $0.id == project && $0.mode == .composio }
    }
    private var projectKey:String { knownProject?.token.access ?? trim(secret) }
    private var projectUser:String { knownProject?.client ?? trim(user) }
    private func add(_ candidate:LabServices.Candidate? = nil) {
        run {
            let item:LabServiceAccount
            switch mode {
            case .direct:
                item = try await LabServiceOAuth.signIn(service,client:trim(client))
            case .composio:
                guard let candidate, candidate.usable else { throw DirectError.changed }
                item = try await LabServices.composio(candidate.service,user:projectUser,account:candidate.id,key:projectKey)
            case .mcp:
                item = try await LabServices.mcp(trim(endpoint),key:trim(secret),apiKey:useKey)
            case .openAPI:
                item = try await LabServices.openAPI(trim(endpoint),key:trim(secret),apiKey:useKey)
            }
            try LabServices.install(item,owner:owner)
            secret = ""
            if item.mode == .composio { project = item.id }
            return item.identityResult
        }
    }
    private func trim(_ string:String) -> String { string.trimmingCharacters(in:.whitespacesAndNewlines) }
    private func grant(_ value:LabServiceGrant) {
        guard servicesAllowed, allowGrant, value.owner == owner else { return }
        onGrant(value)
        dismiss()
    }

    private func pluginLogo(_ asset:String) -> some View {
        Image(asset).renderingMode(.original).resizable().scaledToFit()
            .padding(7).frame(width:40,height:40)
            .background(.white,in:RoundedRectangle(cornerRadius:10))
            .accessibilityHidden(true)
    }

    private func serviceTile(_ title: String, action: String, asset: String?) -> some View {
        VStack(spacing: 8) {
            if let asset { pluginLogo(asset) }
            else { Image(systemName: "desktopcomputer").font(.title2).frame(height: 40) }
            Text(title).font(.headline)
            Text(action).font(.subheadline.weight(.semibold))
                .foregroundStyle(Color(red: 1, green: 0.76, blue: 0.58))
        }
        .multilineTextAlignment(.center).padding(10)
        .frame(maxWidth: .infinity, minHeight: 128)
        .labGlass(in: RoundedRectangle(cornerRadius: 16))
    }
    var body:some View {
        NavigationStack {
            List {
                if showSearch {
                    TextField("Søg efter plugin eller konto", text:$search)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                }
                if servicesAllowed && cloudAllowed && matches("LocalAI PC modeller chat") {
                    NavigationLink { LabCloudroom(owner: owner, localAI: true) } label: {
                        Label("LocalAI · prøv en PC-model", systemImage: "desktopcomputer")
                    }
                }
                if servicesAllowed && cloudAllowed && matches("Cloudroom agent server kode") {
                    NavigationLink { LabCloudroom(owner: owner) } label: {
                        Label("Cloudroom · agentopgaver", systemImage: "cloud.fill")
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 10) {
                    if servicesAllowed && matches("Kommunikation Gmail Google e-mail") {
                        Button(action: connectGoogle) {
                            let account = rows.first { $0.mode == .direct && $0.service == .gmail }
                            serviceTile("Gmail", action: account == nil ? "Vælg konto" : "Skift konto", asset: "PluginGmail")
                                .accessibilityValue(account?.label ?? "")
                        }
                    }
                    if servicesAllowed && cloudAllowed {
                        ForEach(LabCloudProvider.allCases, id: \.self) { provider in
                            if matches("AI og modeller " + provider.title) {
                                NavigationLink {
                                    LabCloudView(owner: owner, initialProvider: provider)
                                } label: {
                                    serviceTile(provider.title, action: "Åbn opsætning",
                                                asset: provider == .nvidia ? "PluginNvidia" : "PluginOpenRouter")
                                }
                            }
                        }
                    }
                    if allowGrant && matches("PC computer parring QR") {
                        NavigationLink { LabComputerView(owner: owner) } label: {
                            serviceTile("Bottens computer", action: "PC-forbindelse", asset: nil)
                        }
                    }
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                if servicesAllowed {
                    Section {
                        if allowGrant && !rows.isEmpty {
                            Button { catalog = true } label: { Label("Søg i mine værktøjer",systemImage:"magnifyingglass") }
                        }
                        Button { exchange = true } label: { Label("Importér eller del opsætning",systemImage:"arrow.up.arrow.down") }
                    } footer: {
                        Text("HTTPS-tjenester kan bruges med slukket PC, når udbyderen er tilgængelig. Tjenester på din PC kræver, at den er tændt.")
                    }
                } else {
                    Label("Forbindelser er slået fra for denne bot. Du kan stadig afbryde en gemt forbindelse på iPhone.",systemImage:"lock")
                }
                if !rows.isEmpty {
                    Section {
                        ForEach(rows.filter { matches($0.display) }) { row in saved(row) }
                    } header: {
                        Text("Kun denne bot")
                    } footer: {
                        if servicesAllowed && allowGrant {
                            Text("Giv læseadgang til én ny opgave. Svar og kvitteringer gemmes lokalt i samtalen. Ingen afsendelse.")
                        }
                    }
                }
                if servicesAllowed {
                    if !imported.isEmpty { suggestions }
                    Button { advanced.toggle() } label: {
                        Label("Manuel opsætning",systemImage:advanced ? "chevron.up" : "chevron.down")
                    }
                    if advanced { addSection }
                    Section {
                        Text("Brug kun betroede tjenester. Nøgler gemmes i iPhones nøglering. En kontrol henter kun kontooplysninger eller en værktøjsliste. Du godkender selve opslaget særskilt.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(work != nil)
            .safeAreaInset(edge:.bottom) {
                if work != nil {
                    HStack {
                        ProgressView()
                        Text("Kontakter tjenesten…")
                        Spacer()
                        Button("Stop") { work?.cancel() }
                    }.padding().labGlass(in: Rectangle())
                } else if !notice.isEmpty {
                    Label(notice,systemImage:failure ? "exclamationmark.triangle" : "info.circle")
                        .font(.callout).foregroundStyle(failure ? Color.orange : Color.primary)
                        .padding().frame(maxWidth:.infinity,alignment:.leading).labGlass(in: Rectangle())
                }
            }
            .scrollContentBackground(.hidden)
            .background(LabPalette.dusk.ignoresSafeArea())
            .navigationTitle("Plugins og forbindelser")
            .navigationBarTitleDisplayMode(.inline)
             .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Luk") { dismiss() } }
                ToolbarItem(placement:.primaryAction) {
                    Button(showSearch ? "Luk søgning" : "Søg",systemImage:showSearch ? "xmark.circle" : "magnifyingglass") {
                        showSearch.toggle()
                        if !showSearch { search = "" }
                    }
                }
            }
            .onAppear { refresh() }
            .onDisappear { work?.cancel(); secret = "" }
            .onChange(of:owner) { _,_ in work?.cancel(); secret = ""; dismiss() }
            .onChange(of:allowGrant) { _,enabled in
                if !enabled { catalog = false; configuring = nil }
            }
            .onChange(of:servicesAllowed) { _,enabled in
                if !enabled {
                    work?.cancel()
                    catalog = false; configuring = nil; exchange = false
                    secret = ""; notice = ""; resetProject()
                }
            }
            .alert("Afbryd forbindelsen?",isPresented:Binding(get:{ removing != nil },set:{ if !$0 { removing = nil } }),
                   presenting:removing) { row in
                Button("Afbryd",role:.destructive) {
                    do {
                        try LabServices.disconnect(owner:owner,id:row.id)
                        if row.id == project { project = nil }
                        notice = ""; refresh()
                    } catch { message(error) }
                }
                Button("Annuller",role:.cancel) {}
            } message: { row in
                Text("Fjern \(row.display) og nøglen fra denne bot. Tidligere chats bevares. Adgang hos udbyderen tilbagekaldes separat.")
            }
            .sheet(isPresented:$gmailSetup,onDismiss:{
                if startGmail { startGmail = false; if servicesAllowed { add() } }
            }) {
                NavigationStack {
                    Form {
                        Text("Giv denne bot adgang til at læse Gmail med din Google-konto.")
                        TextField("Google OAuth-klient-id til iOS",text:$client)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Fortsæt til Google") {
                            startGmail = true
                            gmailSetup = false
                        }.disabled(client.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }
                    .navigationTitle("Forbind Gmail")
                    .toolbar { Button("Annuller") { gmailSetup = false } }
                }
            }
            .sheet(isPresented:$exchange,onDismiss:{ showDefinitions = true; refresh() }) { LabCatalogExchange(owner:owner) }
            .sheet(isPresented:$catalog) {
                LabCatalogPicker(owner:owner,goal:"") { value in catalog = false; grant(value) }
            }
            .sheet(item:$configuring) { item in
                LabCatalogPicker(owner:owner,goal:"",filter:item.id) { value in configuring = nil; grant(value) }
            }
        }
    }

    private var suggestions:some View {
        Section {
            DisclosureGroup("Forslag fra opsætning · \(imported.count)",isExpanded:$showDefinitions) {
                ForEach(imported) { item in
                    VStack(alignment:.leading,spacing:6) {
                        Text(item.name).font(.headline)
                        Text(item.url).font(.caption).foregroundStyle(.secondary)
                        Text("Forslag fra en fil. Giver ingen adgang.").font(.caption)
                        HStack {
                            Button("Sæt op") {
                                mode = item.kind == .composio ? .composio : item.kind == .mcp ? .mcp : .openAPI
                                endpoint = item.kind == .composio ? "" : item.url
                                project = nil; secret = ""; resetProject()
                                showDefinitions = false
                                failure = false; notice = item.kind == .composio ? "Angiv dit projekt under Tilføj forbindelse." : "Kontrollér adressen under Tilføj forbindelse."
                            }
                            Spacer()
                            Button("Slet forslag",role:.destructive) { removingSuggestion = item }
                        }.buttonStyle(.borderless)
                    }
                }
            }
        }
        .alert("Slet forslag?",isPresented:Binding(get:{ removingSuggestion != nil },set:{ if !$0 { removingSuggestion = nil } }),
               presenting:removingSuggestion) { item in
            Button("Slet forslag",role:.destructive) {
                do { try LabCatalogStore.remove(item,owner:owner); refresh() } catch { message(error) }
            }
            Button("Annuller",role:.cancel) {}
        } message: { item in
            Text("Fjerner kun forslaget \(item.name) fra denne bot. Konti, nøgler, den oprindelige JSON-fil og opsætningen på PC bevares.")
        }
    }

    private func saved(_ row:LabServiceAccount) -> some View {
        VStack(alignment:.leading,spacing:9) {
            Label(row.display,systemImage:row.mode == .mcp ? "network" : row.service == .gmail ? "envelope" : "link")
                .font(.headline)
            Text("\(row.mode.rawValue) · Sidst kontrolleret \(row.checked.formatted(date:.abbreviated,time:.shortened))")
                .font(.caption).foregroundStyle(.secondary)
            Text(row.description).font(.subheadline)
            if row.dynamic {
                Text("\(row.tools.count) læseværktøjer").font(.caption)
            }
            if servicesAllowed && allowGrant {
                Button {
                    if row.dynamic { configuring = row }
                    else { grant(.init(owner:owner,row:row)) }
                } label: {
                    Label(row.dynamic ? "Vælg værktøj" : "Giv adgang én gang",systemImage:"key")
                }.buttonStyle(.borderedProminent)
            }
            HStack {
                if servicesAllowed {
                    Button(row.dynamic ? "Opdatér værktøjer" : "Test konto") {
                        run {
                            let status = try await LabServices.checkIdentity(owner:owner,id:row.id)
                            guard row.dynamic else { return status }
                            let updated = try LabServices.current(owner,row.id)
                            let added = updated.tools.filter { !row.tools.contains($0) }.count
                            let removed = row.tools.filter { !updated.tools.contains($0) }.count
                            return "\(status) \(updated.tools.count) værktøjer · \(added) nye eller ændrede · \(removed) gamle fjernet."
                        }
                    }
                }
                Spacer()
                Button("Afbryd",role:.destructive) { removing = row }
            }.buttonStyle(.borderless)
        }.padding(.vertical,4)
    }

    private var addSection:some View {
        Section("Tilføj forbindelse") {
            Picker("Forbind via",selection:$mode) {
                ForEach(LabServiceAccount.Mode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)
            .onChange(of:mode) { _,_ in secret = ""; notice = ""; resetProject() }
            if mode == .direct {
                Picker("Tjeneste",selection:$service) {
                    ForEach(DirectRead.allCases) { Text($0.title).tag($0) }
                }
                Text(service.purpose).font(.footnote).foregroundStyle(.secondary)
            }
            Group {
                switch mode {
                case .direct:
                    TextField("OAuth-klient-id",text:$client)
                    Text(service.microsoft ? "Brug en offentlig klient med returadressen fadedaitest://oauth/microsoft." :
                        "Brug et Google OAuth-klient-id til iOS for denne app. Tjenestens API skal være aktiveret.")
                        .font(.footnote).foregroundStyle(.secondary)
                case .composio:
                    composioFields
                case .mcp,.openAPI:
                    TextField(mode == .mcp ? "https://server.dk/mcp" : "https://server.dk/openapi.json",text:$endpoint)
                        .keyboardType(.URL).onChange(of:endpoint) { _,_ in secret = "" }
                    Picker("Godkendelse",selection:$useKey) {
                        Text("Bearer").tag(false)
                        Text("x-api-key").tag(true)
                    }
                    SecureField("Nøgle eller token (valgfri)",text:$secret)
                    Text(mode == .mcp ? "Streamable HTTP over HTTPS. Kun værktøjer, som serveren markerer som læseadgang, vises." :
                        "OpenAPI 3 i JSON. Kun GET med operationId på samme server og enkle sti- eller søgefelter. Nøglen sendes også ved hentning af beskrivelsen.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.textInputAutocapitalization(.never).autocorrectionDisabled()
            if mode != .composio {
                Button { add() } label: {
                    Label(mode == .direct ? "Log ind og test" : "Test og gem",systemImage:"plus.circle")
                }
            }
        }
    }

    @ViewBuilder private var composioFields:some View {
        if rows.contains(where:{ $0.mode == .composio }) {
            Picker("Projekt",selection:$project) {
                Text("Ny nøgle").tag(nil as UUID?)
                ForEach(rows.filter { $0.mode == .composio }) { item in
                    Text("Som \(item.display)").tag(Optional(item.id))
                }
            }.onChange(of:project) { _,_ in secret = ""; resetProject() }
        }
        if knownProject == nil {
            TextField("Bruger-id i Composio",text:$user).onChange(of:user) { _,_ in resetProject() }
            SecureField("API-nøgle til projektet",text:$secret).onChange(of:secret) { _,_ in resetProject() }
        }
        Text("Composio formidler opslag og kan se dataene. En projektnøgle kan have bredere adgang. Listen viser kun understøttede private konti.")
            .font(.footnote).foregroundStyle(.secondary)
        Button {
            run {
                candidates = []
                dynamicCandidates = []
                let privateRows = try await LabServices.privateAccounts(user:projectUser,key:projectKey)
                candidates = privateRows.compactMap(\.direct)
                dynamicCandidates = privateRows.filter { $0.direct == nil && $0.status == "ACTIVE" }
                return candidates.isEmpty && dynamicCandidates.isEmpty ? "Ingen understøttede konti fundet. Tjek bruger-id og projekt." : "Vælg en konto for at teste og gemme."
            }
        } label: {
            Label("Hent mine konti",systemImage:"person.crop.circle.badge.checkmark")
        }.disabled(projectUser.isEmpty || projectKey.isEmpty)
        linkFields
        ForEach(dynamicCandidates) { entry in
            VStack(alignment:.leading,spacing:6) {
                Text(entry.title).font(.headline)
                Text("Hent værktøjer markeret som læseadgang. Forbindelsen gemmes kun, hvis vi finder brugbare værktøjer.").font(.footnote)
                Button("Hent værktøjer og gem") {
                    run {
                        let item = try await LabServices.dynamic(entry,user:projectUser,key:projectKey)
                        try LabServices.install(item,owner:owner)
                        project = item.id; secret = ""
                        return "\(item.title) · \(item.tools.count) værktøjer"
                    }
                }.buttonStyle(.bordered)
            }
        }
        ForEach(candidates) { entry in
            VStack(alignment:.leading,spacing:6) {
                Text(entry.title).font(.headline)
                Text(entry.service.purpose).font(.footnote).foregroundStyle(.secondary)
                if entry.usable {
                    Button("Aktiv · Test og gem") { add(entry) }.buttonStyle(.bordered)
                } else {
                    Text("Kræver handling i Composio · \(entry.status)").font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }

    private func resetProject() {
        candidates = []
        dynamicCandidates = []
        configs = []
        pending = nil
    }

    @ViewBuilder private var linkFields:some View {
        if let login = pending {
            Text("Afslut login til \(login.config.title) i browseren. Kontrollér derefter kontoen her.")
                .font(.footnote)
            Button("Kontrollér ny konto") {
                run {
                    let entry = try await LabServices.confirm(login,key:projectKey)
                    pending = nil
                    candidates = [entry]
                    return "Kontoen er aktiv. Vælg Test og gem for at tilføje den til botten."
                }
            }
            Button("Luk logintrin",role:.cancel) { pending = nil }
        } else {
            Button {
                run {
                    configs = try await LabServices.authConfigs(key:projectKey)
                    return configs.isEmpty ? "Ingen understøttet OAuth-konfiguration i projektet. Opret den først i Composio." : "Vælg en tjeneste for at starte login."
                }
            } label: {
                Label("Tilslut en ny konto",systemImage:"person.badge.plus")
            }.disabled(projectUser.isEmpty || projectKey.isEmpty)
            if !configs.isEmpty {
                Text("Åbner Composio i browseren. Tjek de ønskede tilladelser før login. Forbindelsen kan give Composio mere end læseadgang.")
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach(configs) { config in
                    Button("Log ind · \(config.title)") {
                        run {
                            let (login,url) = try await LabServices.login(config,user:projectUser,key:projectKey)
                            try Task.checkCancellation()
                            pending = login
                            candidates = []
                            configs = []
                            openURL(url) { opened in
                                if !opened {
                                    pending = nil
                                    notice = "Kunne ikke åbne login i browseren."
                                    failure = true
                                }
                            }
                            return "Afventer login til " + config.service.title
                        }
                    }
                }
            }
        }
    }
}
#endif
