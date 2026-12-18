#if canImport(UIKit)
import SwiftUI

/// A snapshot for display. Do not retain tokens or put connection labels in reports.
struct LabAccountDisplay: Identifiable {
    let id: UUID
    let label: String
    let mode: String
    let purpose: String
    let dynamic: Bool
    let count: Int

    init(_ row:LabServiceAccount) {
        id = row.id
        label = row.display
        mode = row.mode.rawValue
        dynamic = row.dynamic
        count = row.tools.count
        purpose = row.dynamic ? "\(row.tools.count) registrerede værktøjer" : row.description
    }
}

@MainActor struct LabConnectionAssistant: View {
    @ObservedObject var chat: LabChat
    let request: LabChat.AccessRequest
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var accounts: [LabAccountDisplay] = []
    @State private var checks: [UUID:String] = [:]
    @State private var checking: UUID?
    @State private var job: Task<Void,Never>?
    @State private var message: String?
    @State private var locked = false
    @State private var managing = false
    @State private var picker: LabAccountDisplay?
    @State private var gaveAccess = false
    private var allowed: Bool { chat.bot.access.services && chat.matches(request) }
    private var canGrant: Bool {
        allowed && !request.statusOnly && chat.revise == nil && chat.attachment == nil && !chat.web
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(chat.bot.name,systemImage:"person.crop.circle").font(.headline)
                    if !chat.bot.access.services {
                        Text("Forbindelser er slået fra for denne bot. Slå dem til for at se konti og vælge et opslag.")
                        Button("Slå forbindelser til for denne bot") { enable() }
                    } else if request.statusOnly {
                        Text("Her kan du kontrollere login og værktøjer. Der læses intet indhold, og der gives ingen adgang til din besked.")
                    } else if let grant = chat.connection {
                        Label(grant.label + " · valgt til næste besked",systemImage:"checkmark.circle")
                        Button("Fjern valget") { chat.connection = nil }
                    } else {
                        Text(canGrant ? "Vælg en forbindelse til én besked. Først når du sender beskeden, kan botten slå noget op." :
                            "Du kan kontrollere adgang her. Start en ny besked uden web, bilag eller rettelse for at vælge et opslag.")
                    }
                    if let message { Text(message).foregroundStyle(.orange) }
                }
                if allowed {
                    if locked {
                        Section { Button("Prøv at læse nøgleringen igen") { refresh() } }
                    } else if accounts.isEmpty {
                        Section {
                            ContentUnavailableView(request.gmail ? "Ingen Gmail-konto" : "Ingen gemte konti",systemImage:"link",
                              description:Text("Tilføj en forbindelse til denne bot. Andre bots har deres egen adgang."))
                        }
                    } else {
                        Section {
                            ForEach(accounts) { row in account(row) }
                        } header: {
                            Text(request.gmail ? "Gmail hos denne bot" : "Gemt hos denne bot")
                        } footer: {
                            Text("Kontrollér kontakter den valgte tjeneste. Det bekræfter konto eller værktøjsliste. Adgang til indhold afprøves først ved selve opslaget.")
                        }
                    }
                }
                Section {
                    Button("Tilføj eller administrér",systemImage:"link.badge.plus") { managing = true }
                        .disabled(job != nil)
                }
            }
            .navigationTitle("Botforbindelser")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Luk") { dismiss() } } }
        }
        .onAppear { refresh() }
        .onDisappear { cancel() }
        .onChange(of:phase) { _,state in
            if state != .active { cancel(); checks = [:] }
            else if !managing && picker == nil { refresh() }
        }
        .onChange(of:chat.bot.selected) { _,_ in cancel(); dismiss() }
        .sheet(isPresented:$managing,onDismiss:returned) {
            LabConnections(owner:request.owner,servicesAllowed:allowed,allowGrant:false) { _ in }
        }
        .sheet(item:$picker,onDismiss:returned) { row in
            LabCatalogPicker(owner:request.owner,goal:request.draft,generate:chat.current == nil ? nil : chat.proposeTool,
                             filter:row.id,allowCloud:chat.cloudLabel != nil && chat.bot.access.cloud) { value in
                gaveAccess = row.id == value.id && chat.attach(value,to:request)
                if !gaveAccess { message = "Kontoen eller beskeden er ændret. Vælg igen." }
            }
        }
    }

    private func enable() {
        guard chat.matches(request), !chat.bot.access.services else { return }
        if chat.navigate({ directory in
            try directory.editBot(request.owner) { bot in
                var access = bot.access
                access.services = true
                bot.permissions = access
            }
        }) { refresh() }
    }

    private func returned() {
        if gaveAccess { dismiss() } else { refresh() }
    }

    private func refresh() {
        cancel()
        if locked { message = nil }
        checks = [:]
        accounts = []
        locked = false
        guard allowed else { return }
        do {
            accounts = try LabServices.accounts(request.owner)
                .filter { !request.gmail || ($0.service == .gmail && !$0.dynamic) }
                .map(LabAccountDisplay.init)
        } catch { locked = true; message = "Kunne ikke læse forbindelserne i nøgleringen." }
    }

    private func account(_ row:LabAccountDisplay) -> some View {
        VStack(alignment:.leading,spacing:9) {
            Label(row.label,systemImage:row.dynamic ? "wrench.and.screwdriver" : "person.crop.circle")
                .font(.headline).privacySensitive()
            Text(row.mode + " · " + row.purpose).font(.footnote).foregroundStyle(.secondary)
            Text(checks[row.id] ?? "Gemt · ikke kontrolleret nu").font(.subheadline)
            ViewThatFits(in:.horizontal) {
                HStack { actions(row) }
                VStack(alignment:.leading) { actions(row) }
            }.buttonStyle(.bordered)
        }.padding(.vertical,6)
    }

    @ViewBuilder private func actions(_ row:LabAccountDisplay) -> some View {
        if checking == row.id {
            Button("Stop kontrol",systemImage:"stop.fill") { cancel() }
        } else {
            Button("Kontrollér",systemImage:"arrow.clockwise") { check(row) }.disabled(job != nil)
            if canGrant && (chat.connection == nil ||
                (row.dynamic && chat.connection?.hasDynamicReads == true && (chat.connection?.count ?? 3) < 3)) {
                Button(row.dynamic ? "Vælg værktøj" : "Brug én gang") {
                    if row.dynamic { picker = row }
                    else if let live = try? LabServices.current(request.owner,row.id),
                            chat.attach(LabServiceGrant(owner:request.owner,row:live),to:request) { dismiss() }
                    else { refresh(); message = "Kontoen eller beskeden er ændret. Vælg igen." }
                }.disabled(job != nil || (row.dynamic && row.count == 0))
            }
        }
    }

    private func cancel() {
        job?.cancel()
        job = nil
        checking = nil
    }

    private func check(_ row:LabAccountDisplay) {
        guard allowed, job == nil, phase == .active else { return }
        checks[row.id] = nil
        checking = row.id
        job = Task { @MainActor in
            defer { if !Task.isCancelled { checking = nil; job = nil } }
            do {
                let status = try await LabIdentityProbe.run(owner:request.owner,id:row.id)
                guard !Task.isCancelled, allowed else { return }
                let live = try LabServices.current(request.owner,row.id)
                if let index = accounts.firstIndex(where:{ $0.id == row.id }) {
                    accounts[index] = LabAccountDisplay(live)
                }
                checks[row.id] = status
            } catch {
                guard !Task.isCancelled, allowed else { return }
                checks[row.id] = "Kunne ikke bekræfte adgang. Tjek net og login."
            }
        }
    }
}

@MainActor enum LabIdentityProbe {
    static func run(owner:UUID,id:UUID) async throws -> String {
        try Task.checkCancellation()
        let span = LabMetrics.shared.begin(.connection)
        do {
            let value = try await LabServices.checkIdentity(owner:owner,id:id)
            try Task.checkCancellation()
            LabMetrics.shared.end(span,.ok)
            return value
        } catch {
            LabMetrics.shared.end(span,Task.isCancelled ? .cancelled : .failed)
            throw error
        }
    }
}
#endif
