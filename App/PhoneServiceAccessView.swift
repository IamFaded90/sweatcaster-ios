import SwiftUI
import PhoneAgentCore
import EventKit
import Contacts
import UIKit

/// Management from the user's connections center. An individual computer
/// never gets an owner picker or cross-owner receipt feed.
@MainActor struct PhoneServiceAccessView: View {
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    private let data = MigratedAppData.shared
    @State private var owners: Set<UUID> = []

    var body: some View {
        List {
            Section {
                link(ChatView.mainPreferenceOwnerID, "FadedAI", "Almindelig chat")
            } footer: {
                Text("Adgang gælder den valgte AIs iPhone-opgaver. Du godkender stadig ændringer i kalenderen og dine påmindelser særskilt.")
            }
            Section("Mine AI’er") {
                let profiles = VillageBot.list(from: data.villageBots)
                ForEach(profiles.filter { $0.id != VillageBot.lumiID && $0.id != ChatView.mainPreferenceOwnerID }, id: \.id) { bot in
                    link(bot.id, bot.name, "AI · " + bot.id.uuidString.prefix(8))
                }
                let archived = owners.subtracting(profiles.map(\.id)).subtracting([ChatView.mainPreferenceOwnerID, VillageBot.lumiID])
                ForEach(archived.sorted { $0.uuidString < $1.uuidString }, id: \.self) { id in
                    link(id, "Arkiveret AI", "Fjern gemt adgang · " + id.uuidString.prefix(8))
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background { FadedBackground() }
        .navigationTitle("Adgang pr. AI")
        .onAppear { owners = PhoneServiceAccess.owners }
    }

    private func link(_ owner: UUID, _ name: String, _ detail: String) -> some View {
        NavigationLink {
            PhoneServiceOwnerView(owner: owner, name: name)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.headline)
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

    private var tasks: [AgentRecord] {
        agent.records.filter { $0.owner == owner && $0.isSharedExcerpt != true }.sorted { $0.updated > $1.updated }
    }

    var body: some View {
        List {
            Section("iPhone-opgaver") {
                NavigationLink("Værktøjer og adgang") { PhoneToolPermissionsView(owner: owner) }
                Text("Vælg en tjeneste i den opgave, hvor du skal bruge den. Telefonens egne tilladelser og dine valg for hvert værktøj gælder stadig.")
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach(AgentReadService.allCases, id: \.self) { service in
                    serviceRow(service)
                }.id(refreshID)
            }
            let waiting = tasks.filter { PhoneServiceAccess.eligible($0) != nil }
            if !waiting.isEmpty {
                Section("Venter på adgang") {
                    ForEach(waiting) { task in
                        NavigationLink(task.goal) { PhoneAgentTaskDetail(id: task.id, owner: owner) }
                    }
                }
            }
            Section("Aktivitet i opgaver") {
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
                                Label(title + (receipt.verified ? " · bekræftet" : " · ubekræftet"),
                                      systemImage: receipt.verified ? "checkmark.circle" : "exclamationmark.circle")
                                    .font(.footnote)
                            }
                            if let account = try? AgentMailEvidence.boundAccount(in: task) {
                                Text("Gmail · …" + account.suffix(6)).font(.caption)
                            }
                        }
                    }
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
    }

    private func results(_ task: AgentRecord) -> [AgentReceipt] {
        task.receipts.filter {
            !task.deletedResults.contains($0.id) && ["Kalender", "Påmindelser", "Kontakter", "Mail", "Web"]
                .contains(AgentToolPolicy.group($0.tool) ?? "")
        }
    }

    @ViewBuilder private func serviceRow(_ service: AgentReadService) -> some View {
        let saved = PhoneServiceAccess.saved(owner, service)
        let temporary = PhoneServiceAccess.hasTemporary(owner, service)
        VStack(alignment: .leading, spacing: 4) {
            Text(service.title).font(.headline)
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
}

@MainActor struct PhoneServiceRepairLink: View {
    let task: AgentRecord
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
        } else if let service = PhoneServiceAccess.eligible(task) {
            let setup = service == .gmail && !AgentInternetTools.phoneAvailable
            Button(setup ? PhoneServiceAccess.MailboxIssue.connection.title : "Giv adgang til " + service.title, systemImage: "key") { show = true }
                .buttonStyle(.borderedProminent)
                .frame(minHeight: 44)
                .sheet(isPresented: $show) {
                    NavigationStack { PhoneServiceRequest(task: task, service: service) }
                }
        }
    }
}

@MainActor private struct PhoneServiceRequest: View {
    let task: AgentRecord
    let service: AgentReadService
    @ObservedObject private var agent = PhoneAgentCoordinator.shared
    @ObservedObject private var connection = ComposioCloudAccount.shared
    @Environment(\.dismiss) private var dismiss
    @State private var account: String?
    @State private var checking = false
    @State private var problem: String?

    private var ready: Bool { service != .gmail || (connection.enabled && account != nil) }
    private var ownerName: String {
        if task.owner == ChatView.mainPreferenceOwnerID { return "FadedAI" }
        let profile = VillageBot.list(from: MigratedAppData.shared.villageBots).first { $0.id == task.owner }
        return (profile?.name ?? "Arkiveret AI") + " · " + task.owner.uuidString.prefix(8)
    }

    var body: some View {
        List {
            Section {
                Text(ownerName).font(.headline)
                Text(task.goal)
                if let pending = task.pending {
                    Text(PhoneAgentTools.specs.first { $0.name == pending.tool }?.title ?? pending.tool).font(.subheadline.bold())
                    Text(pending.input).textSelection(.enabled).font(.footnote)
                }
                if let provider = task.cloudProvider {
                    Label("Resultatet indgår i samtalen med \(provider).", systemImage: "icloud")
                } else { Label("Modellen kører på iPhone", systemImage: "iphone") }
            }
            if service != .gmail {
                Section("Adgang i iOS") { ServiceSystemPermission(service: service) }
            }
            if service == .gmail {
                Section("Gmail via Composio") {
                    if !connection.enabled {
                        Text("Åbn »Brug Composio-nøgle«, indtast din nøgle her, og tryk på »Forbind«. Tilslut Gmail i Composio, og kontrollér derefter kontoen her.")
                        ComposioCloudSetup(api: nil)
                    }
                    Text("Kontoen kontrolleres uden at læse beskeder. Kun én aktiv Gmail-forbindelse kan bruges.")
                    Button(checking ? "Kontrollerer …" : "Kontrollér konto", action: checkAccount)
                        .disabled(checking || !connection.enabled)
                    if let account { Label("Konto · …" + account.suffix(6), systemImage: "checkmark.circle") }
                    if connection.enabled {
                        NavigationLink("Administrer Composio") {
                            ScrollView { ComposioCloudSetup(api: nil).padding() }
                                .navigationTitle("Composio").onAppear { account = nil }
                        }.disabled(checking)
                    }
                }
            }
            Section {
                Text("Denne AI kan læse \(service.title) via dine tilladte værktøjer. En ændring kræver stadig særskilt godkendelse.")
                if let problem { Text(problem).foregroundStyle(.secondary) }
                Button("Kun denne opgave · fortsæt") { allow(false) }
                    .disabled(!ready || checking)
                if task.cloudProvider == nil {
                    Button("Tillad fremover på iPhone · fortsæt") { allow(true) }
                        .disabled(!ready || checking)
                }
            } header: {
                Text("Læsning i iPhone-opgaver")
            } footer: {
                Text("Midlertidig adgang udløber ved afslutning, en ny revision eller genstart. Fjern fast adgang i Forbindelser → Adgang og aktivitet.")
            }
        }
        .scrollContentBackground(.hidden)
        .background { FadedBackground() }
        .navigationTitle(service.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuller") { dismiss() } } }
    }

    private func checkAccount() {
        checking = true; problem = nil; account = nil
        Task {
            defer { checking = false }
            do {
                let client = try await AgentPhoneMailClient.connect()
                try PhoneServiceAccess.checkSource(task, account: client.accountID)
                account = client.accountID
            } catch { problem = error.localizedDescription }
        }
    }

    private func allow(_ persistent: Bool) {
        do {
            guard let store = agent.store, let current = try? store.load(task.id, owner: task.owner),
                  current == task, PhoneServiceAccess.eligible(current) == service,
                  agent.queuedMessages[task.id] == nil else {
                throw PhoneAgentError.invalid("Opgaven er ændret. Åbn det aktuelle trin igen.")
            }
            try PhoneServiceAccess.grant(current, service: service, account: account, persistent: persistent)
            dismiss()
            agent.resume(current.id)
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
