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
        var old = AgentRecord(owner:reopened.owner,goal:"Ældre besked",model:"local")
        old.state = .completed
        try reopened.store.save(old)
        let legacy = try reopened.records()
        precondition(legacy.map(\.id) == [old.id])
        let owner = reopened.owner, original = reopened.thread
        try reopened.update { try $0.profile(owner,name:"Lumi",role:"Planlæg",look:.iris) }
        try reopened.update { $0.addThread() }
        let trip = reopened.thread
        try reopened.update { try $0.rename(trip,title:"Ferien") }
        let empty = try reopened.records()
        precondition(empty.isEmpty)
        let a = try reopened.start("Rejse",model:"local",source:"Privat A",prior:nil,revising:false)
        precondition(a.instructions.contains("Planlæg"))
        try reopened.store.remember(AgentFact(id:UUID(),taskID:a.id,text:"DKK"))
        try reopened.update { try $0.select(owner,thread:original) }
        do { try reopened.delete(a.id); fatalError("cross-thread deletion") } catch PhoneAgentError.missing {}
        do { _ = try reopened.start("Ret",model:"local",source:nil,prior:a,revising:true); fatalError("cross-thread edit") } catch PhoneAgentError.missing {}
        try reopened.update { try $0.select(owner,thread:trip) }
        try reopened.update { try $0.profile(nil,name:"Lumi",role:"Læs",look:.moss) }
        let other = reopened.owner
        let b = try reopened.start("Anden sag",model:"local",source:nil,prior:nil,revising:false)
        let privateFacts = try reopened.store.memories(owner:other)
        precondition(other != owner && privateFacts.isEmpty && !reopened.belongs(a))
        do { try reopened.update { try $0.select(other,thread:trip) }; fatalError("cross-bot selection") } catch PhoneAgentError.missing {}
        do { _ = try await reopened.run(a,model:{ _,_ in fatalError() },onChange:{ _ in }); fatalError("cross-bot run") } catch PhoneAgentError.missing {}
        let restored = try LabSession(root:root)
        precondition(restored.owner == other && restored.directory.current.look == .moss)
        try restored.update { try $0.select(owner) }
        let tripRows = try restored.records()
        precondition(restored.thread == trip && tripRows.map(\.id) == [a.id])
        let file = restored.file(a.id,UUID())
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try Data("fixture".utf8).write(to:file)
        try restored.purge(owner:owner,thread:trip) { _ in }
        let left = try restored.records()
        let remainingFacts = try restored.store.memories(owner:owner)
        precondition(left.map(\.id) == [old.id] && remainingFacts.isEmpty && !FileManager.default.fileExists(atPath:file.path))
        try restored.purge(owner:owner,thread:nil) { _ in }
        let rest = try restored.records()
        precondition(rest.map(\.id) == [b.id])
        try restored.purge(owner:other,thread:nil) { _ in }
        let fresh = try LabSession(root:root)
        let newRows = try fresh.records()
        precondition(newRows.isEmpty && fresh.owner != other && fresh.owner != owner)
        print("PASS • legacy history, same-name bots, thread isolation, edit, memory, reopen and deletion")
        let person = fresh.owner, thread = fresh.thread
        let appointment = LabPlan(prompt:"Læs dagsplanen",date:Date(timeIntervalSince1970:1900000000),daily:true)
        let method = LabSkill(name:"Kilder",instructions:"Markér estimater.")
        let disabled = LabSkill(name:"Slukket",instructions:"Skal ikke med",enabled:false)
        try fresh.update {
            try $0.editBot(person) {
                $0.voice = "da-DK"; $0.appearance = .preset(.moss)
                $0.skills = [method,disabled]; $0.plans = [appointment]
            }
            try $0.editThread(thread) {
                $0.effort = .careful; $0.pinned = true; $0.model = "gguf-local"
                $0.queue = [LabQueued(text:"Kladde")]
            }
        }
        let reloaded = try LabSession(root:root)
        let bot = reloaded.directory.current
        precondition(bot.skills == [method,disabled] && bot.appearance == .preset(.moss))
        precondition(bot.plans == [appointment] && bot.voice == "da-DK" && bot.thread.model == "gguf-local")
        precondition(bot.thread.queue?.first?.text == "Kladde" && bot.thread.pinned == true)
        precondition(bot.guidance.contains("Markér estimater.") && !bot.guidance.contains("Skal ikke med") && bot.guidance.contains("Tjek alle krav"))
        do {
            try reloaded.update { try $0.editBot(person) { $0.skills = Array(repeating:method,count:6) } }
            fatalError("unexpected oversized skill list")
        } catch PhoneAgentError.invalid(_) {}
        precondition(reloaded.directory.current == bot)
        var review = try reloaded.start("Gem en note",model:"local",source:nil,prior:nil,revising:false)
        review.pending = AgentCall(tool:"document_create",input:"test")
        review.state = .awaitingApproval
        try reloaded.store.save(review)
        try reloaded.update { try $0.profile(nil,name:bot.name,role:"",look:.iris) }
        precondition(reloaded.directory.current.guidance.isEmpty && reloaded.directory.current.thread.queue == nil)
        precondition(appointment.key(person) != appointment.key(reloaded.owner))
        do { try reloaded.refuse(review); fatalError("foreign refusal") } catch {}
        try reloaded.update { try $0.select(person) }
        try reloaded.refuse(review)
        do { try reloaded.refuse(review); fatalError("repeated refusal") } catch {}
        let refused = try reloaded.store.load(review.id,owner:person)
        precondition(refused.rejectedCalls?.first == review.pending)
        precondition(refused.pending == nil && refused.approved == nil && refused.state == .needsHelp && refused.receipts.isEmpty)
        let m = AgentFact(id:UUID(),taskID:review.id,text:"Foretrækker te")
        try reloaded.store.remember(m)
        try reloaded.store.reviseMemory(m.id,owner:person,text:"Foretrækker vand",scope:.paused,expected:m)
        let changed = try reloaded.store.memories(owner:person)
        precondition(changed.count == 1 && changed.first?.text == "Foretrækker vand" && !changed[0].permits(review.id))
        try reloaded.store.forget(m.id)
        try reloaded.update {
            try $0.editBot(person) { $0.skills = []; $0.plans = [] }
            try $0.editThread(thread) { $0.queue = [] }
        }
        let cleaned = try LabSession(root:root)
        let data = try cleaned.store.memories(owner:person)
        precondition(data.isEmpty && cleaned.directory.current.skills == [] && cleaned.directory.current.plans == [] && cleaned.directory.current.thread.queue == [])
        print("PASS • portrait, voice, skills, reminders, queue, model, refusal, paused memory and deletion")
        precondition(LabSpeechText.clean("Ja [latter], [DKK 40] i alt.") == "Ja, [DKK 40] i alt.")
        precondition(LabSpeechText.clean("Se [musik](link).") == "Se [musik](link).")
        print("PASS • speech keeps prices, links and punctuation")
    }
}
