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

    public static func permitsHistory(owner: UUID, recordedOwner: UUID?, taskID: UUID?, tasks: [AgentRecord], legacyOwner: UUID) -> Bool {
        if let recordedOwner {
            guard recordedOwner == owner else { return false }
            if let taskID, let task = tasks.first(where: { $0.id == taskID }) { return task.owner == owner }
            return true
        }
        if let taskID { return tasks.first(where: { $0.id == taskID })?.owner == owner }
        return owner == legacyOwner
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
