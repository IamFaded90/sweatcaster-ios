import EventKit
import Foundation
import SwiftUI
import UserNotifications

private struct ArianCaseSummary: Decodable, Identifiable {
    let id: String
    let title: String
    let updated: Double?
}

private struct ArianCaseDetail: Decodable {
    struct Entry: Decodable, Identifiable {
        let id, kind, body, device: String
        let created: Double?
    }
    struct Source: Decodable, Identifiable {
        let id, name, role: String
    }
    struct Report: Decodable {
        struct Offer: Decodable {
            struct Result: Decodable {
                let criterion, status, quote: String
            }
            let sourceId, name: String
            let rows: [Result]
        }
        let outdated: Bool
        let offers: [Offer]
    }
    let entries: [Entry]
    let sources: [Source]
    let criteria: [String]
    let report: Report?
}

@MainActor struct ArianSharedCases: View {
    let api: LiveAPI
    @State private var cases: [ArianCaseSummary] = []
    @State private var message = ""
    @State private var loading = false
    @AppStorage("arianCaseNotifications") private var notifications = false

    var body: some View {
        List {
            Section {
                Button(notifications ? "Slå beskeder om nye svar fra" : "Få besked om nye svar fra Arian") {
                    Task {
                        if notifications { notifications = false }
                        else {
                            do {
                                notifications = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                                if !notifications { message = "Tillad notifikationer i iPhones indstillinger for at få beskeder." }
                            } catch { message = "Kunne ikke aktivere notifikationer." }
                        }
                    }
                }
                Label("Svar hentes, når appen er åben og har PC-forbindelse. Ingen ekstern push-tjeneste.", systemImage: "desktopcomputer")
                    .font(.caption).foregroundStyle(.secondary)
            }.museRowSurface()
            if loading { ProgressView("Henter sager fra PC…") }
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
            ForEach(cases) { item in
                NavigationLink { ArianSharedCaseDetail(api: api, item: item) } label: {
                    Label(item.title, systemImage: "folder").frame(minHeight: 44)
                }.museRowSurface()
            }
        }.musePageSurface()
        .navigationTitle("Arians sager")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        struct Page: Decodable { let cases: [ArianCaseSummary] }
        loading = true
        defer { loading = false }
        do {
            let result: Page = try await api.moduleJSON("arian-cases")
            cases = result.cases
            message = cases.isEmpty ? "Åbn en sag i Windows-appen og vælg Vis sagen på min parrede iPhone." : ""
        } catch {
            cases = []
            message = (error as? APIError)?.title ?? "Kunne ikke hente sager. Kontrollér forbindelsen til din PC."
        }
    }
}

@MainActor private enum ArianCaseNotices {
    static func check(_ api: LiveAPI) async throws {
        struct Page: Decodable { let cases: [ArianCaseSummary] }
        let key = "arianCaseCursors." + api.queueTargetID
        let page: Page = try await api.moduleJSON("arian-cases")
        var cursors = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        for item in page.cases.prefix(30) {
            try Task.checkCancellation()
            guard let updated = item.updated else { continue }
            if let previous = cursors[item.id], updated > previous {
                let detail: ArianCaseDetail = try await api.moduleJSON("arian-cases/" + item.id)
                let events = detail.entries.filter {
                    ($0.created ?? 0) > previous && $0.device == "PC" && $0.body.hasPrefix("Der er kommet en ny mail i din opfølgning.")
                }
                if let event = events.last {
                    let content = UNMutableNotificationContent()
                    content.title = "Arian har nyt i din sag"
                    content.body = "Et nyt svar og gennemgangen er klar under Arians sager fra PC."
                    content.sound = .default
                    try await UNUserNotificationCenter.current().add(.init(identifier: "arian-case-" + event.id, content: content, trigger: nil))
                }
            }
            cursors[item.id] = updated
            UserDefaults.standard.set(cursors, forKey: key)
        }
    }
}

struct ArianCaseDelivery: ViewModifier {
    let api: LiveAPI?
    @Environment(\.scenePhase) private var phase
    @AppStorage("arianCaseNotifications") private var enabled = false
    func body(content: Content) -> some View {
        content.task(id: enabled && phase == .active ? api?.queueTargetID : nil) {
            guard enabled, phase == .active, let api else { return }
            while !Task.isCancelled {
                do { try await ArianCaseNotices.check(api) } catch { if Task.isCancelled { return } }
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
    }
}

@MainActor private struct ArianSharedCaseDetail: View {
    let api: LiveAPI
    let item: ArianCaseSummary
    @State private var detail: ArianCaseDetail?
    @State private var message = ""
    @State private var text = ""
    @State private var kind = "note"
    @State private var pendingKey = UUID()
    @State private var busy = false
    private var path: String { "arian-cases/" + item.id }
    private let kinds = ["note": "Note", "decision": "Beslutning", "task": "Næste skridt", "done": "Meldt udført", "draft": "Udkast"]
    private let roles = ["source": "Bilag", "offer": "Tilbud", "requirements": "Krav"]

    var body: some View {
        List {
            if busy { ProgressView() }
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
            if let detail {
                Section("Dokumenter og mails") {
                    ForEach(detail.sources) { source in
                        NavigationLink { ArianCaseDocument(api: api, path: path + "/sources/" + source.id) } label: {
                            VStack(alignment: .leading) {
                                Text(source.name)
                                Text(roles[source.role] ?? source.role).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if !detail.criteria.isEmpty {
                    Section("Krav") { ForEach(detail.criteria, id: \.self) { Text($0) } }
                }
                if let report = detail.report {
                    Section("Sammenligning") {
                        if report.outdated { Text("Krav eller bilag er ændret. Opdatér sammenligningen på PC’en.") }
                        ForEach(report.offers, id: \.sourceId) { offer in
                            DisclosureGroup(offer.name) {
                                ForEach(offer.rows, id: \.criterion) { row in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(row.criterion).font(.headline)
                                        Text(["supports": "Understøttet", "gap": "Mulig afvigelse", "review": "Se tekststed",
                                              "unconfirmed": "Ikke belyst"][row.status] ?? row.status)
                                        if !row.quote.isEmpty { Text(row.quote).foregroundStyle(.secondary).textSelection(.enabled) }
                                    }
                                }
                            }
                        }
                    }
                }
                Section("Noter og beslutninger") {
                    ForEach(detail.entries.reversed()) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Text((kinds[entry.kind] ?? entry.kind) + " · " + entry.device).font(.caption)
                            Text(entry.body).textSelection(.enabled)
                        }
                    }
                }
                Section("Fortsæt på iPhone") {
                    Picker("Type", selection: $kind) {
                        ForEach(["note", "decision", "task", "done", "draft"], id: \.self) { Text(kinds[$0] ?? $0).tag($0) }
                    }
                    TextField("Hvad skal sagen huske?", text: $text, axis: .vertical)
                    Button("Gem i sagen") { Task { await save() } }
                        .disabled(busy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.count > 4000)
                }
                .disabled(busy)
            }
        }.musePageSurface()
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: text) { _, _ in pendingKey = UUID() }
        .onChange(of: kind) { _, _ in pendingKey = UUID() }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { detail = try await api.moduleJSON(path); message = "" }
        catch { detail = nil; message = (error as? APIError)?.title ?? "Sagen kunne ikke hentes fra PC’en." }
    }

    private func save() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let data = try JSONEncoder().encode(["kind": kind, "text": text, "requestId": pendingKey.uuidString])
            detail = try await api.moduleJSON(path + "/notes", upload: data)
            text = ""
            message = "Gemt i sagen på PC’en."
        } catch { message = (error as? APIError)?.title ?? "Kunne ikke bekræfte, at notatet blev gemt." }
    }
}

@MainActor private struct ArianCaseDocument: View {
    let api: LiveAPI
    let path: String
    @State private var title = "Dokument"
    @State private var text = ""
    @State private var loading = true

    var body: some View {
        ScrollView {
            if loading { ProgressView() }
            else { Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
        }
        .musePageSurface()
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .task {
            struct Document: Decodable { let name, text: String }
            do {
                let document: Document = try await api.moduleJSON(path)
                title = document.name
                text = document.text
            } catch { text = (error as? APIError)?.title ?? "Kunne ikke læse dokumentet fra PC’en." }
            loading = false
        }
    }
}

struct PhoneAgendaItem: Decodable, Identifiable {
    let id: UUID
    let kind: String
    let title: String
    let start: String?
    let end: String?
    let location: String
    let allowOverlap: Bool

    enum Action: Equatable {
        case reminder(Date?)
        case event(Date, Date)
    }

    var action: Action? {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.count <= 120, location.count <= 240 else { return nil }
        let iso = ISO8601DateFormatter()
        let from = start.flatMap { iso.date(from: $0) }
        let to = end.flatMap { iso.date(from: $0) }
        switch kind {
        case "reminder" where end == nil && location.isEmpty && (start == nil || from != nil):
            return .reminder(from)
        case "event":
            guard let from, let to, from < to else { return nil }
            return .event(from, to)
        default: return nil
        }
    }
}

enum PhoneAgendaReceipt: String, Codable {
    case matched, writeOnly, interrupted, unverified, permission, missingCalendar, expired, conflict
}

struct PhoneAgendaRecord: Codable, Equatable {
    let id: UUID
    let receipt: PhoneAgendaReceipt
}

@MainActor
enum PhoneAgendaTransfer {
    static func complete(_ item: PhoneAgendaItem, claim: () async throws -> Bool,
                         save: () async -> PhoneAgendaReceipt,
                         persist: (PhoneAgendaRecord) -> Void,
                         acknowledge: (PhoneAgendaRecord) async throws -> Void) async throws {
        let first = try await claim()
        // A crash between an EventKit write and its receipt is ambiguous, especially with write-only access.
        let result: PhoneAgendaReceipt
        if first { result = await save() } else { result = .interrupted }
        let record = PhoneAgendaRecord(id: item.id, receipt: result)
        persist(record)
        try await acknowledge(record)
    }
}

private struct PhoneAgendaReceiver: Decodable { let enabled: Bool }
private struct PhoneAgendaPage: Decodable { let items: [PhoneAgendaItem] }

private extension LiveAPI {
    func agendaRequest<T: Decodable>(_ path: String, device: String,
                                     _ extra: [String: String] = [:]) async throws -> T {
        var fields = extra
        fields["device"] = device
        let body = try JSONEncoder().encode(fields)
        return try await moduleJSON("phone-agenda/" + path, upload: body, timeout: 10, maximumBytes: 150_000)
    }
}

@MainActor
private final class PhoneAgendaInbox {
    static let shared = PhoneAgendaInbox()
    private var working = false
    private let defaults = UserDefaults.standard

    var device: String {
        if let saved = defaults.string(forKey: AppStorageKeys.phoneAgendaDevice),
           let id = UUID(uuidString: saved) { return id.uuidString.lowercased() }
        let id = UUID().uuidString.lowercased()
        defaults.set(id, forKey: AppStorageKeys.phoneAgendaDevice)
        return id
    }

    func check(_ api: LiveAPI) async throws {
        struct Next: Decodable { let enabled: Bool; let item: PhoneAgendaItem? }
        struct Claim: Decodable { let first: Bool }
        struct Acknowledgement: Decodable { let received: Bool }

        guard !working, defaults.string(forKey: AppStorageKeys.phoneAgendaTarget) == api.phoneAgendaPairID else { return }
        working = true
        defer { working = false }
        let receiptKey = AppStorageKeys.phoneAgendaReceipt + api.phoneAgendaPairID
        let receiver = device
        func acknowledge(_ record: PhoneAgendaRecord) async throws {
            let ack: Acknowledgement = try await api.agendaRequest("\(record.id.uuidString)/finish", device: receiver,
                                                                    ["receipt": record.receipt.rawValue])
            guard ack.received else { throw APIError.malformed }
            defaults.removeObject(forKey: receiptKey)
        }
        if let previous = defaults.data(forKey: receiptKey) {
            let receipt = try JSONDecoder().decode(PhoneAgendaRecord.self, from: previous)
            do { try await acknowledge(receipt) }
            catch APIError.http(let status, _) where status == 404 || status == 409 {
                // A restored PC database may have lost the claim. Confirm the current queue before discarding a receipt.
                let next: Next = try await api.agendaRequest("next", device: receiver)
                if next.item?.id == receipt.id {
                    let _: Claim = try await api.agendaRequest("\(receipt.id.uuidString)/begin", device: receiver)
                    try await acknowledge(receipt)
                } else {
                    defaults.removeObject(forKey: receiptKey)
                }
            }
        }
        // Drain more than one queued item on opening the app, while giving a large queue a natural pause.
        for _ in 0..<8 {
            try Task.checkCancellation()
            let next: Next = try await api.agendaRequest("next", device: receiver)
            guard defaults.string(forKey: AppStorageKeys.phoneAgendaTarget) == api.phoneAgendaPairID else { return }
            guard next.enabled else {
                defaults.removeObject(forKey: AppStorageKeys.phoneAgendaTarget)
                return
            }
            guard let item = next.item else { return }
            try Task.checkCancellation()
            try await PhoneAgendaTransfer.complete(item, claim: {
                let claim: Claim = try await api.agendaRequest("\(item.id.uuidString)/begin", device: receiver)
                return claim.first
            }, save: {
                await self.save(item)
            }, persist: { record in
                if let data = try? JSONEncoder().encode(record) { self.defaults.set(data, forKey: receiptKey) }
            }, acknowledge: acknowledge)
        }
    }

    private func save(_ item: PhoneAgendaItem) async -> PhoneAgendaReceipt {
        guard let action = item.action else { return .unverified }
        let store = EKEventStore()
        do {
            let verification: PhoneActionVerification
            switch action {
            case .reminder(let due):
                verification = try await PhoneActions.saveReminder(title: item.title, due: due, jobID: item.id, store: store)
            case let .event(from, to):
                let checkTime = !item.allowOverlap && EKEventStore.authorizationStatus(for: .event) == .fullAccess
                verification = try await PhoneActions.saveEvent(title: item.title, start: from, end: to, location: item.location,
                                                                 jobID: item.id, store: store, requiresAvailableTime: checkTime)
            }
            switch verification {
            case .matched: return .matched
            case .writeOnly: return .writeOnly
            case .different, .unavailable: return .unverified
            }
        } catch let failure as PhoneActions.Failure {
            switch failure {
            case .calendarConflict: return .conflict
            case .calendarPermission, .calendarReadPermission, .reminderPermission: return .permission
            case .calendarMissing, .reminderList, .destinationChanged: return .missingCalendar
            case .expired: return .expired
            case .unsupportedAlarm, .alarmPermission: return .unverified
            }
        } catch { return .unverified }
    }
}

struct PhoneAgendaDelivery: ViewModifier {
    let api: LiveAPI?
    @Environment(\.scenePhase) private var phase
    @AppStorage(AppStorageKeys.phoneAgendaTarget) private var target = ""

    func body(content: Content) -> some View {
        let active = phase == .active && !target.isEmpty && target == api?.phoneAgendaPairID
        content.task(id: active ? api?.queueTargetID : nil) {
            guard active, let api else { return }
            while !Task.isCancelled {
                var seconds = 12
                do { try await PhoneAgendaInbox.shared.check(api) }
                catch { seconds = 45 }
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            }
        }
    }
}

struct PhoneAgendaSetup: View {
    let api: LiveAPI?
    @AppStorage(AppStorageKeys.phoneAgendaTarget) private var target = ""
    @Environment(\.scenePhase) private var phase
    @State private var busy = false
    @State private var replace = false
    @State private var message: String?
    @State private var conflicts: [PhoneAgendaItem] = []
    @State private var selection: PhoneAgendaItem?

    var body: some View {
        let active = !target.isEmpty && api?.phoneAgendaPairID == target
        Section {
            if let api {
                NavigationLink { ArianSharedCases(api: api) } label: {
                    HStack(spacing: 12) {
                        if let art = MuseTool.office.artwork {
                            art.resizable().scaledToFill().frame(width: 68, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 12)).accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Arians sager fra PC").font(.headline)
                            Label(active ? "Denne iPhone er valgt" : "Denne iPhone er ikke valgt",
                                  systemImage: active ? "checkmark.iphone" : "iphone")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 4)
                }
            }
            Button {
                Task { await bind(active ? "disable" : "enable") }
            } label: {
                Label(active ? "Stop modtagelse fra denne PC" : "Modtag fra denne PC",
                      systemImage: active ? "checkmark.iphone" : "iphone.gen3")
            }
            .disabled(api == nil || busy)
            if let message { Text(message).foregroundStyle(.secondary) }
            if active {
                ForEach(conflicts) { item in
                    if case let .event(from, _) = item.action {
                        Button { selection = item } label: {
                            VStack(alignment: .leading) {
                                Label(item.title, systemImage: "calendar.badge.exclamationmark")
                                Text(from.formatted(date: .abbreviated, time: .shortened) + " · Overlap i kalenderen")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(busy)
                    }
                }
            }
        } header: {
            Text("Fra Arian på PC")
        } footer: {
            Text(api == nil ? "Forbind til din PC for at vælge denne iPhone som modtager."
                 : "Godkend på PC’en. Aftaler og påmindelser gemmes på iPhone, når FadedAI er åben og har forbindelse til PC’en.")
        }
        .confirmationDialog("Brug denne iPhone som modtager?", isPresented: $replace) {
            Button("Skift til denne iPhone") { Task { await bind("replace") } }
        } message: { Text("En anden iPhone modtager allerede fra denne PC.") }
        .alert("Gem trods overlap?", isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } }),
               presenting: selection) { item in
            Button("Gem begge aftaler") { Task { await accept(item) } }
            Button("Annuller", role: .cancel) {}
        } message: { item in
            Text("Tilføj “\(item.title)” i samme tidsrum som den eksisterende aftale.")
        }
        .task(id: active && phase == .active ? api?.queueTargetID : nil) {
            guard active, phase == .active, let api else { conflicts = []; return }
            while !Task.isCancelled {
                do { try await refresh(api); try await Task.sleep(for: .seconds(15)) }
                catch {
                    if Task.isCancelled { return }
                    do { try await Task.sleep(for: .seconds(45)) } catch { return }
                }
            }
        }
    }

    @MainActor private func bind(_ action: String) async {
        guard let api, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let binding: PhoneAgendaReceiver = try await api.agendaRequest("receiver", device: PhoneAgendaInbox.shared.device,
                                                                            ["action": action])
            target = binding.enabled ? api.phoneAgendaPairID : ""
            message = binding.enabled ? "Denne iPhone er klar til at modtage." : "Modtagelse er slået fra."
        } catch APIError.http(409, _) {
            if action == "enable" { replace = true }
            else { message = "PC’en har valgt en anden modtager." }
        } catch APIError.http(404, _) {
            message = "Opdatér FadedAI på PC’en for at modtage aftaler og påmindelser."
        } catch {
            message = "Kunne ikke kontakte PC’en. Kontrollér forbindelsen, og prøv igen."
        }
    }

    @MainActor private func refresh(_ api: LiveAPI) async throws {
        let result: PhoneAgendaPage = try await api.agendaRequest("conflicts", device: PhoneAgendaInbox.shared.device)
        try Task.checkCancellation()
        conflicts = result.items
    }

    @MainActor private func accept(_ item: PhoneAgendaItem) async {
        guard let api, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let _: PhoneAgendaReceiver = try await api.agendaRequest("\(item.id.uuidString)/accept-overlap",
                                                                      device: PhoneAgendaInbox.shared.device)
            conflicts.removeAll { $0.id == item.id }
            message = "Overlap godkendt. iPhone behandler aftalen."
            try await PhoneAgendaInbox.shared.check(api)
        } catch { message = "Kunne ikke bekræfte overførslen. Kontrollér forbindelsen til din PC." }
    }
}
