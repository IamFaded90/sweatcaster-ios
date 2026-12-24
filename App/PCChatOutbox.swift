import Foundation

@MainActor struct PCChatOutbox {
    struct TaskOrigin: Codable, Equatable, Sendable {
        let taskID: UUID
        let owner: UUID
        let revision: Int
    }

    struct Entry: Codable, Identifiable, Equatable, Sendable {
        enum State: String, Codable, Sendable { case waiting, attempted, review, completed, blocked, removed }

        let id: UUID
        let address: String
        let targetID: String?
        fileprivate(set) var prompt: String
        fileprivate(set) var message: String
        let sessionID: UUID
        let modelID: String?
        let createdAt: Date
        fileprivate(set) var state: State
        fileprivate(set) var reply: String?
        fileprivate(set) var replyModelID: String?
        fileprivate(set) var attempts: Int?
        fileprivate(set) var retryRequestID: UUID?
        var taskOrigin: TaskOrigin? = nil
        // Local history metadata only. Older queue files have no owner field.
        fileprivate(set) var agentOwnerID: UUID? = nil

        func chatTurn(reply: String = "", notice: String?) -> ChatTurn {
            ChatTurn(id: id, prompt: prompt, reply: reply, notice: notice, source: "PC", createdAt: createdAt,
                     replyModelID: replyModelID, agentOwnerID: agentOwnerID)
        }

        var needsReview: Bool { state == .attempted || state == .review }

        func request() throws -> V2ChatRequest {
            try V2ChatRequest(message: message, sessionID: sessionID.uuidString, modelID: modelID, requestID: retryRequestID ?? id)
        }
    }

    enum Failure: Error { case invalidTarget, full, invalidStorage, invalidTask, alreadyHandedOff }

    static let didChange = Notification.Name("FadedAI.pcChatOutboxDidChange")
    private static let maximumBytes = 3_000_000
    private static var draining = Set<String>()
    private static var inFlight = Set<UUID>()
    private let file: URL
    private let defaults: UserDefaults

    init(file: URL = URL.applicationSupportDirectory.appending(path: "PCChatOutbox/queue.json"),
         defaults: UserDefaults = .standard) {
        self.file = file
        self.defaults = defaults
    }

    // The background worker reads the same selection as the visible outbox.
    // An empty/invalid value suspends ordinary chat until an owner is chosen.
    var activeChatOwner: UUID? {
        guard let value = defaults.string(forKey: AppStorageKeys.chatOutboxOwner) else { return ChatView.mainPreferenceOwnerID }
        return UUID(uuidString: value)
    }

    func selectChatOwner(_ owner: UUID?) {
        guard owner != activeChatOwner else { return }
        defaults.set(owner?.uuidString ?? "", forKey: AppStorageKeys.chatOutboxOwner)
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    func permitsDelivery(_ item: Entry, requestedOwner: UUID? = nil) -> Bool {
        // Explicit task handoffs are a separate queue. The chat action can
        // never start them. Automatic delivery still rechecks their grant.
        if item.taskOrigin != nil { return requestedOwner == nil }
        guard let owner = activeChatOwner, requestedOwner == nil || owner == requestedOwner else { return false }
        return (item.agentOwnerID ?? ChatView.mainPreferenceOwnerID) == owner
    }

    // Background reconnects may only deliver explicitly authorized handoffs.
    // User-triggered retries are scoped to exactly the selected chat message.
    static func canDispatch(id: UUID, handoff: Bool, requestedOwner: UUID?, retryID: UUID?) -> Bool {
        if handoff { return requestedOwner == nil && retryID == nil }
        return requestedOwner != nil && (retryID == nil || retryID == id)
    }

    func waitingEntries(for address: String, targetID: String, requestedOwner: UUID? = nil) throws -> [Entry] {
        try read().filter {
            $0.address == address && $0.state == .waiting && $0.targetID == targetID
                && permitsDelivery($0, requestedOwner: requestedOwner)
        }
    }

    static func confirmedOffline(_ error: APIError?) -> Bool {
        switch error {
        case .offline, .localNetwork: true
        case .transport(let code):
            [URLError.Code.notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .timedOut]
                .contains { $0.rawValue == code }
        default: false
        }
    }

    func entries(for address: String) throws -> [Entry] {
        try read().filter { $0.address == address && $0.taskOrigin == nil && permitsDelivery($0) }
    }

    func handoffs(taskID: UUID, owner: UUID) throws -> [Entry] {
        try read().filter { $0.taskOrigin?.taskID == taskID && $0.taskOrigin?.owner == owner }
    }

    static func pairedPC() -> LiveAPI? {
        guard !PCChatBackgroundDelivery.isSuspended,
              let address = UserDefaults.standard.string(forKey: Pairing.addressKey),
              let server = try? Server(address), let key = try? Pairing.load(server.address) else { return nil }
        return try? LiveAPI(server: server, token: key)
    }

    func pendingCount(for address: String, targetID: String? = nil, handoffsOnly: Bool = false) -> Int {
        (try? read().filter {
            (!handoffsOnly || $0.taskOrigin != nil) && $0.address == address && $0.state == .waiting && (targetID == nil || $0.targetID == targetID) && permitsDelivery($0)
        }.count) ?? 0
    }

    func reviewCount(for address: String, targetID: String? = nil) -> Int {
        (try? entries(for: address).filter {
            !Self.isDelivering($0.id) && ($0.needsReview || (targetID != nil && $0.targetID != targetID))
        }.count) ?? 0
    }

    static func isDelivering(_ id: UUID) -> Bool { inFlight.contains(id) }

    @discardableResult
    func enqueue(address: String, targetID: String, prompt: String, message: String, sessionID: UUID, modelID: String?,
                 owner: UUID? = nil) throws -> Entry {
        guard !targetID.isEmpty, let server = try? Server(address), server.address == address else { throw Failure.invalidTarget }
        guard let selected = activeChatOwner, owner == nil || owner == selected else { throw Failure.invalidTask }
        let entry = Entry(id: UUID(), address: address, targetID: targetID, prompt: prompt, message: message, sessionID: sessionID,
                          modelID: modelID, createdAt: .now, state: .waiting, reply: nil, agentOwnerID: selected)
        return try append(entry)
    }

    func enqueueHandoff(_ origin: TaskOrigin, address: String, targetID: String, text: String) throws -> Entry {
        guard origin.owner != VillageBot.lumiID, origin.revision >= 0 else { throw Failure.invalidTask }
        guard !targetID.isEmpty, let server = try? Server(address), server.address == address else { throw Failure.invalidTarget }
        let message = try V2ChatRequest(message: text).message
        return try append(Entry(id: UUID(), address: address, targetID: targetID, prompt: message, message: message,
                                sessionID: UUID(), modelID: nil, createdAt: .now, state: .waiting, reply: nil, taskOrigin: origin))
    }

    private func append(_ entry: Entry) throws -> Entry {
        _ = try entry.request()
        var stored = try read()
        if let origin = entry.taskOrigin, stored.contains(where: { $0.taskOrigin == origin }) { throw Failure.alreadyHandedOff }
        guard stored.filter({ $0.state != .removed }).count < 32 else { throw Failure.full }
        stored.append(entry)
        try write(stored)
        return entry
    }

    func claim(_ id: UUID, for address: String, targetID: String) throws -> Entry? {
        var stored = try read()
        guard let index = stored.firstIndex(where: {
            $0.id == id && $0.address == address && $0.targetID == targetID && $0.state == .waiting && permitsDelivery($0)
        }) else { return nil }
        stored[index].state = .attempted
        stored[index].attempts = min(2, max(0, stored[index].attempts ?? 0)) + 1
        try write(stored)
        return stored[index]
    }

    @discardableResult
    func retry(_ id: UUID, for address: String, targetID: String) throws -> Bool {
        var stored = try read()
        guard !Self.isDelivering(id), let index = stored.firstIndex(where: {
            $0.id == id && $0.address == address && $0.targetID == targetID && $0.taskOrigin == nil && $0.needsReview && permitsDelivery($0)
        }) else { return false }
        stored[index].state = .waiting
        stored[index].attempts = 0
        stored[index].retryRequestID = UUID()
        try write(stored)
        return true
    }

    private func fail(_ id: UUID, for address: String, targetID: String,
                      canRetry: Bool, restoreAttempt: Bool, blocked: Bool) throws {
        var stored = try read()
        guard let index = stored.firstIndex(where: {
            $0.id == id && $0.address == address && $0.targetID == targetID && $0.state == .attempted
        }) else { return }
        if restoreAttempt { stored[index].attempts = max(0, (stored[index].attempts ?? 1) - 1) }
        if blocked { stored[index].state = .blocked }
        else { stored[index].state = canRetry && (stored[index].attempts ?? 1) < 3 ? .waiting : .review }
        try write(stored)
    }

    func complete(_ id: UUID, for address: String, targetID: String, reply: String, replyModelID: String? = nil) throws {
        var stored = try read()
        guard let index = stored.firstIndex(where: {
            $0.id == id && $0.address == address && $0.targetID == targetID && $0.state == .attempted
        }) else { return }
        stored[index].state = .completed
        stored[index].reply = reply
        stored[index].replyModelID = replyModelID
        try write(stored)
    }

    func remove(_ ids: Set<UUID>, for address: String) throws {
        var stored = try read()
        let previous = stored.count
        stored.removeAll {
            $0.address == address && $0.taskOrigin == nil && ids.contains($0.id) && !Self.isDelivering($0.id) && permitsDelivery($0)
        }
        if stored.count != previous { try write(stored) }
    }

    func removeHandoff(_ id: UUID, origin: TaskOrigin) throws {
        var stored = try read()
        guard !Self.isDelivering(id), let index = stored.firstIndex(where: { $0.id == id && $0.taskOrigin == origin }) else { return }
        // Keep the approval marker to stop a second send, even after the visible result is removed.
        stored[index].state = .removed
        stored[index].prompt = ""
        stored[index].message = ""
        stored[index].reply = nil
        stored[index].replyModelID = nil
        try write(stored)
    }

    func removeHandoffs(taskID: UUID, owner: UUID) throws {
        var stored = try read()
        let previous = stored.count
        stored.removeAll { $0.taskOrigin?.taskID == taskID && $0.taskOrigin?.owner == owner && !Self.isDelivering($0.id) }
        if stored.count != previous { try write(stored) }
    }

    func deliverReady(using api: LiveAPI, requestedOwner: UUID? = nil, retryID: UUID? = nil) async {
        let address = api.server.address
        guard Self.draining.insert(address).inserted else { return }
        defer { Self.draining.remove(address) }
        do {
            let waiting = try waitingEntries(for: address, targetID: api.queueTargetID, requestedOwner: requestedOwner).filter {
                Self.canDispatch(id: $0.id, handoff: $0.taskOrigin != nil, requestedOwner: requestedOwner, retryID: retryID)
            }
            guard !waiting.isEmpty else { return }
            // Establish V2 support before consuming an attempt. GET has no job side effects.
            _ = try await api.v2Models()
            for item in waiting {
                try Task.checkCancellation()
                guard permitsDelivery(item, requestedOwner: requestedOwner) else { continue }
                try await deliver(item, using: api)
            }
        } catch {
            AppDiagnostics.record(error)
            // Stop this drain. A subsequent pass may retry only requests known not to have connected.
        }
    }

    private func deliver(_ item: Entry, using api: LiveAPI) async throws {
        let request = try item.request()
        Self.inFlight.insert(item.id)
        defer {
            Self.inFlight.remove(item.id)
            NotificationCenter.default.post(name: Self.didChange, object: nil)
        }
        guard try claim(item.id, for: api.server.address, targetID: api.queueTargetID) != nil else { return }
        let answer = Answer()
        do {
            try Task.checkCancellation()
            try await api.v2Chat(request, willPost: {
                try await self.willPost(item, api: api, answer: answer)
            }) { event in
                await answer.record(event, modelID: api.reportedReplyModelID(for: event))
            }
            try complete(item.id, for: api.server.address, targetID: api.queueTargetID,
                         reply: api.redactChat(answer.text, complete: true), replyModelID: answer.modelID)
        } catch {
            let blocked: Bool
            switch error {
            case Failure.invalidTask, Failure.invalidTarget: blocked = true
            default: blocked = false
            }
            let deferred = !answer.startedPOST && Self.deferredBeforePOST(error)
            let canRetry = !answer.sawEvent && (deferred || Self.failedToConnect(error)
                || (!answer.startedPOST && Self.confirmedOffline(error as? APIError)))
            try fail(item.id, for: api.server.address, targetID: api.queueTargetID,
                     canRetry: canRetry, restoreAttempt: deferred, blocked: blocked)
            if !blocked { throw error }
        }
    }

    private func willPost(_ item: Entry, api: LiveAPI, answer: Answer) throws {
        // A switch during the network preflight must not consume an attempt.
        guard permitsDelivery(item) else { throw CancellationError() }
        if let origin = item.taskOrigin {
            guard PhoneAgentCoordinator.shared.canHandOff(origin) else { throw Failure.invalidTask }
            guard let active = Self.pairedPC(), active.queueTargetID == api.queueTargetID,
                  item.targetID == active.queueTargetID, item.address == active.server.address else { throw Failure.invalidTarget }
        }
        answer.markPosting()
    }

    private static func deferredBeforePOST(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if case .http(503, _)? = error as? APIError { return true }
        return false
    }

    private static func failedToConnect(_ error: Error) -> Bool {
        let code: Int
        if case .transport(let value)? = error as? APIError { code = value }
        else if let failure = error as? URLError { code = failure.code.rawValue }
        else { return false }
        // A timeout or lost connection can happen after the server accepted the POST.
        return [URLError.Code.cannotConnectToHost, .cannotFindHost, .notConnectedToInternet, .dnsLookupFailed]
            .contains { $0.rawValue == code }
    }

    private func read() throws -> [Entry] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        _ = try checkedFolder()
        let data = try LocalFileStore.readBytes(from: file, maximumBytes: Self.maximumBytes)
        guard !data.isEmpty else { throw Failure.invalidStorage }
        let stored = try JSONDecoder().decode([Entry].self, from: data)
        guard stored.filter({ $0.state != .removed }).count <= 32,
              Set(stored.map(\.id)).count == stored.count else { throw Failure.invalidStorage }
        return stored
    }

    private func write(_ stored: [Entry]) throws {
        let data = try JSONEncoder().encode(stored)
        guard data.count <= Self.maximumBytes else { throw Failure.full }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var folder = try checkedFolder()
        var properties = URLResourceValues()
        properties.isExcludedFromBackup = true
        try folder.setResourceValues(properties)
        try LocalFileStore.writeBytes(data, to: file, within: folder)
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    private func checkedFolder() throws -> URL {
        let folder = file.deletingLastPathComponent()
        let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw Failure.invalidStorage }
        return folder
    }

    @MainActor private final class Answer {
        private var output = ""
        private var remaining = 12_000
        private var truncated = false
        private(set) var modelID: String?
        private(set) var sawEvent = false
        private(set) var startedPOST = false

        func markPosting() { startedPOST = true }

        var text: String { output + (truncated ? "\n\nSvaret er forkortet i udbakken." : "") }

        func record(_ event: V2ChatEvent, modelID: String?) {
            sawEvent = true
            if let modelID { self.modelID = modelID }
            guard event.type == .text else { return }
            let delta = event.content
            let part = delta.unicodeScalars.prefix(remaining)
            output += String(part)
            remaining -= part.count
            truncated = truncated || part.count < delta.unicodeScalars.count
        }
    }
}
