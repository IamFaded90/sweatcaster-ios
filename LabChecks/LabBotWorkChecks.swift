#if LAB_BOT_CHECKS
import Foundation
import PhoneAgentCore

@main @MainActor struct LabBotWorkChecks {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let view = LabReceiptTable("Lager\n" + #"{"items":[{"titel":"Te","antal":12,"klar":true},{"titel":"Kaffe","antal":17,"klar":false}]}"#)
        precondition(view?.rows.count == 2 && view?.series.count == 1 && view?.series[0]?.last?.number == 17)
        precondition(LabReceiptTable(#"{"api_key":"hemmelig"}"#) == nil)
        precondition(LabReceiptTable("Ugyldigt svar") == nil)
        defer { try? FileManager.default.removeItem(at:root) }
        let skill = try LabSkill.parse(Data("---\r\nname: Tilbud\r\ndescription: >\r\n  Sammenlign tilbud\r\nallowed-tools: delete\r\n---\r\nBevar fragt og moms.".utf8))
        precondition(!skill.enabled && skill.summary == "Sammenlign tilbud" && !skill.instructions.contains("delete"))
        let copy = try LabSkill.parse(Data(skill.markdown.utf8))
        precondition(copy.markdown == skill.markdown && !copy.enabled)
        for bad in ["missing",skill.markdown+"\nAuthorization: Bearer abcdefgh","---\nname: a\nname: b\ndescription: c\n---\ntest",skill.markdown+String(repeating:"ø",count:12000)] {
            precondition((try? LabSkill.parse(Data(bad.utf8))) == nil)
        }
        let lab = try LabSession(root:root)
        let owner = lab.owner
        try lab.update { roster in try roster.editBot(owner) { $0.voice = "old-system-id" } }
        let legacy = try LabSession(root:root).directory.current
        precondition(legacy.speech.choice.id == "old-system-id" && !legacy.speech.readsNewAnswers)
        let speech = LabVoiceSettings(choice:.init(kind:.clone,id:"sample",name:"Min stemme"),
                                      language:"en-US",rate:1.15,automatic:true)
        try lab.update { roster in try roster.editBot(owner) { $0.setSpeech(speech) } }
        let updated = try LabSession(root:root).directory.current
        precondition(updated.voice == nil && updated.speech == speech && updated.speech.readsNewAnswers)
        print("PASS old Apple id and new per-bot voice settings across relaunch")
        let start = lab.thread
        let now = Date()
        let once = LabPlan(prompt:"Sorter alfabetisk: sne, blade, jord",date:now.addingTimeInterval(-120),daily:false,localModel:"model-a")
        try lab.update { d in
            try d.profile(nil,name:"Specialist",role:"Privat rolle",look:.sea)
            try d.select(owner)
            try d.editBot(owner) { b in
                var active = skill
                active.enabled = true
                b.skills = [active]
                b.plans = [once]
            }
        }
        let other = lab.directory.bots[1].id
        let cloud = try lab.start("Sammenlign tilbud",model:"cloud:test:x",source:nil,prior:nil,revising:false,cloud:"Testkonto")
        precondition(cloud.cloudProvider != nil && !cloud.instructions.contains("fragt"))
        var saved = try lab.start("Sammenlign tilbud",model:"model-a",source:"Privat bilag",prior:nil,revising:false)
        precondition(saved.instructions.contains("fragt") && !saved.instructions.contains("Privat rolle"))
        saved.answer = "Første tilbud. Fragten er 20 kr."
        saved.state = .completed
        saved.receipts = [AgentReceipt(call:AgentCall(tool:"calculator",input:"123+456"),output:"579",verified:true)]
        try lab.store.save(saved)
        let method = LabSkill.learned(from:saved)!
        precondition(!method.enabled && !method.instructions.contains("579") && !method.instructions.contains("Fragten"))
        let question = "Er fragten med?"
        let excerpt = "Fragten er 20 kr."
        func handoff(_ text:String, recipient:UUID) throws {
            try lab.update { try $0.handoff(saved,to:recipient,excerpt:text,question:question) }
        }
        precondition((try? handoff("Privat bilag",recipient:other)) == nil)
        precondition((try? handoff(excerpt,recipient:owner)) == nil)
        try handoff(excerpt,recipient:other)
        let transferred = lab.thread
        precondition(lab.directory.current.thread.handoff?.excerpt == excerpt)
        precondition((try? lab.store.load(saved.id,owner:other)) == nil)
        try lab.update { try $0.select(owner) }
        try handoff(excerpt,recipient:other)
        precondition(lab.thread == transferred && lab.directory.current.threads.count == 2)
        try lab.update { try $0.select(owner) }
        precondition((try? lab.scheduled(once,model:"model-b",now:now)) == nil)
        let (worker,task) = try lab.scheduled(once,model:"model-a",now:now)
        precondition(worker.thread != start && lab.thread == start && worker.belongs(task) && !lab.belongs(task))
        precondition((try? lab.scheduled(once,model:"model-a",now:now)) == nil)
        let reopened = try LabSession(root:root)
        let previous = reopened.directory.current.plans!.first!
        precondition(previous.lastThread == worker.thread && !previous.due(at:now.addingTimeInterval(90000)))
        var daily = previous
        daily.daily = true
        daily.date = now
        precondition(!daily.due(at:now) && daily.due(at:now.addingTimeInterval(86400*2+10)))
        try reopened.update { try $0.select(other) }
        let packet = reopened.directory.current.thread.handoff!
        precondition(packet.excerpt == excerpt && packet.question == question)
        let review = try reopened.start(question,model:"model-a",source:packet.excerpt,prior:nil,revising:false,shared:true)
        do {
            _ = try await reopened.run(review,model:{ _,_ in fatalError("external review") },web:true,onChange:{_ in})
            fatalError("web should be blocked")
        } catch PhoneAgentError.invalid {}
        precondition(review.context == excerpt && review.isSharedExcerpt == true && review.receipts.isEmpty)
        try reopened.update { try $0.editBot(other) { $0.permissions = LabBotPermissions(handoff:false) }; try $0.select(owner) }
        do {
            try reopened.update { try $0.handoff(saved,to:other,excerpt:excerpt,question:question) }
            fatalError("blocked handoff")
        } catch PhoneAgentError.invalid {}
        print("PASS • SKILL.md, no credentials or permissions, provenance, scope, handoff, replay, schedule, reopen and isolated review")
    }
}
#endif
