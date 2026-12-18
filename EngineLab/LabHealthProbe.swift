import Foundation
import PhoneAgentCore

// These probes have no dependency on the active bot, account, model, or user
// store. They exercise the same session, SQLite store and tool loop as chat.
@MainActor enum LabHealthProbe {
    private enum Failure: Error { case memory, isolation, calculator, cleanup }

    // Nothing escapes the closure. Its sessions and database handles go out of
    // scope before the directory (including SQLite journals) is removed.
    private static func isolated(_ test: @MainActor (URL) async throws -> Void) async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LabHealth-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let outcome: Result<Void, Error>
        do {
            try Task.checkCancellation()
            try await test(root)
            try Task.checkCancellation()
            outcome = .success(())
        } catch {
            outcome = .failure(error)
        }
        try fm.removeItem(at: root)
        guard !fm.fileExists(atPath: root.path) else { throw Failure.cleanup }
        try outcome.get()
    }

    private static func fixture(_ root: URL) throws -> LabSession {
        let session = try LabSession(root: root)
        try session.update { directory in
            try directory.profile(nil, name: "Prøve", role: "", look: .iris)
            let id = directory.active
            try directory.editBot(id) { bot in
                bot.permissions = LabBotPermissions(web: false, services: false, cloud: false,
                                                    handoff: false, reminders: false)
            }
        }
        return session
    }

    static func memory() async throws {
        try await isolated { root in
            let query = "Papirdragen"
            let first: AgentRecord
            let local: AgentFact
            let shared: AgentFact
            do {
                let session = try fixture(root)
                first = try session.start(query, model: "fixture", source: nil, prior: nil, revising: false)
                var note = AgentFact(id: UUID(), taskID: first.id, text: "Papirdragen har en gul hale.")
                note.scope = .task
                local = note
                shared = AgentFact(id: UUID(), taskID: first.id, text: "Papirdragen hedder Drys.")
                try session.store.remember(local)
                try session.store.remember(shared)
            }
            try Task.checkCancellation()
            let reopened = try LabSession(root: root)
            @MainActor func context(_ task: UUID) throws -> Set<UUID> {
                let notes = try reopened.store.contextMemories(owner: reopened.owner, query: query, taskID: task)
                return Set(notes.map(\.id))
            }
            let stored = try reopened.store.memories(owner: reopened.owner)
            guard reopened.belongs(first), try reopened.records().map(\.id) == [first.id],
                  stored.count == 2, stored.contains(local), stored.contains(shared),
                  try context(first.id) == [local.id, shared.id] else { throw Failure.memory }

            // The bot's own preference can follow it across threads. The
            // task-only note and the original conversation cannot.
            try reopened.update { $0.addThread() }
            guard reopened.owner == first.owner, !reopened.belongs(first),
                  try reopened.records().isEmpty else { throw Failure.isolation }
            let second = try reopened.start(query, model: "fixture", source: nil, prior: nil, revising: false)
            guard try context(second.id) == [shared.id] else { throw Failure.isolation }
            try reopened.update { try $0.profile(nil, name: "Prøve", role: "", look: .iris) }
            let third = try reopened.start(query, model: "fixture", source: nil, prior: nil, revising: false)
            guard reopened.owner != first.owner, !reopened.belongs(first), !reopened.belongs(second),
                  try reopened.records().map(\.id) == [third.id],
                  try reopened.store.memories(owner: reopened.owner).isEmpty,
                  try context(first.id).isEmpty, try context(third.id).isEmpty else { throw Failure.isolation }
        }
    }

    static func tools() async throws {
        try await isolated { root in
            let session = try fixture(root)
            let item = try session.start("Beregn 37 * 13.", model: "fixture", source: nil, prior: nil, revising: false)
            // Only model output is scripted. The registered calculator must
            // actually run and supply the value and fresh receipt for delivery.
            let result = try await session.run(item, model: { _, rules in
                if rules == AgentWorkPlan.rules { return #"{"steps":["calculator"]}"# }
                let saved = try session.store.load(item.id, owner: session.owner)
                if saved.receipts.isEmpty { return #"{"tool":"calculator","input":"37*13"}"# }
                guard let receipt = saved.receipts.first, receipt.tool == "calculator",
                      receipt.verified, !receipt.changesData, Double(receipt.output) == 481 else {
                    throw Failure.calculator
                }
                return #"{"finish":"\#(receipt.output)","evidence":["\#(receipt.id.uuidString)"]}"#
            }, web: false, connection: nil, onChange: { _ in })
            let journal = try session.store.load(item.id, owner: session.owner)
            guard result == journal, journal.state == .completed, journal.pending == nil,
                  journal.calls.count == 1, let call = journal.calls.first, call.tool == "calculator",
                  call.input == "37*13", journal.receipts.count == 1, let receipt = journal.receipts.first,
                  receipt.id == call.id, receipt.tool == call.tool, receipt.verified, !receipt.changesData,
                  Double(receipt.output) == 481, journal.deliveryEvidence == [receipt.id],
                  Double(journal.answer) == 481 else { throw Failure.calculator }
        }
    }
}
