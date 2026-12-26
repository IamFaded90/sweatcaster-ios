import Contacts
import PhoneAgentCore
import EventKit
import SwiftUI
import UIKit

/// Both checks are opt-in. Reports last only for this visit.
@MainActor struct PhoneConnectionDiagnosticsView: View {
    var api: LiveAPI? = nil
    var openPairing: (() -> Void)? = nil

    @State private var report: [PhoneDiagnostic] = []
    @State private var ticket: UUID?
    @State private var includeNetwork = false
    @State private var progress = ""
    @State private var finished: Date?
    @State private var showStorage = false
    @State private var showModels = false
    @Environment(\.scenePhase) private var phase
    @State private var showAllServices = false
    @Environment(\.fadedPalette) private var diagnosticPalette
    @Environment(\.dynamicTypeSize) private var diagnosticType
    private let featured = ["gmail","googledrive","github","notion","googlecalendar","googlesheets",
        "dropbox","one_drive","googlephotos","google_maps","youtube","twitch","instagram","facebook",
        "discord","deepseek","grok","veo","openai","claude","nvidia","openrouter","huggingface"]

    private var serviceRows: some View {
        Section {
            ForEach(Array(featured.prefix(showAllServices ? featured.count : 6)), id: \.self) { slug in
                DiagnosticServiceRow(slug: slug, api: api)
                    .disabled(ticket != nil)
            }
            Button(showAllServices ? "Vis færre" : "Vis flere tjenester") {
                showAllServices.toggle()
            }.buttonStyle(.borderless)
            NavigationLink {
                FadedServiceCatalogView(pcAPI: api) { route in
                    ConnectionsView.serviceDestination(route, pcAPI: api)
                }
            } label: { Label("Find en forbindelse", systemImage: "magnifyingglass") }
        } header: { Text("Forbindelser") } footer: {
            Text("Kontakten styrer AI’ens læseadgang. Tryk på navnet for at åbne tjenesten.")
        }.museRowSurface()
    }

    var body: some View {
        List {
            if diagnosticPalette.theme == .faded, let image = MuseBoardPhoto.connections ?? MusePlace.network.darkArtwork {
                MuseThumbnail(image: image, height: 208, radius: 22)
                    .accessibilityHidden(true)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            if report.isEmpty && diagnosticPalette.theme == .faded { serviceRows }
            Section {
                if diagnosticPalette.theme == .faded {
                    let layout = diagnosticType.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
                    layout {
                        Button { start(network: false) } label: {
                            Label("iPhone", systemImage: "iphone")
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(diagnosticPalette.cyan, in: Capsule())
                                .foregroundStyle(.black)
                        }.accessibilityLabel("Tjek kun iPhone")
                        Button { start(network: true) } label: {
                            Label("PC og Cloud", systemImage: "network")
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(.thinMaterial, in: Capsule())
                        }.accessibilityLabel("Tjek også PC og Cloud")
                    }.buttonStyle(.plain).disabled(ticket != nil).font(.subheadline.weight(.semibold))
                    Text("PC og Cloud kontakter dine tjenester for at tjekke forbindelsen. Ingen beskeder læses.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                VStack(alignment: .leading, spacing: 7) {
                    Button { start(network: false) } label: {
                        MuseChoice(title: "Tjek kun iPhone", icon: "iphone", height: 75)
                    }.buttonStyle(MusePress()).disabled(ticket != nil)
                    FadedDetailText("Uden net. Tjekker model, RAM, plads, stemmer, tilladelser og gemte forbindelser.")
                }
                VStack(alignment: .leading, spacing: 7) {
                    Button { start(network: true) } label: {
                        MuseChoice(title: "Tjek også PC og Cloud", icon: "network", height: 75)
                    }.buttonStyle(MusePress()).disabled(ticket != nil)
                    FadedDetailText("Tjekker også PC-status og henter nøglestatus eller lister fra tjenester med gemt nøgle. Ingen chat, søgning eller læsning af private filer og beskeder.")
                }
                }
                if ticket != nil {
                    ProgressView(progress)
                    Button("Stop tjek", role: .cancel) { stop("Tjekket er afbrudt. Listen er ufuldstændig.") }
                } else if let finished {
                    let problems = report.filter { $0.state == .attention }.count
                    Text(problems == 0 ? "Ingen fejl i de udførte tjek" : "Kræver opmærksomhed · \(problems)")
                        .font(.headline)
                    FadedDetailText("Seneste tjek her · \(finished.formatted(date: .abbreviated, time: .shortened)). Kør igen efter ændringer.")
                } else if !progress.isEmpty { FadedDetailText(progress) }
            } header: { Text("Tjek forbindelser") }.museRowSurface()
            if report.isEmpty && diagnosticPalette.theme != .faded { serviceRows }
            if !report.isEmpty {
                group(.attention, "Kræver opmærksomhed")
                group(.verified, "Kontrolleret")
                group(.localOnly, "Kun lokal status")
                group(.optional, "Valgfrit eller ikke sat op")
                serviceRows
            }
        }
        .navigationTitle(diagnosticPalette.theme == .faded ? "Forbindelser" : "Forbindelsestjek")
        .navigationBarTitleDisplayMode(diagnosticPalette.theme == .faded ? .large : .inline)
        .musePageSurface()
        .sheet(isPresented: $showModels) { PhoneModelsView(pcAPI: api) }
        .sheet(isPresented: $showStorage) { PhoneStorageView() }
        .task(id: ticket) { if let ticket { await run(ticket) } }
        .onDisappear { if ticket != nil { stop("Tjekket blev afbrudt.") } }
        .onChange(of: phase) { _, value in
            if value == .background { invalidate() }
        }
        .onChange(of: api?.queueTargetID) { _, _ in invalidate() }
        .onReceive(NotificationCenter.default.publisher(for: ConnectionLedger.changed)) { _ in
            if ticket == nil && !report.isEmpty { invalidate() }
        }
    }

    private func start(network: Bool) {
        guard ticket == nil else { return }
        report = []
        includeNetwork = network
        finished = nil
        progress = "Tjekker iPhone…"
        ticket = UUID()
    }

    private func stop(_ message: String) {
        ticket = nil
        finished = nil
        progress = message
    }

    private func invalidate() {
        guard ticket != nil || !report.isEmpty else { return }
        stop("Kør tjekket igen for at se den aktuelle status.")
        report = []
    }

    @ViewBuilder private func group(_ state: PhoneDiagnostic.State, _ title: String) -> some View {
        let rows = report.filter { $0.state == state }
        if !rows.isEmpty {
            Section(title) {
                ForEach(rows) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 12) {
                            diagnosticBadge(item)
                            Text(item.title).font(.headline)
                            Spacer()
                            if state == .verified {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Kontrolleret")
                            } else if state == .attention {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Kræver hjælp")
                            }
                        }
                        if state == .attention { FadedDetailText(item.message) }
                        else { DisclosureGroup("Detaljer") { FadedDetailText(item.message) }.font(.subheadline) }
                        repair(item.route)
                            .font(.subheadline).disabled(ticket != nil)
                    }.padding(.vertical, 4)
                }
            }.museRowSurface()
        }
    }

    private func diagnosticBadge(_ item: PhoneDiagnostic) -> some View {
        let icon: String
        let slug: String
        switch item.route {
        case .provider(let service): slug = service.rawValue.lowercased(); icon = "cloud"
        case .direct(let id): slug = id; icon = "link"
        case .apple: slug = ""; icon = item.title == "Kontakter" ? "person.crop.circle" : item.title == "Kalender" ? "calendar" : "checklist"
        case .pc: slug = ""; icon = "desktopcomputer"
        case .web: slug = ""; icon = "globe"
        case .models: slug = ""; icon = "cpu"
        case .storage: slug = ""; icon = "internaldrive"
        case .voices: slug = ""; icon = "waveform"
        case .settings: slug = ""; icon = "gearshape"
        }
        return ComposioLogo(slug: slug, fallback: icon)
    }

    @ViewBuilder private func repair(_ route: PhoneDiagnostic.Route) -> some View {
        switch route {
        case .models: Button { showModels = true } label: { MuseControlLabel(title: "Vælg eller hent model", icon: "cpu") }
        case .storage: Button { showStorage = true } label: { MuseControlLabel(title: "Gennemgå lagerplads", icon: "internaldrive") }
        case .voices: MuseRoute("Vælg eller hent stemme", icon: "mic") { SettingsDownloadedVoices() }
        case .apple: MuseRoute("Åbn Apple og iPhone", icon: "iphone") { AppleConnectionsView(onChooseNote: nil, api: api) }
        case .settings:
            if let url = URL(string: UIApplication.openSettingsURLString) { Link("Åbn iPhone-indstillinger", destination: url) }
        case .web:
            MuseRoute("Vælg websøgning", icon: "globe") {
                ScrollView { PhoneWebSearchSettings().padding(FadedSpacing.edge) }.navigationTitle("Websøgning")
            }
        case .provider(let service):
            MuseRoute("Administrer \(service.rawValue)", icon: "network") { PhoneServiceSetup(service: service, api: api) }
        case .direct(let id):
            MuseRoute("Tjek konto eller forbind igen", icon: "person") { PhoneDirectConnectionsView(serviceID: id) }
        case .pc:
            if let openPairing { Button(action: openPairing) { MuseControlLabel(title: "Åbn PC-login", icon: "desktopcomputer") } }
            else if let api { MuseRoute("Åbn PC-tjenester", icon: "desktopcomputer") { PCServicesView(api: api) } }
            else { FadedDetailText("Vælg PC-login i appen, og scan QR-koden på computeren.") }
        }
    }

    private func run(_ id: UUID) async {
        await Task.yield()
        guard ticket == id, !Task.isCancelled else { return }
        report = Self.localChecks() + PhoneDirectStore.shared.localDiagnostics(now: .now)
        let network = includeNetwork
        if let api, network {
            progress = "Tjekker PC…"
            let result: PhoneDiagnostic
            do {
                let health = try await api.health()
                result = .pc(status: health.status, version: health.api_version)
            } catch {
                result = .init("PC", .attention, "PC’en svarede ikke. Start FadedAI på computeren, og tjek netværk og parring.", .pc)
            }
            guard ticket == id, !Task.isCancelled else { return }
            report.append(result)
        } else if api == nil {
            report.append(.init("PC", .optional, "Der er ingen PC til denne session. iPhone kan bruges alene.", .pc))
        } else {
            report.append(.init("PC", .localOnly, "Vælg alle forbindelser for at teste, om PC’en svarer.", .pc))
        }
        for service in PhoneConnection.allCases {
            guard ticket == id, !Task.isCancelled else { return }
            guard service.hasCredential else {
                report.append(.init(service.rawValue, .optional, "Ingen nøgle gemt. Udbyderen er ikke kontaktet.", .provider(service)))
                continue
            }
            guard network else {
                report.append(.init(service.rawValue, .localOnly, "Nøgle gemt. Udbyderen er ikke kontaktet.", .provider(service)))
                continue
            }
            progress = "Tjekker \(service.rawValue)…"
            let result: PhoneDiagnostic
            do {
                let detail = try await PhoneAPIKey.diagnose(service)
                result = .init(service.rawValue, .verified, detail, .provider(service))
            } catch {
                result = Self.failure(service, error)
            }
            guard ticket == id, !Task.isCancelled else { return }
            report.append(result)
        }
        finished = Date()
        ticket = nil
    }

    private static func failure(_ service: PhoneConnection, _ error: Error) -> PhoneDiagnostic {
        let reason: String
        switch error {
        case is CancellationError: reason = "Forbindelsen blev ændret. Tjek igen."
        case let grok as GrokFailure: reason = grok.message
        case let cloud as DirectCloudError: reason = cloud.localizedDescription
        case APIError.http(401, _), APIError.http(403, _): reason = "Udbyderen afviste adgangen. Tjek nøglen."
        case APIError.http(429, _): reason = "For mange forespørgsler. Vent lidt, og tjek igen."
        case is ComposioCloudError: reason = "Composio kunne ikke bekræfte værktøjslisten. Tjek nøglen og forbindelsen."
        default: return .unavailable(service, error: error)
        }
        return .init(service.rawValue, .attention, reason, .provider(service))
    }

    private static func localChecks() -> [PhoneDiagnostic] {
        let selected = UserDefaults.standard.string(forKey: AppStorageKeys.phoneModel) ?? "apple"
        var rows: [PhoneDiagnostic] = [
            .model(ready: PhoneModels.isReady(selected), available: LocalCompute.headroom / 1_048_576,
                   required: PhoneModels.minimumMemory(for: selected), busy: LocalCompute.isRunning)
        ]
        let free = try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        if let free, free >= 0 {
            let text = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
            rows.append(.init("Lagerplads", free == 0 ? .attention : .verified,
                              "\(text) til rådighed på telefonen. Pladsbehov afhænger af modellen.", .storage))
        } else {
            rows.append(.init("Lagerplads", .attention, "Ledig plads kunne ikke måles.", .storage))
        }
        let voices = DownloadedAgentVoice.playable.count
        rows.append(.init("Dansk oplæsning", voices > 0 ? .verified : .optional,
                          voices > 0 ? "Tilgængelige stemmer på iPhone · \(voices)" : "Ingen lokal dansk stemme er klar.", .voices))
        for kind in [EKEntityType.event, .reminder] {
            let name = kind == .event ? "Kalender" : "Påmindelser"
            switch EKEventStore.authorizationStatus(for: kind) {
            case .fullAccess: rows.append(.init(name, .verified, "iPhone tillader læsning. Ingen poster er åbnet.", .apple))
            case .notDetermined: rows.append(.init(name, .optional, "Adgang er ikke valgt endnu.", .apple))
            case .writeOnly: rows.append(.init(name, .localOnly, "Kun skriveadgang. Giv fuld adgang for at kunne læse.", .settings))
            default: rows.append(.init(name, .attention, "iPhone tillader ikke adgang. Tjek tilladelserne, hvis du vil bruge tjenesten.", .settings))
            }
        }
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized: rows.append(.init("Kontakter", .verified, "Adgang tilladt. Ingen kontakter er åbnet.", .apple))
        case .limited: rows.append(.init("Kontakter", .localOnly, "Adgang til udvalgte kontakter.", .settings))
        case .notDetermined: rows.append(.init("Kontakter", .optional, "Adgang er ikke valgt endnu.", .apple))
        default: rows.append(.init("Kontakter", .attention, "Adgang til kontakter er begrænset af iPhone.", .settings))
        }
        let web = AgentInternetTools.webProvider
        let state: PhoneDiagnostic.State = web == .disabled ? .optional : (AgentInternetTools.phoneWebAvailable ? .localOnly : .attention)
        rows.append(.init("Websøgning", state, "\(web.title). Ingen søgning er sendt.", .web))
        return rows
    }
}

// Adapted from Kilde/SwiftUI/ServiceConnection.swift. Use the existing palette,
// provider-specific management screens and real evidence instead of a key flag.
@MainActor private struct DiagnosticServiceRow: View {
    let slug: String
    let api: LiveAPI?
    @Environment(\.connectionOwner) private var preferredOwner
    @Environment(\.fadedPalette) private var palette
    @ObservedObject private var access = AgentConnectionAccess.shared
    @ObservedObject private var cloud = ComposioCloudAccount.shared
    @ObservedObject private var direct = PhoneDirectStore.shared
    @State private var choosing = false
    @State private var setup = false
    @State private var revokeMail = false
    @State private var mailRevision = 0
    private var owner: UUID { preferredOwner ?? ChatView.mainPreferenceOwnerID }
    private var service: String { AgentConnectionAccess.normalize(slug) }
    private var provider: PhoneConnection? { PhoneConnection.allCases.first { $0.rawValue.lowercased() == slug } }
    private var entry: FadedServiceCatalog? { FadedServiceCatalog.resolve(slug) }
    private var name: String { provider?.rawValue ?? entry?.name ?? ComposioDirectory.name(for: slug) }
    private var profileName: String? {
        if owner == ChatView.mainPreferenceOwnerID { return "FadedAI" }
        guard owner != VillageBot.lumiID else { return nil }
        return VillageBot.list(from: MigratedAppData.shared.villageBots).first { $0.id == owner }?.name
    }

    private var hasMailGrant: Bool {
        guard slug == "gmail", profileName != nil, PhoneAgentToolAccess.allowed("mail_find", owner: owner),
              let id = PhoneServiceAccess.saved(owner, .gmail)?.account else { return false }
        return id.hasPrefix("google-") ? direct.gmailAccounts.contains { $0.id == id } :
            cloud.enabled && cloud.accounts["gmail"]?.contains { $0.id == id && $0.active } == true
    }

    var body: some View {
        let grant = access.grant(owner: owner, service: service)
        let choices = AgentConnectionAccess.options(service)
        let allowed = profileName != nil && AgentConnectionAccess.names[service] != nil &&
            AgentConnectionAccess.canOffer(service, owner: owner)
        let active = allowed && grant.map { choices.contains($0.choice) } == true
        HStack(spacing: 12) {
            Button { setup = true } label: {
                HStack(spacing: 12) {
                    ComposioLogo(slug: slug, size: 35)
                    Text(name).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                }.frame(maxWidth: .infinity, minHeight: 46, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if hasMailGrant {
                Toggle("Gmail-adgang", isOn: Binding(get: { hasMailGrant }, set: { value in
                    if !value { revokeMail = true }
                })).labelsHidden().toggleStyle(.switch).tint(palette.cyan)
                    .id(mailRevision)
                    .confirmationDialog("Fjern Gmail-adgang for \(profileName ?? "AI")?", isPresented: $revokeMail, titleVisibility: .visible) {
                        Button("Fjern adgang", role: .destructive) {
                            PhoneServiceAccess.revoke(owner, .gmail)
                            mailRevision += 1
                        }
                        Button("Annuller", role: .cancel) {}
                    } message: { Text("Du kan give adgang igen ved næste opslag i chatten.") }
            } else if allowed && !choices.isEmpty {
                Toggle(isOn: Binding(get: { active }, set: { enabled in
                    if enabled { choosing = true }
                    else if let grant { access.remove(grant) }
                })) {
                    Text("Læseadgang til \(name) for \(profileName ?? "AI")")
                }.labelsHidden().toggleStyle(.switch).tint(palette.cyan)
            } else if let grant {
                Button("Fjern adgang") { access.remove(grant) }.buttonStyle(.borderless)
            } else {
                Button { setup = true } label: {
                    Text(provider == nil && AgentConnectionAccess.names[service] != nil && choices.isEmpty ? "Forbind" : "Åbn")
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }.buttonStyle(.borderless).accessibilityLabel("Åbn \(name)")
            }
        }
        .confirmationDialog("Giv \(profileName ?? "AI") læseadgang til \(name)?", isPresented: $choosing, titleVisibility: .visible) {
            ForEach(choices) { choice in
                Button("\(choice.label) · \(choice.direct ? "Direkte" : "Composio") · \(choice.account.suffix(6))") {
                    guard profileName != nil else { return }
                    access.select(choice, owner: owner)
                }
            }
            Button("Annuller", role: .cancel) {}
        } message: { Text("Gælder fremtidige opslag på denne konto, indtil du slår kontakten fra. Intet sendes.") }
        .onChange(of: owner) { _, _ in choosing = false; revokeMail = false }
        .sheet(isPresented: $setup, onDismiss: { mailRevision += 1 }) {
            NavigationStack {
                Group {
                    if let provider {
                        PhoneServiceSetup(service: provider, api: api)
                    } else if let route = entry?.route {
                        ConnectionsView.serviceDestination(route, pcAPI: api)
                    } else {
                        ComposioLibraryView(api: api, onUse: nil, focus: slug)
                    }
                }.toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Luk") { setup = false } }
                }
            }.environment(\.connectionOwner, owner)
        }
    }
}

struct ServiceConnection: View {
    let service: PhoneConnection
    let evidence: PhoneConnection.Evidence
    let configured: Bool
    var account: String?
    var busy = false
    @Environment(\.fadedPalette) private var palette

    private var status: (String, String, Color) {
        if busy { return ("Tjekker…", "clock", palette.cyan) }
        switch evidence.state(configured: configured, now: Date()) {
        case .absent: return ("Tilføj", "plus.circle", palette.cyan)
        case .stored: return ("Nøgle gemt", "key", palette.secondary)
        case .checked:
            let used = evidence.used.map { $0 >= (evidence.checked ?? .distantPast) } ?? false
            return (used ? "Svar modtaget" : service.proof, "checkmark.circle.fill", palette.green)
        case .retry: return ("Tjek mislykkedes", "exclamationmark.triangle", palette.warning)
        case .review: return ("Tjek igen", "clock", palette.iris)
        }
    }

    var body: some View {
        let state = status
        HStack(spacing: 12) {
            if let picture = MusePlace.buttonImage(service == .composio ? "link" : "icloud", palette: palette) {
                MuseThumbnail(image: picture, height: 58, radius: 12)
                    .frame(width: 62).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(service.rawValue).font(.headline)
                if let account, !account.isEmpty {
                    Text("•••• \(account)").font(.caption.monospaced()).privacySensitive()
                        .accessibilityLabel("Nøglen ender på \(account)")
                }
                Text(service.purpose).font(.subheadline).foregroundStyle(palette.secondary)
                Label(state.0, systemImage: state.1)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(state.2)
                // Sidste svar pr. forbindelse (13C). Ukendt vises særskilt
                // som tekst — aldrig som 0 eller med grøn farve (13A).
                if configured {
                    if let last = [evidence.checked, evidence.used].compactMap({ $0 }).max() {
                        Text("Sidste svar: \(last.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(palette.secondary)
                    } else {
                        Text("Sidste svar: Ukendt")
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                    if let failed = evidence.failed,
                       failed > ([evidence.checked, evidence.used].compactMap { $0 }.max() ?? .distantPast) {
                        Text("Seneste tjek fejlede: \(failed.formatted(date: .abbreviated, time: .shortened)). Åbn forbindelsen og brug Prøv igen.")
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            if busy { ProgressView().accessibilityLabel("Arbejder") }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

struct RemoveConnectionButton: View {
    let service: PhoneConnection
    let disconnect: () -> Void
    @State private var confirming = false
    var body: some View {
        Button("Fjern \(service.rawValue) fra iPhone", role: .destructive) { confirming = true }
            .confirmationDialog("Fjern \(service.rawValue) fra denne iPhone?",
                                isPresented: $confirming, titleVisibility: .visible) {
                Button("Fjern forbindelse", role: .destructive, action: disconnect)
                Button("Annuller", role: .cancel) {}
            } message: {
                Text(service == .composio
                     ? "Fjerner nøglen, lokal status, AI-adgang via Composio og tilladelsen til betalt søgning. Konti hos Composio, PC, særskilte opfølgninger og gemte svar bevares."
                     : "Nøglen og forbindelsens lokale status fjernes. Kontoen, tilladelser hos udbyderen, PC’en og dine gemte svar bevares. Du kan forbinde igen med en nøgle.")
            }
    }
}

/// Trin i tilknytningen af en konto. Første trin har indeks 0.
struct ConnectionSteps: View {
    let steps: [String]
    let current: Int
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(steps.indices, id: \.self) { index in
                let done = index < current
                let active = index == current
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(active ? palette.iris : palette.inputFill)
                        if done { Image(systemName: "checkmark").foregroundStyle(palette.green) }
                        else { Text((index + 1).formatted()) }
                    }
                    .font(.caption.bold()).foregroundStyle(active ? palette.onIris : palette.text)
                    .frame(width: 32, height: 32)
                    Text(steps[index]).fontWeight(active ? .semibold : .regular)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Trin \(index + 1) af \(steps.count), \(steps[index])")
                .accessibilityValue(done ? "Gennemført" : active ? "Aktuelt trin" : "Kommende trin")
            }
        }
    }
}
