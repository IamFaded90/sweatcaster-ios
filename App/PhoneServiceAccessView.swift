import SwiftUI
import PhoneAgentCore
import EventKit
import Contacts
import LocalAuthentication
import UIKit

/// Management from the user's connections center. An individual computer
/// never gets an owner picker or cross-owner receipt feed.
@MainActor struct PhoneServiceAccessView: View {
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    private let data = MigratedAppData.shared
    @State private var owners: Set<UUID> = []
    /// 19C (Runde B): frivillig biometrisk lås for adgangssiden. Slået
    /// fra som standard; når den er til, skjules listen, indtil Face ID /
    /// Touch ID har låst op, og siden låser igen i baggrunden.
    @AppStorage("privacy.accessView.biometricLock") private var biometricLockEnabled = false
    @State private var biometricUnlocked = false
    @State private var biometricError: String?
    @Environment(\.scenePhase) private var scenePhase

    private var isLocked: Bool { biometricLockEnabled && !biometricUnlocked }

    /// S01 (selvgennemgang, KRITISK): til/fra-knappen må ikke kunne slå
    /// låsen FRA uden biometri — ellers kan enhver med telefonen i hånden
    /// åbne siden ved blot at slå knappen fra. Bindingen autentificerer
    /// derfor ved fravalg: `biometricLockEnabled` sættes først til false,
    /// når unlockWithBiometrics-stien er lykkedes. Fejler eller afbrydes
    /// oplåsningen, bliver værdien stående på true, og knappen viser
    /// fortsat låsen som slået til (tilbage rulning via get-værdien).
    private var biometricLockBinding: Binding<Bool> {
        Binding(get: { biometricLockEnabled }, set: { newValue in
            if newValue {
                biometricLockEnabled = true
            } else {
                disableBiometricLock()
            }
        })
    }

    var body: some View {
        List {
            Section("Lås") {
                Toggle(isOn: biometricLockBinding) {
                    MuseControlLabel(title: "Kræv Face ID eller Touch ID", icon: "lock.shield")
                }
                if isLocked {
                    Text("Siden er låst. Oplås for at se adgang pr. AI.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let biometricError { Text(biometricError).font(.footnote).foregroundStyle(.secondary) }
                    Button("Lås op med Face ID eller Touch ID", systemImage: "faceid") { unlockWithBiometrics() }
                        .frame(minHeight: 44)
                } else if biometricLockEnabled {
                    // QoL 19.3: låsestatus som tekst, ikke kun som ikon/tilstand.
                    Text("Låst op. Siden låser igen, når appen bliver inaktiv.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let biometricError { Text(biometricError).font(.footnote).foregroundStyle(.secondary) }
                }
            }.museRowSurface()
            if !isLocked {
            Section {
                link(ChatView.mainPreferenceOwnerID, "FadedAI", "Almindelig chat")
            } footer: {
                Text("Adgang gælder kun denne AI på iPhone. Ændringer i kalender og påmindelser kræver særskilt godkendelse.")
            }.museRowSurface()
            Section("Mine AI’er") {
                let profiles = VillageBot.list(from: data.villageBots)
                ForEach(profiles.filter { $0.id != VillageBot.lumiID && $0.id != ChatView.mainPreferenceOwnerID }, id: \.id) { bot in
                    link(bot.id, bot.name, "AI · " + bot.id.uuidString.prefix(8))
                }
                let archived = owners.subtracting(profiles.map(\.id)).subtracting([ChatView.mainPreferenceOwnerID, VillageBot.lumiID])
                ForEach(archived.sorted { $0.uuidString < $1.uuidString }, id: \.self) { id in
                    link(id, "Arkiveret AI", "Fjern gemt adgang · " + id.uuidString.prefix(8))
                }
            }.museRowSurface()
            }
        }
        .scrollContentBackground(.hidden)
        .background { FadedBackground() }
        .navigationTitle("Adgang pr. AI")
        .onAppear { owners = PhoneServiceAccess.owners }
        // 19C: genlås, så snart appen ikke er aktiv.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { biometricUnlocked = false; biometricError = nil }
        }
    }

    /// Delt biometri-tjek for oplåsning og for fravalg af låsen (S01).
    /// Returnerer kun true ved en vellykket systemoplåsning; ved fejl
    /// sættes en dansk fejltekst, og kalderen ændrer ingen tilstand.
    private func authenticateWithBiometrics(reason: String) async -> Bool {
        let context = LAContext()
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &authError) else {
            biometricError = "Face ID eller Touch ID er ikke sat op på denne iPhone. Låsen forbliver slået til, indtil biometri er sat op i iPhones Indstillinger."
            return false
        }
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                                      localizedReason: reason)
            if !ok { biometricError = "Oplåsningen blev ikke gennemført." }
            return ok
        } catch {
            biometricError = "Oplåsningen blev afbrudt. Prøv igen."
            return false
        }
    }

    private func unlockWithBiometrics() {
        Task {
            if await authenticateWithBiometrics(reason: "Se adgang og tilladelser pr. AI.") {
                biometricUnlocked = true
                biometricError = nil
            }
        }
    }

    /// S01: låsen kan kun slås fra efter samme vellykkede biometri som
    /// ved oplåsning. Lykkes den ikke, forbliver låsen slået til.
    private func disableBiometricLock() {
        Task {
            if await authenticateWithBiometrics(reason: "Slå Face ID- eller Touch ID-låsen fra for adgangssiden.") {
                biometricLockEnabled = false
                biometricUnlocked = false
                biometricError = nil
            }
        }
    }

    private func link(_ owner: UUID, _ name: String, _ detail: String) -> some View {
        NavigationLink {
            PhoneServiceOwnerView(owner: owner, name: name)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                MuseControlLabel(title: name, icon: owner == ChatView.mainPreferenceOwnerID ? "bubble.left" : "person")
                Text(detail).font(.caption).foregroundStyle(.secondary)
                if agent.records.contains(where: { $0.owner == owner && PhoneServiceAccess.eligible($0) != nil }) {
                    Label("Venter på adgang", systemImage: "key").font(.footnote)
                }
            }
        }
    }
}

@MainActor struct PhoneServiceOwnerView: View {
    let owner: UUID
    let name: String
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @State private var removing: AgentReadService?
    @State private var refreshID = 0
    /// Ekstra friktion (Runde B, område 19): fjern al adgang på én gang.
    @State private var confirmRevokeAll = false

    private var grantedServices: [AgentReadService] {
        AgentReadService.allCases.filter {
            PhoneServiceAccess.saved(owner, $0) != nil || PhoneServiceAccess.hasTemporary(owner, $0)
        }
    }

    private var tasks: [AgentRecord] {
        agent.records.filter { $0.owner == owner && $0.isSharedExcerpt != true }.sorted { $0.updated > $1.updated }
    }

    var body: some View {
        List {
            Section("iPhone-opgaver") {
                MuseRoute("Værktøjer og adgang", icon: "lock.shield") { PhoneToolPermissionsView(owner: owner) }
                MuseRoute("Andre tilsluttede konti", icon: "person.2") {
                    AgentConnectionPermissionsView().environment(\.connectionOwner, owner)
                }
                Text("Giv adgang i opgaven. Dine valg for hvert værktøj og iPhones tilladelser gælder stadig.")
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach(AgentReadService.allCases, id: \.self) { service in
                    serviceRow(service)
                }.id(refreshID)
            }.museRowSurface()
            let waiting = tasks.filter { PhoneServiceAccess.eligible($0) != nil }
            if !waiting.isEmpty {
                Section("Venter på adgang") {
                    ForEach(waiting) { task in
                        NavigationLink(task.goal) { PhoneAgentTaskDetail(id: task.id, owner: owner) }
                    }
                }
            }
            Section("Aktivitet i opgaver") {
                // 19B: historikken skelner mellem TILLADT (en adgang, du
                // har givet — se tjenesterne ovenfor) og UDFØRT (et kald,
                // opgaven faktisk har lavet, med eget udfald herunder).
                Text("Ovenfor ser du, hvad du har tilladt. Her ser du, hvad AI’en har gjort, og om resultatet blev bekræftet.")
                    .font(.footnote).foregroundStyle(.secondary)
                let activity = tasks.filter { !results($0).isEmpty }
                if activity.isEmpty { Text("Ingen registrerede tjenestekald.").foregroundStyle(.secondary) }
                ForEach(activity) { task in
                    NavigationLink {
                        PhoneAgentTaskDetail(id: task.id, owner: owner)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(task.goal).lineLimit(2)
                            Text("Opgave opdateret " + task.updated.formatted()).font(.caption)
                            ForEach(results(task)) { receipt in
                                let title = PhoneAgentTools.specs.first { $0.name == receipt.tool }?.title ?? receipt.tool
                                Label(title + (receipt.verified ? " · udført og bekræftet" : " · udført, ikke bekræftet"),
                                      systemImage: receipt.verified ? "checkmark.circle" : "exclamationmark.circle")
                                    .font(.footnote)
                            }
                            if let account = try? AgentMailEvidence.boundAccount(in: task) {
                                Text("Gmail · …" + account.suffix(6)).font(.caption)
                            }
                        }
                    }
                }
                // 19F: en tilladelse kan tilbagekaldes direkte her fra
                // historikken — man skal ikke først finde tjenesten i
                // listen ovenfor. Samme bekræftelse og samme revoke-sti.
                ForEach(grantedServices, id: \.self) { service in
                    Button("Fjern adgang til \(service.title) herfra", role: .destructive) { removing = service }
                        .frame(minHeight: 44)
                }
                // Ekstra friktion (område 19): al adgang kan fjernes med
                // ét bekræftet tryk i stedet for én tjeneste ad gangen.
                // Samtykket bevares: dialogen nævner præcis, hvad der fjernes.
                if grantedServices.count > 1 {
                    Button("Fjern al adgang for \(name)", role: .destructive) { confirmRevokeAll = true }
                        .frame(minHeight: 44)
                }
                Text("Aktivitet hentes fra de oprindelige opgaver. Åbn en opgave for at se eller slette den.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background { FadedBackground() }
        .navigationTitle(name)
        .onAppear { refreshID += 1 }
        .confirmationDialog("Fjern læseadgang?", isPresented: Binding(get: { removing != nil }, set: {
            if !$0 { removing = nil }
        }), titleVisibility: .visible, presenting: removing) { service in
            Button("Fjern adgang", role: .destructive) {
                PhoneServiceAccess.revoke(owner, service)
                refreshID += 1
            }
            Button("Annuller", role: .cancel) {}
        } message: { service in
            Text("Fjerner gemt og midlertidig adgang til \(service.title) for \(name) i iPhone-opgaver. Igangværende opslag hos denne tjeneste stoppes. Konto, færdige trin, særskilte opfølgninger og iOS-tilladelser bevares. Du kan give adgang igen i næste opgave.")
        }
        .confirmationDialog("Fjern al adgang for \(name)?", isPresented: $confirmRevokeAll, titleVisibility: .visible) {
            Button("Fjern al adgang", role: .destructive) {
                for service in grantedServices { PhoneServiceAccess.revoke(owner, service) }
                refreshID += 1
            }
            Button("Annuller", role: .cancel) {}
        } message: {
            Text("Fjerner gemt og midlertidig adgang til " + grantedServices.map(\.title).joined(separator: ", ")
                + " for \(name). Igangværende opslag stoppes. Konti, færdige trin og iOS-tilladelser bevares.")
        }
    }

    private func results(_ task: AgentRecord) -> [AgentReceipt] {
        task.receipts.filter {
            !task.deletedResults.contains($0.id) && ["Kalender", "Påmindelser", "Kontakter", "Mail", "Web", "Forbindelser"]
                .contains(AgentToolPolicy.group($0.tool) ?? "")
        }
    }

    @ViewBuilder private func serviceRow(_ service: AgentReadService) -> some View {
        let saved = PhoneServiceAccess.saved(owner, service)
        let temporary = PhoneServiceAccess.hasTemporary(owner, service)
        VStack(alignment: .leading, spacing: 4) {
            MuseControlLabel(title: service.title, icon: serviceIcon(service))
            ServiceSystemPermission(service: service)
            if let saved {
                Text("Fast · lokal model" + (saved.account.map { " · …" + String($0.suffix(6)) } ?? ""))
            }
            if temporary { Text("Midlertidig adgang i en opgave") }
            if temporary || saved != nil {
                Button("Fjern adgang", role: .destructive) { removing = service }
                    .buttonStyle(.borderless).frame(minHeight: 44)
            } else {
                Text("Spørg i opgaven").foregroundStyle(.secondary)
            }
        }.font(.subheadline)
    }
    private func serviceIcon(_ service: AgentReadService) -> String {
        switch service {
        case .gmail: "envelope"
        case .calendar: "calendar"
        case .contacts: "person.2"
        case .reminders: "list.bullet.clipboard"
        @unknown default: "lock.shield"
        }
    }
}

@MainActor struct GmailStatusActions: View {
    let owner: UUID
    @State private var setup = false
    @State private var permissions = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { setup = true } label: {
                MuseControlLabel(title: AgentInternetTools.phoneMailAvailable ? "Se Gmail-konti" : "Forbind Gmail", icon: "envelope")
            }
                .sheet(isPresented: $setup) { AgentConnectSheet(toolkit: "gmail") }
            Button { permissions = true } label: {
                MuseControlLabel(title: "Værktøjer og adgang", icon: "lock.shield")
            }
                .sheet(isPresented: $permissions) {
                    NavigationStack {
                        PhoneServiceOwnerView(owner: owner, name: "Denne AI")
                            .toolbar { Button("Luk") { permissions = false } }
                    }
                }
        }.buttonStyle(.bordered)
    }
}

@MainActor struct PhoneServiceRepairLink: View {
    let task: AgentRecord
    var activeTurn = true
    @State private var show = false
    var body: some View {
        if PhoneServiceAccess.waitingForMailbox(task), PhoneServiceAccess.mailboxIssue(task) == .tools {
            Button(PhoneServiceAccess.MailboxIssue.tools.title, systemImage: "slider.horizontal.3") { show = true }
                .buttonStyle(.borderedProminent)
                .frame(minHeight: 44)
                .sheet(isPresented: $show) {
                    NavigationStack {
                        PhoneToolPermissionsView(owner: task.owner)
                            .toolbar { Button("Luk") { show = false } }
                    }
                }
        } else if PhoneServiceAccess.eligible(task) == .gmail {
            GmailReadConsent(task: task, active: activeTurn)
                .id(task.updated)
        } else if let service = PhoneServiceAccess.eligible(task) {
            Button("Giv adgang til " + service.title, systemImage: "key") { show = true }
                .buttonStyle(.borderedProminent)
                .frame(minHeight: 44)
                .sheet(isPresented: $show) {
                    NavigationStack { PhoneServiceRequest(task: task, service: service) }
                }
        }
    }
}

/// Only inspect connection metadata for the active turn. A grant always
/// requires an explicit tap on a named account, even after first sign-in.
@MainActor private struct GmailReadConsent: View {
    let task: AgentRecord
    let active: Bool
    @StateObject private var session = CatalogSession()
    @ObservedObject private var direct = PhoneDirectStore.shared
    @ObservedObject private var connection = ComposioCloudAccount.shared
    @Environment(\.scenePhase) private var phase
    @State private var showOptions = false
    @State private var selected: String?
    @State private var verified: String?
    @State private var checking = false
    @State private var approving = false
    @State private var problem: String?
    @State private var attempt: Task<Void, Never>?

    private var accounts: [PhoneDirectAccount] {
        task.pending?.tool == "parcel_status" ? [] : direct.gmailAccounts
    }

    private var owner: String {
        if task.owner == ChatView.mainPreferenceOwnerID { return "FadedAI" }
        let profile = VillageBot.list(from: MigratedAppData.shared.villageBots).first { $0.id == task.owner }
        return (profile?.name ?? "Arkiveret AI") + " · " + task.owner.uuidString.prefix(8)
    }

    private var choices: [String] {
        var ids = accounts.map(\.id)
        if connection.enabled, let verified { ids.append(verified) }
        return ids
    }

    private var current: String? {
        // A disappearing choice must never turn a one-task grant into access
        // for the remaining account. Re-select explicitly in that case.
        if let selected { return choices.contains(selected) ? selected : nil }
        return choices.count == 1 && !checking ? choices.first : nil
    }

    private func label(_ id: String) -> String {
        if let profile = accounts.first(where: { $0.id == id }) {
            return "Google · " + profile.label
        }
        if let account = connection.accounts["gmail"]?.first(where: { $0.id == id && $0.active }) {
            return "Composio · " + account.label + " · …" + String(id.suffix(6))
        }
        return "Composio · …" + String(id.suffix(6))
    }

    private var disclosure: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(owner + (showOptions ? "" : " · Kun denne opgave")).font(.subheadline.bold())
            Text(task.goal).font(.footnote)
            if AgentMailEvidence.inboxReviewQuery(task.goal) != nil {
                let previews = PhoneAgentToolAccess.allowed("mail_read", owner: task.owner)
                Text(previews ? "Højst 8 mails. Jeg bruger afsender, emne og korte uddrag, når de findes."
                    : "Højst 8 mails. Jeg bruger kun afsender og emne.")
            }
            if let provider = task.cloudProvider {
                Label("Mailresultater deles med \(provider).", systemImage: "icloud")
            } else {
                Label("Modellen kører på iPhone.", systemImage: "iphone")
            }
            Text("Kun læsning. Ingen mails sendes eller ændres.")
        }.font(.footnote)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            disclosure
            if checking { ProgressView("Kontrollerer Gmail-konto …") }
            if approving { ProgressView("Bekræfter adgang …") }
            if let current, active {
                Label(label(current), systemImage: "envelope").font(.subheadline)
                allowButton(current, persistent: false)
            } else if active, !checking, current == nil, !choices.isEmpty {
                Label(selected == nil ? "Vælg hvilken konto jeg må læse." : "Den valgte konto er ændret. Vælg konto igen.",
                      systemImage: "person.crop.circle.badge.questionmark").font(.footnote)
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
            Button { showOptions = true } label: {
                MuseControlLabel(title: accounts.isEmpty && !connection.enabled ? "Forbind Gmail" : "Vælg konto og adgang", icon: "envelope")
            }.buttonStyle(MusePress()).disabled(approving)
        }
        .privacySensitive()
        .sheet(isPresented: $showOptions, onDismiss: cancelAttempt) {
            NavigationStack {
                List {
                    Section("Læs Gmail") {
                        disclosure
                        if let pending = task.pending { Text(pending.input).font(.footnote) }
                    }.museRowSurface()
                    Section {
                        ForEach(choices, id: \.self) { id in
                            Button {
                                selected = id
                                problem = nil
                            } label: {
                                HStack {
                                    MuseControlLabel(title: label(id), icon: "envelope")
                                    Image(systemName: current == id ? "checkmark.circle.fill" : "circle")
                                        .font(.title2).accessibilityHidden(true)
                                }
                            }.buttonStyle(MusePress()).disabled(approving)
                                .accessibilityAddTraits(current == id ? .isSelected : [])
                        }
                        if checking { ProgressView("Kontrollerer Gmail-konto …") }
                        if approving { ProgressView("Bekræfter adgang …") }
                        if let problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
                        if let current {
                            allowButton(current, persistent: false)
                            if task.cloudProvider == nil { allowButton(current, persistent: true) }
                        }
                    } header: {
                        Text("Konto")
                    } footer: {
                        Text("Midlertidig adgang udløber ved afslutning, en ny revision eller genstart. Fjern fast adgang i Forbindelser → Adgang og aktivitet.")
                    }.museRowSurface()
                    Section("Forbindelser") {
                        if task.pending?.tool != "parcel_status" {
                            MuseRoute("Forbind eller skift Google-konto", icon: "envelope") {
                                PhoneDirectConnectionsView(serviceID: "gmail")
                            }
                        }
                        MuseRoute("Forbind eller skift Gmail via Composio", icon: "link") {
                            ScrollView {
                                CatalogAccounts(toolkit: "gmail", title: "Gmail", api: nil, session: session).padding()
                            }
                            .musePageSurface()
                            .navigationTitle("Gmail via Composio")
                            .onDisappear {
                                if showOptions && phase == .active && connection.enabled && !approving {
                                    checkComposio()
                                }
                            }
                        }
                        if connection.enabled {
                            Button { checkComposio() } label: {
                                MuseControlLabel(title: "Tjek Composio-konto igen", icon: "network")
                            }.buttonStyle(MusePress()).disabled(checking)
                        }
                    }.museRowSurface().disabled(approving)
                }.musePageSurface()
                .privacySensitive()
                .navigationTitle("Gmail")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) {
                    Button("Luk") { cancelAttempt(); showOptions = false }
                } }
            }
        }
        .task(id: inspectComposio) {
            if inspectComposio && !approving {
                checkComposio()
            } else if !connection.enabled { verified = nil }
        }
        .onChange(of: connection.generation) { _, _ in
            verified = nil
            cancelAttempt()
            if inspectComposio { checkComposio() }
        }
        .onChange(of: phase) { _, value in if value != .active { cancelAttempt() } }
        .onDisappear(perform: cancelAttempt)
    }

    private var inspectComposio: Bool {
        phase == .active && connection.enabled &&
            (showOptions || (active && (accounts.isEmpty || connection.allows("gmail"))))
    }

    private func allowButton(_ id: String, persistent: Bool) -> some View {
        Button(persistent ? "Tillad fremover på iPhone · fortsæt" : "Læs Gmail og fortsæt",
               systemImage: persistent ? "key" : "envelope.open") { approve(id, persistent: persistent) }
            .buttonStyle(.borderedProminent)
            .frame(minHeight: 44)
            .disabled(approving || checking)
            .accessibilityHint(persistent ? "Giver denne AI fast læseadgang til " + label(id) :
                "Giver denne AI læseadgang til " + label(id) + " i den viste opgave og fortsætter fra det gemte trin.")
    }

    private func cancelAttempt() {
        attempt?.cancel()
        attempt = nil
        checking = false
        approving = false
    }

    private func checkComposio() {
        cancelAttempt()
        checking = true
        verified = nil
        problem = nil
        attempt = Task {
            defer { if !Task.isCancelled { checking = false } }
            do {
                let id = try await composioID()
                try Task.checkCancellation()
                verified = id
            } catch {
                guard !Task.isCancelled else { return }
                if accounts.isEmpty || showOptions {
                    problem = "Kunne ikke bekræfte én aktiv Gmail-konto i Composio. Tjek forbindelsen og den valgte konto."
                }
            }
        }
    }

    private func composioID() async throws -> String {
        let version = connection.generation
        let generation = ConnectionLedger.shared.generation(.composio)
        let client = try await AgentPhoneMailClient.connect()
        try ConnectionLedger.shared.validate(.composio, generation)
        guard connection.enabled, connection.generation == version else { throw AgentPhoneMail.Failure.changed }
        return client.accountID
    }

    private func approve(_ id: String, persistent: Bool) {
        guard !approving, !checking, current == id, phase == .active else { return }
        approving = true
        problem = nil
        attempt = Task {
            defer { if !Task.isCancelled { approving = false } }
            do {
                try PhoneServiceAccess.checkSource(task, account: id)
                if id.hasPrefix("google-") {
                    try await direct.verifyGmail(id)
                } else {
                    guard try await composioID() == id else { throw AgentPhoneMail.Failure.changed }
                }
                try Task.checkCancellation()
                guard phase == .active, current == id else { throw AgentPhoneMail.Failure.changed }
                try PhoneAgentCoordinator.shared.grantAndResume(task, service: .gmail, account: id, persistent: persistent)
                showOptions = false
            } catch let error as PhoneAgentError {
                guard !Task.isCancelled else { return }
                problem = error.localizedDescription
            } catch {
                guard !Task.isCancelled else { return }
                if !id.hasPrefix("google-") { verified = nil }
                problem = "Kunne ikke fortsætte med denne konto. Kontrollér forbindelsen, og vælg den oprindelige konto igen."
            }
        }
    }
}

@MainActor private struct PhoneServiceRequest: View {
    let task: AgentRecord
    let service: AgentReadService
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?

    private var ownerName: String {
        if task.owner == ChatView.mainPreferenceOwnerID { return "FadedAI" }
        let profile = VillageBot.list(from: MigratedAppData.shared.villageBots).first { $0.id == task.owner }
        return (profile?.name ?? "Arkiveret AI") + " · " + task.owner.uuidString.prefix(8)
    }

    var body: some View {
        List {
            Section {
                MuseControlLabel(title: ownerName, icon: "person")
                Text(task.goal)
                if let pending = task.pending {
                    Text(PhoneAgentTools.specs.first { $0.name == pending.tool }?.title ?? pending.tool).font(.subheadline.bold())
                    Text(pending.input).textSelection(.enabled).font(.footnote)
                }
                if let provider = task.cloudProvider {
                    Label("Resultatet indgår i samtalen med \(provider).", systemImage: "icloud")
                } else { Label("Modellen kører på iPhone", systemImage: "iphone") }
            }.museRowSurface()
            // 19A + 19E (Runde B): præcis hvad der kan forlade telefonen,
            // vist FØR der gives samtykke — ikke først bagefter.
            Section("Hvad der kan forlade telefonen") {
                if let provider = task.cloudProvider {
                    Text("Opgavens tekst og de \(service.title)-resultater, der bruges i svaret, indgår i samtalen med \(provider) i skyen.")
                    Text("Selve læsningen sker på iPhone. Der sendes ingen mails, og intet ændres ved en læsning.")
                } else {
                    Text("Intet forlader telefonen ved denne adgang. Modellen kører på iPhone, og \(service.title) læses kun på telefonen.")
                    Text("Der sendes ingen mails, og intet ændres ved en læsning.")
                }
            }.museRowSurface()
            Section("Adgang i iOS") { ServiceSystemPermission(service: service) }.museRowSurface()
            Section {
                Text("Denne AI kan læse \(service.title) via dine tilladte værktøjer. En ændring kræver stadig særskilt godkendelse.")
                if let problem { Text(problem).foregroundStyle(.secondary) }
                Button { allow(false) } label: {
                    MuseControlLabel(title: "Kun denne opgave · fortsæt", icon: "clock")
                }.buttonStyle(MusePress())
                if task.cloudProvider == nil {
                    Button { allow(true) } label: {
                        MuseControlLabel(title: "Tillad fremover på iPhone · fortsæt", icon: "lock.shield")
                    }.buttonStyle(MusePress())
                }
            } header: {
                Text("Læsning i iPhone-opgaver")
            } footer: {
                Text("Midlertidig adgang udløber ved afslutning, en ny revision eller genstart. Fjern fast adgang i Forbindelser → Adgang og aktivitet.")
            }.museRowSurface()
        }
        .scrollContentBackground(.hidden)
        .background { FadedBackground() }
        .navigationTitle(service.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } } }
    }

    private func allow(_ persistent: Bool) {
        do {
            try agent.grantAndResume(task, service: service, account: nil, persistent: persistent)
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}

/// Inspect system status without asking for access or opening any content.
/// The system decision and the individual AI grant are independent.
@MainActor private struct ServiceSystemPermission: View {
    let service: AgentReadService
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var status: StateLabel = .unknown

    enum StateLabel {
        case unknown, ready, limited, writeOnly, denied, restricted
        var title: String {
            switch self {
            case .unknown: "iOS spørger ved første opslag"
            case .ready: "iOS tillader læsning"
            case .limited: "iOS deler kun valgte kontakter"
            case .writeOnly: "iOS tillader kun skrivning. Læsning kræver fuld kalenderadgang."
            case .denied: "iOS blokerer opslag"
            case .restricted: "Adgang er begrænset på denne iPhone"
            }
        }
    }

    var body: some View {
        if service != .gmail {
            VStack(alignment: .leading, spacing: 4) {
                Text(status.title).font(.footnote).foregroundStyle(.secondary)
                if status == .denied || status == .limited || status == .writeOnly,
                   let url = URL(string: UIApplication.openSettingsURLString) {
                    Button("Åbn iPhone-indstillinger") { openURL(url) }
                        .buttonStyle(.borderless).frame(minHeight: 44)
                }
            }
            .onAppear { reload() }
            .onChange(of: phase) { _, value in if value == .active { reload() } }
        }
    }

    private func reload() {
        switch service {
        case .calendar, .reminders:
            switch EKEventStore.authorizationStatus(for: service == .calendar ? .event : .reminder) {
            case .fullAccess: status = .ready
            case .writeOnly: status = .writeOnly
            case .restricted: status = .restricted
            case .denied: status = .denied
            default: status = .unknown
            }
        case .contacts:
            switch CNContactStore.authorizationStatus(for: .contacts) {
            case .authorized: status = .ready
            case .limited: status = .limited
            case .restricted: status = .restricted
            case .denied: status = .denied
            default: status = .unknown
            }
        case .gmail: break
        }
    }
}
