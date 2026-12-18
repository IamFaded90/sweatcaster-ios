import Foundation
import PhoneAgentCore

@main struct LabSessionChecks {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let lab = try LabSession(root:root)
        let first = try lab.start("Sæt disse ord i alfabetisk rækkefølge: sne, blade, jord.",model:"local",source:nil,prior:nil,revising:false)
        let reply = try await lab.run(first,model:{ _,_ in
            throw PhoneAgentError.invalid("Unexpected inference")
        }, onChange:{ _ in })
        precondition(reply.state == .completed && reply.answer == "blade, jord, sne",reply.message + reply.answer)
        let reopened = try LabSession(root:root)
        let saved = try reopened.records()
        precondition(saved.count == 1 && saved[0].id == first.id && saved[0].answer == reply.answer)
        let fact = AgentFact(id:UUID(),taskID:first.id,text:"Test")
        try reopened.store.remember(fact)
        try reopened.delete(first.id)
        let after = try reopened.records()
        let facts = try reopened.store.memories(owner:reopened.owner)
        precondition(after.isEmpty && facts.isEmpty)
        print("PASS • local answer, reopen ID, delete and memory cleanup")
    }
}
