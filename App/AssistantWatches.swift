import CryptoKit
import SwiftUI
import UserNotifications
import PhoneAgentCore

@MainActor final class AssistantWatches: ObservableObject {
    static let shared = AssistantWatches()
    struct Saved: Codable { var watches: [AssistantWatch] = []; var events: [AssistantWatchEvent] = [] }
    @Published private(set) var saved = Saved()
    private var checking = false
    // A snapshot predating a local change must not undo the change, even if
    // the PC reply arrives after the user has left the screen.
    private var mutating = Set<UUID>()
    private var watchRevision: UInt64 = 0
    private func beginMutation(_ id: UUID) throws {
        guard mutating.insert(id).inserted else { throw AssistantJobError.message("Vent på den igangværende ændring.") }
        watchRevision &+= 1
    }
    private func endMutation(_ id: UUID) {
        mutating.remove(id)
        watchRevision &+= 1
    }
    private var notifying = false
    var checkInProgress: Bool { checking }
    private let file = URL.applicationSupportDirectory.appending(path: "FadedAI/Assistant/watches.json")
    private init() {
        if let data = try? Data(contentsOf: file), data.count <= 1_000_000,
           let value = try? JSONDecoder().decode(Saved.self, from: data) { saved = value }
    }
    var hasPending: Bool { saved.watches.contains(where: \.enabled) }
    private func persist() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(saved).write(to: file, options: [.atomic, .completeFileProtection])
    }
    func create(owner: UUID, kind: AssistantWatch.Kind, target: String, onPC: Bool, api: LiveAPI?) async throws -> String {
        guard saved.watches.count < 50 else { throw AssistantJobError.message("Der er plads til 50 overvågninger. Fjern en først.") }
        guard kind != .parcel else { throw APIError.input }
        if !onPC, kind == .website { try PhoneAgentToolAccess.require("web_read", owner: owner) }
        if kind == .website { guard AssistantWatchRequest.url(target) != nil else { throw APIError.input } }
        else { guard UUID(uuidString: target) != nil else { throw APIError.input } }
        if let old = saved.watches.first(where: { $0.owner == owner && $0.kind == kind && $0.target == target && $0.pcTarget == (onPC ? api?.queueTargetID : nil) }) {
            return old.enabled ? "Overvågningen findes allerede." : "Overvågningen er på pause. Genoptag den under Hold øje."
        }
        guard !onPC || api != nil else { throw AssistantJobError.message("Forbind PC’en først, eller vælg kontrol på iPhone.") }
        let watch = AssistantWatch(id: UUID(), owner: owner, kind: kind, target: target, pcTarget: onPC ? api?.queueTargetID : nil)
        // Durable ID before sending. An interrupted PUT can be safely retried with this same ID.
        saved.watches.insert(watch, at: 0)
        do { try persist() } catch { saved.watches.removeAll { $0.id == watch.id }; throw error }
        if onPC, let api {
            try beginMutation(watch.id)
            defer { endMutation(watch.id) }
            do { try await api.putWatch(watch, recovery: true) }
            catch { setNotice(watch.id, "PC-oprettelsen kunne ikke bekræftes. Tryk Kontrollér for at genbruge samme id."); throw error }
        }
        return onPC ? "Overvågning registreret på PC’en. Den kører, mens PC-tjenesten er tændt. Hændelser hentes til telefonen."
            : "Overvågning gemt på iPhone. Kontrol mens appen er åben og når iOS giver baggrundstid; ikke konstant overvågning. Web bruger den valgte søgetjeneste på telefonen."
    }
    func followParcel(owner: UUID, trackingID: String, accountID: String,
                      baseline: AssistantParcelWatch.Observation) throws -> String {
        guard AssistantParcelWatch.trackingID(trackingID) == trackingID, !accountID.isEmpty else { throw APIError.input }
        try PhoneAgentToolAccess.require("parcel_follow", owner: owner)
        if baseline.status.terminal { return "Ingen overvågning nødvendig." }
        if let existing = saved.watches.first(where: { $0.owner == owner && $0.kind == .parcel && $0.target == trackingID
            && $0.parcel?.accountID == accountID }) {
            if existing.signature == "completed" { return "Overvågningen er allerede afsluttet." }
            return existing.enabled ? "Jeg holder allerede øje i FadedAI." : "Opgaven er på pause. Genoptag den under Hold øje."
        }
        guard saved.watches.count < 50 else { throw AssistantJobError.message("Der er plads til 50 overvågninger. Fjern en først.") }
        var watch = AssistantWatch(id: UUID(), owner: owner, kind: .parcel, target: trackingID, pcTarget: nil)
        watch.parcel = .init(accountID: accountID, latest: baseline)
        watch.notice = baseline.status.label
        watch.checked = .now
        watch.nextCheck = .now.addingTimeInterval(900)
        saved.watches.insert(watch, at: 0)
        do { try persist() } catch { saved.watches.removeAll { $0.id == watch.id }; throw error }
        return "Jeg har gemt opfølgningen under Hold øje. FadedAI tjekker, når appen er åben, eller når iOS giver baggrundstid."
    }

    private func setNotice(_ id: UUID, _ message: String) {
        guard let index = saved.watches.firstIndex(where: { $0.id == id }) else { return }
        saved.watches[index].notice = message; try? persist()
    }
    private func checkAccess(_ watch: AssistantWatch) throws {
        guard watch.pcTarget == nil else { return }
        if watch.kind == .website { try PhoneAgentToolAccess.require("web_read", owner: watch.owner) }
        if watch.kind == .parcel { try PhoneAgentToolAccess.require("parcel_follow", owner: watch.owner) }
    }
    func toggle(_ watch: AssistantWatch, api: LiveAPI?) async throws {
        try beginMutation(watch.id)
        defer { endMutation(watch.id) }
        guard let index = saved.watches.firstIndex(where: { $0.id == watch.id }) else { return }
        var next = saved.watches[index]; next.enabled.toggle()
        if next.enabled { try checkAccess(next) }
        if next.pcTarget != nil {
            guard let api, api.queueTargetID == next.pcTarget else { throw AssistantJobError.message("Forbind den PC, hvor overvågningen kører, for at ændre den.") }
            try await api.putWatch(next)
        }
        guard let current = saved.watches.firstIndex(where: { $0.id == watch.id }) else { return }
        let previous = saved
        next.nextCheck = .distantPast
        saved.watches[current] = next
        do { try persist() } catch { saved = previous; throw error }
    }
    func remove(_ watch: AssistantWatch, api: LiveAPI?) async throws {
        try beginMutation(watch.id)
        defer { endMutation(watch.id) }
        if watch.pcTarget != nil {
            guard let api, api.queueTargetID == watch.pcTarget else { throw AssistantJobError.message("Forbind den PC, hvor overvågningen kører, for at slette den.") }
            try await api.removeWatch(watch.id)
        }
        let previous = saved
        saved.watches.removeAll { $0.id == watch.id }
        do { try persist() } catch { saved = previous; throw error }
    }
    func markRead(owner: UUID) {
        for index in saved.events.indices where saved.events[index].owner == owner { saved.events[index].read = true }
        try? persist()
    }
    func check(api: LiveAPI?, force: Bool = false) async {
        guard !checking else { return }
        checking = true; defer { checking = false }
        let revision = watchRevision
        let candidates = saved.watches.filter { $0.enabled && (force || $0.due) }
        var fetchedPC = false
        for watch in candidates {
            if Task.isCancelled { return }
            guard saved.watches.contains(where: { $0.id == watch.id && $0.enabled }) else { continue }
            do {
                try checkAccess(watch)
                if let target = watch.pcTarget {
                    guard revision == watchRevision, mutating.isEmpty else { continue }
                    guard let api, target == api.queueTargetID else {
                        setNotice(watch.id, "PC’en er ikke tilsluttet. Viser sidste kendte status.")
                        continue
                    }
                    if !fetchedPC {
                        var reply = try await api.watchSnapshot()
                        try Task.checkCancellation()
                        guard revision == watchRevision, mutating.isEmpty, target == api.queueTargetID else { continue }
                        // Recover only interrupted creates. Routine checks never PUT a
                        // stale enabled flag for an existing watch, including old bridges.
                        let known = Set(reply.watches.map(\.id))
                        let missing = candidates.filter { $0.pcTarget == target && !known.contains($0.id) }
                        for pending in missing {
                            guard revision == watchRevision, mutating.isEmpty else { break }
                            try await api.putWatch(pending, recovery: true)
                        }
                        if !missing.isEmpty { reply = try await api.watchSnapshot() }
                        try Task.checkCancellation()
                        guard revision == watchRevision, mutating.isEmpty, target == api.queueTargetID else { continue }
                        for event in reply.events where !saved.events.contains(where: { $0.id == event.id }) {
                            if saved.watches.contains(where: { $0.id == event.watch && $0.pcTarget == target && $0.owner == event.owner }) {
                                saved.events.append(event)
                            }
                        }
                        for state in reply.watches {
                            if let index = saved.watches.firstIndex(where: { $0.id == state.id && $0.pcTarget == target }) {
                                saved.watches[index].notice = state.notice
                                saved.watches[index].checked = state.checked
                                saved.watches[index].enabled = state.enabled
                                if state.terminal { saved.watches[index].signature = "completed" }
                            }
                        }
                        fetchedPC = true
                    }
                    if let index = saved.watches.firstIndex(where: { $0.id == watch.id }) { saved.watches[index].nextCheck = .now.addingTimeInterval(watch.kind == .song ? 60 : 900) }
                } else if watch.kind == .website {
                    guard AgentInternetTools.phoneWebAvailable else { throw AssistantJobError.message("Vælg en søgetjeneste under Internet uden PC for at læse siden.") }
                    let result = try await AgentInternetTools.research(query: watch.target, api: nil, phoneOwner: watch.owner)
                    try Task.checkCancellation()
                    guard result.sources.contains(where: { $0.readPage }), !result.context.isEmpty else { throw AssistantJobError.message("Siden kunne ikke læses; tidligere måling er bevaret.") }
                    let text = result.context.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    let signature = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
                    guard let index = saved.watches.firstIndex(where: { $0.id == watch.id && $0.enabled }) else { continue }
                    if saved.watches[index].observe(signature) {
                        saved.events.append(.init(id: UUID(), watch: watch.id, owner: watch.owner, created: .now,
                            message: "Det læsbare uddrag fra " + (AssistantWatchRequest.url(watch.target)?.host ?? "siden") + " er ændret."))
                    }
                } else if watch.kind == .parcel {
                    guard let old = watch.parcel else { continue }
                    let lookup = try await AgentInternetTools.parcelEvidence(trackingID: watch.target, onAccount: old.accountID)
                    try Task.checkCancellation()
                    try checkAccess(watch)
                    guard let index = saved.watches.firstIndex(where: { $0.id == watch.id && $0.enabled }),
                          var state = saved.watches[index].parcel else { continue }
                    let previous = saved
                    saved.watches[index].checked = .now
                    saved.watches[index].nextCheck = .now.addingTimeInterval(900)
                    if let evidence = lookup.observation {
                        let notify = state.merge(evidence)
                        saved.watches[index].parcel = state
                        saved.watches[index].notice = state.latest.status.label
                        if state.latest.status.terminal {
                            saved.watches[index].enabled = false
                            saved.watches[index].signature = "completed"
                        }
                        if notify {
                            saved.events.append(.init(id: UUID(), watch: watch.id, owner: watch.owner, created: .now,
                                message: "En fulgt PostNord-pakke er meldt klar til afhentning. Åbn Hold øje for at se status."))
                        }
                    } else {
                        saved.watches[index].notice = "Ingen ny matchende PostNord-mail. " + state.latest.status.label
                    }
                    do { try persist() } catch { saved = previous; throw error }
                } else {
                    guard let id = UUID(uuidString: watch.target) else { continue }
                    if let job = PhoneSongStudio.shared.songs.first(where: { $0.id == id }),
                       let url = SongLibrary().localURL(SongLibrary.trackID(id)) {
                        try await AssistantMediaCheck.media(at: url, expectedDuration: job.seconds)
                        guard let index = saved.watches.firstIndex(where: { $0.id == watch.id && $0.enabled }) else { continue }
                        if saved.watches[index].signature != "completed" {
                            saved.watches[index].signature = "completed"; saved.watches[index].enabled = false
                            saved.watches[index].checked = .now; saved.watches[index].notice = "Sangen er færdig og kontrolleret."
                            saved.events.append(.init(id: UUID(), watch: watch.id, owner: watch.owner, created: .now,
                                message: "Sangen er klar. Lydspor og længde er kontrolleret."))
                        }
                    } else if let job = AssistantJobs.shared.records.first(where: { $0.id == id }),
                              job.state == .failed || job.state == .stopped,
                              let index = saved.watches.firstIndex(where: { $0.id == watch.id && $0.enabled }) {
                        saved.watches[index].signature = "completed"; saved.watches[index].enabled = false
                        saved.watches[index].checked = .now; saved.watches[index].notice = "Sangjobbet stoppede uden et færdigt resultat."
                        saved.events.append(.init(id: UUID(), watch: watch.id, owner: watch.owner, created: .now,
                            message: "Sangjobbet stoppede uden et færdigt resultat."))
                    }
                }
                saved.events = Array(saved.events.suffix(200))
                try persist()
            } catch {
                if Task.isCancelled { return }
                guard revision == watchRevision, !mutating.contains(watch.id) else { continue }
                setNotice(watch.id, error.localizedDescription)
                if let index = saved.watches.firstIndex(where: { $0.id == watch.id }) {
                    saved.watches[index].nextCheck = .now.addingTimeInterval(900); try? persist()
                }
            }
        }
        // Retry pending delivery even when no watch itself was due or changed.
        await notify()
    }
    func notify() async {
        guard !notifying, !Task.isCancelled else { return }
        notifying = true
        defer { notifying = false }

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional,
              saved.events.contains(where: { !$0.notified }), !Task.isCancelled else { return }
        // Persist the outbox before scheduling anything. A failed enqueue leaves the event pending.
        do { try persist() } catch { AppDiagnostics.record(error); return }

        // If a previous process submitted a request without saving its receipt, avoid submitting
        // a second one when iOS still shows the original in its queue or Notification Center.
        let pending = await center.pendingNotificationRequests()
        let delivered = await center.deliveredNotifications()
        let knownIdentifiers = Set(pending.map(\.identifier) + delivered.map(\.request.identifier))
        for event in saved.events.filter({ !$0.notified }) {
            guard !Task.isCancelled else { return }
            let identifier = "assistant-watch-" + event.id.uuidString
            if !knownIdentifiers.contains(identifier) {
                guard let watch = saved.watches.first(where: { $0.owner == event.owner && $0.id == event.watch }),
                      (try? checkAccess(watch)) != nil else { continue }
                let content = UNMutableNotificationContent()
                content.title = "FadedAI · Hold øje"
                content.body = "Der er en ny hændelse i din agentoversigt."
                content.sound = .default
                let accepted = await AgentNotificationDelivery.deliver(id: identifier, known: knownIdentifiers) {
                    try await center.add(.init(identifier: identifier, content: content, trigger: nil))
                }
                if !accepted { continue }
            }
            guard let index = saved.events.firstIndex(where: { $0.id == event.id }) else { continue }
            saved.events[index].notified = true
            do { try persist() }
            catch {
                saved.events[index].notified = false
                AppDiagnostics.record(error)
                return
            }
        }
    }
}

struct AssistantWatchSnapshot: Decodable {
    struct Status: Decodable { let id: UUID; let notice: String; let checked: Date?; let enabled: Bool; let terminal: Bool }
    let watches: [Status]
    let events: [AssistantWatchEvent]
}
extension LiveAPI {
    func putWatch(_ watch: AssistantWatch, recovery: Bool = false) async throws {
        struct Receipt: Decodable { let saved: Bool }
        let encoded = try JSONEncoder().encode(watch)
        guard var fields = try JSONSerialization.jsonObject(with: encoded) as? [String:Any] else { throw APIError.malformed }
        fields["createOnly"] = recovery
        let result: Receipt = try await moduleJSON("assistant-watches/" + watch.id.uuidString.lowercased(),
            upload: JSONSerialization.data(withJSONObject: fields), timeout: 8)
        guard result.saved else { throw APIError.malformed }
    }
    func removeWatch(_ id: UUID) async throws {
        struct Receipt: Decodable { let removed: Bool }
        let result: Receipt = try await moduleJSON("assistant-watches/" + id.uuidString.lowercased() + "/remove", upload: Data("{}".utf8), timeout: 8)
        guard result.removed else { throw APIError.malformed }
    }
    func watchSnapshot() async throws -> AssistantWatchSnapshot { try await moduleJSON("assistant-watches", timeout: 8) }
}
