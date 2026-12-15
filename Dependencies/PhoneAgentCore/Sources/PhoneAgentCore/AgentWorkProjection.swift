import Foundation

/// Read-only projection of durable tasks. Never attributes ownership by name or position.
public enum AgentWorkProjection {
    /// Old transcripts carry identities on turns. Ambiguity must be resolved by the user.
    public static func sessionOwner(saved: UUID?, turns: [(owner: UUID?, task: UUID?)], tasks: [AgentRecord], main: UUID) -> UUID? {
        if let saved { return saved }
        var owners = Set<UUID>()
        for turn in turns {
            let taskOwner = turn.task.flatMap { id in tasks.first(where: { $0.id == id })?.owner }
            if let explicit = turn.owner {
                if let taskOwner, taskOwner != explicit { return nil }
                owners.insert(explicit)
            } else if let taskOwner { owners.insert(taskOwner) }
            else if turn.task != nil { return nil }
            else { owners.insert(main) }
            if owners.count > 1 { return nil }
        }
        return owners.first ?? main
    }

    /// One short-lived lookup for the current rendering or send. Store only
    /// ownership metadata, never message text, tool outputs or credentials.
    public struct HistoryIndex {
        private var byID: [UUID: (owner: UUID, provider: String?)] = [:]
        private var conflicts = Set<UUID>()
        public init(_ tasks: [AgentRecord]) {
            for task in tasks {
                if let previous = byID[task.id],
                   previous.owner != task.owner || previous.provider != task.cloudProvider {
                    conflicts.insert(task.id)
                } else { byID[task.id] = (task.owner, task.cloudProvider) }
            }
        }

        public func permitsHistory(owner: UUID, recordedOwner: UUID?, taskID: UUID?, legacyOwner: UUID) -> Bool {
            if let taskID, conflicts.contains(taskID) { return false }
            return AgentWorkProjection.admits(owner: owner, recordedOwner: recordedOwner, linked: taskID != nil,
                                              taskOwner: taskID.flatMap { byID[$0]?.owner }, legacyOwner: legacyOwner)
        }

        public func permitsTaskContext(_ taskID: UUID?, owner: UUID, destination: String?) -> Bool {
            guard let taskID else { return true }
            guard !conflicts.contains(taskID), let record = byID[taskID], record.owner == owner else { return false }
            return destination == nil || record.provider == destination
        }
    }

    private static func admits(owner: UUID, recordedOwner: UUID?, linked: Bool, taskOwner: UUID?, legacyOwner: UUID) -> Bool {
        if let recordedOwner { return recordedOwner == owner && (taskOwner == nil || taskOwner == owner) }
        return linked ? taskOwner == owner : owner == legacyOwner
    }

    public static func permitsHistory(owner: UUID, recordedOwner: UUID?, taskID: UUID?, tasks: [AgentRecord], legacyOwner: UUID) -> Bool {
        admits(owner: owner, recordedOwner: recordedOwner, linked: taskID != nil,
               taskOwner: taskID.flatMap { id in tasks.first { $0.id == id }?.owner }, legacyOwner: legacyOwner)
    }

    public static func availableOwner(_ selected: UUID?, main: UUID, profileIDs: [UUID]) -> UUID? {
        guard let selected, selected == main || profileIDs.contains(selected) else { return nil }
        return selected
    }
    public static func latest(owner: UUID, tasks: [AgentRecord]) -> AgentRecord? {
        ordered(tasks.filter { $0.owner == owner }).first
    }

    /// A registered task can supply conversation context locally or to its original connected provider.
    public static func permitsTaskContext(_ taskID: UUID?, owner: UUID, destination: String?, tasks: [AgentRecord]) -> Bool {
        guard let taskID else { return true }
        guard let record = tasks.first(where: { $0.id == taskID && $0.owner == owner }) else { return false }
        return destination == nil || record.cloudProvider == destination
    }
    public struct Activity: Identifiable, Equatable, Sendable {
        public let owner: UUID
        public let taskID: UUID
        public let running: Int
        public let waitingForInput: Int
        public let queued: Int
        public let paused: Int

        public var id: UUID { owner }
    }

    /// The SelectedSessions activity projection is fed by saved task snapshots.
    /// The first display is just current state, with no synthetic "new" activity.
    public static func activity(owners: Set<UUID>, tasks: [AgentRecord]) -> [Activity] {
        let latest = Dictionary(tasks.filter { owners.contains($0.owner) }.map { ($0.id, $0) },
                                uniquingKeysWith: { first, second in
            let a = first.revision ?? 0, b = second.revision ?? 0
            return a == b ? (first.updated >= second.updated ? first : second) : (a > b ? first : second)
        })
        let active = ordered(latest.values.filter { $0.state != .completed })
        let grouped = Dictionary(grouping: active, by: \.owner)
        var emitted = Set<UUID>()
        return active.compactMap { first in
            guard emitted.insert(first.owner).inserted, let records = grouped[first.owner] else { return nil }
            let counts = Dictionary(grouping: records, by: \.state).mapValues(\.count)
            return Activity(owner: first.owner, taskID: first.id,
                            running: counts[.running, default: 0],
                            waitingForInput: counts[.awaitingApproval, default: 0] + counts[.needsHelp, default: 0],
                            queued: counts[.queued, default: 0], paused: counts[.paused, default: 0])
        }
    }

    public static func ordered(_ tasks: [AgentRecord]) -> [AgentRecord] {
        func priority(_ state: AgentRecord.State) -> Int {
            switch state { case .running: 0; case .awaitingApproval: 1; case .needsHelp: 2; case .queued: 3; case .paused: 4; case .completed: 5 }
        }
        return tasks.sorted {
            if priority($0.state) != priority($1.state) { return priority($0.state) < priority($1.state) }
            if $0.updated != $1.updated { return $0.updated > $1.updated }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}
