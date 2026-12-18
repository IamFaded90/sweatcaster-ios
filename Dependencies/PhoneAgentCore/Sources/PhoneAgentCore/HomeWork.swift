import Foundation

public enum HomeDraftMerge {
    public static func merge(existing: String, incoming: String, append: Bool) -> String? {
        let value = incoming.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty || existing == value { return existing }
        if existing.isEmpty { return value }
        guard append else { return nil }
        return existing + "\n\n" + value
    }
}

public enum HomeWork {
    // A pin has its own row. Never present someone else's task as a suggestion.
    public static func focus(_ records: [AgentRecord], owner: UUID, pin: UUID?, now: Date) -> AgentRecord? {
        records.lazy.filter { $0.owner == owner && $0.isSharedExcerpt != true && $0.id != pin }
            .min {
                let left = priority($0, now: now)
                let right = priority($1, now: now)
                return left == right ? $0.updated > $1.updated : left < right
            }
    }

    private static func priority(_ item: AgentRecord, now: Date) -> Int {
        switch item.state {
        case .awaitingApproval: return 0
        case .running: return 1
        case .completed: return 5
        case _ where item.followUp.map({ $0 <= now }) == true: return 2
        case .needsHelp: return 3
        case .queued: return 4
        case .paused: return 5
        }
    }
}
