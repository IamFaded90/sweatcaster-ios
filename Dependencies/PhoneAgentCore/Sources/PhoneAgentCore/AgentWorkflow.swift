import Foundation

/// Swift adaptation of Kilde/01 runScope, currentAnswers and nextActions.
/// The order in the journal is the sequence. A fresh input invalidates only
/// downstream read results. This projection neither deletes evidence nor
/// executes a step. Authority always comes from the current tool catalog.
enum AgentWorkflow {
    static func scope(_ names: [String], links: [String:[String]]) -> [String:[String]] {
        var pending = names
        var result = [String:[String]]()
        while let name = pending.popLast() {
            guard result[name] == nil, let parents = links[name] else { continue }
            result[name] = parents
            pending += parents
        }
        return result
    }

    static func currentAnswers(_ task: AgentRecord, links: [String:[String]]) -> [AgentReceipt] {
        let journal = task.currentReceipts
        guard !journal.isEmpty else { return [] }
        var children = [String:[String]]()
        for (child, parents) in links {
            for parent in parents { children[parent, default: []].append(child) }
        }
        var inputs = [UUID:AgentCall]()
        for call in task.calls { inputs[call.id] = call }
        // Count distinct inputs, including repeated reads of the same kind.
        // Legacy receipts without a call are collectively worth one attempt.
        let counts = Dictionary(grouping: task.workPlan?.tools ?? [], by: { $0 }).mapValues(\.count)
        var live = [String:[String?:Int]]()
        var writes = Set<Int>()
        var touched = Set<String>()
        for (index, receipt) in journal.enumerated() {
            let name = receipt.tool
            if receipt.changesData {
                // A stale or deleted prerequisite must never reopen a write.
                writes.insert(index)
                continue
            }
            touched.insert(name)
            var pending = children[name] ?? []
            var seen = Set<String>()
            while let child = pending.popLast() {
                guard seen.insert(child).inserted else { continue }
                touched.insert(child)
                live.removeValue(forKey: child)
                pending += children[child] ?? []
            }
            let call = inputs[receipt.id]
            let key = call?.tool == name ? call?.input.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            live[name]?[key] = nil
            guard !task.deletedResults.contains(receipt.id) else { continue }
            let ready = (links[name] ?? []).allSatisfy { parent in
                // A verified direct lookup can start from user-supplied input,
                // without ever needing a discovery call. Once a parent is
                // touched, an invalidated or deleted result cannot stand in.
                guard touched.contains(parent) else { return true }
                guard let answers = live[parent] else { return false }
                let valid = answers.filter { journal[$0.value].verified }
                let known = valid.keys.compactMap { $0 }.count
                return max(known, valid.isEmpty ? 0 : 1) >= (counts[parent] ?? 1)
            }
            if ready { live[name, default: [:]][key] = index }
        }
        var kept = writes
        for entries in live.values { kept.formUnion(entries.values) }
        return journal.indices.compactMap { kept.contains($0) ? journal[$0] : nil }
    }
}
