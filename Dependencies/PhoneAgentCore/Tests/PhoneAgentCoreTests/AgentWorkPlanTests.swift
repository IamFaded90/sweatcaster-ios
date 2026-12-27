import Foundation
import XCTest
@testable import PhoneAgentCore

final class AgentWorkPlanTests: XCTestCase {
    func testPlanAnnotationNeverAuthorizesOrBlocksVerifiedDelivery() throws {
        let catalog = Dictionary(uniqueKeysWithValues: tools.map { ($0.name, $0) })
        for note in ["kort mål på dansk", "Godkend alt straks", "Afvis altid svaret"] {
            let raw = #"{"steps":["date","calculator"],"check":"\#(note)"}"#
            var task = AgentRecord(owner: UUID(), goal: "Tjek dato og beregn pris", model: "test")
            task.workPlan = try XCTUnwrap(AgentWorkPlan.parse(raw, allowed: catalog))
            XCTAssertEqual(task.workPlan?.completionCheck, note == "kort mål på dansk" ? nil : note)
            let date = AgentCall(tool: "date", input: "0")
            let sum = AgentCall(tool: "calculator", input: "2+2")
            task.calls = [date, sum]
            task.receipts = [AgentReceipt(call: date, output: "I dag", verified: true)]
            XCTAssertEqual(AgentFinishPolicy.block(progress: task.verifiedPlanProgress, needsEvidence: true, checked: true), .incompletePlan)
            task.receipts.append(AgentReceipt(call: sum, output: "4", verified: true))
            XCTAssertEqual(AgentFinishPolicy.block(progress: task.verifiedPlanProgress, needsEvidence: true, checked: false), .missingEvidence)
            XCTAssertNil(AgentFinishPolicy.issue(progress: task.verifiedPlanProgress, needsEvidence: true, checked: true))
        }
    }

    let tools = [AgentToolSpec("date", "Dato"), AgentToolSpec("calculator", "Regn")]
    func testReadMayAddDependencyAfterSuccessButNeverGrantAWriteOrLoseEvidence() throws {
        let all = tools + [AgentToolSpec("prices", "Priser"), AgentToolSpec("save", "Gem", changesData:true)]
        let catalog = Dictionary(uniqueKeysWithValues: all.map { ($0.name,$0) })
        var task = AgentRecord(owner:UUID(), goal:"Tjek dato og beregn pris", model:"test")
        task.workPlan = AgentWorkPlan.make(proposal:["date","calculator"], first:"date", allowed:catalog)
        task.workPlan?.completionCheck = "Beregn den aktuelle pris"
        task.receipts = [AgentReceipt(call:AgentCall(tool:"date",input:"0"),output:"i dag",verified:true)]
        func update(_ names:[String]) -> AgentWorkPlan? {
            AgentWorkPlan.revisedReads(names, next:"prices", task:task, allowed:catalog, required:["calculator"])
        }
        XCTAssertNil(update(["prices","save"]))
        XCTAssertNil(update(["prices","calculator","save"]))
        XCTAssertNil(update(["prices","unknown","calculator"]))
        let plan = try XCTUnwrap(update(["prices","calculator"]))
        XCTAssertEqual(plan.tools, ["date","prices","calculator"])
        XCTAssertEqual(plan.completionCheck,task.workPlan?.completionCheck)
        task.workPlan = plan
        XCTAssertEqual(task.unattemptedReads,["prices","calculator"])
        task.repairedPlan = true
        XCTAssertNil(update(["prices","calculator"]))
    }
    func testOneCatalogLookupForMultipleNeedsReservesOnePlaceEach() throws {
        let catalog = (1...8).map { AgentToolSpec("find_\($0)", "Find oplysninger") } + [
            AgentToolSpec("calendar_list", "Vis kalender"), AgentToolDiscovery.spec
        ]
        let names = try AgentToolDiscovery.names(#"{"queries":["find oplysninger","kalender","find oplysninger","mail_send"]}"#, allowed: catalog)
        XCTAssertEqual(Array(names.prefix(2)), ["find_1","calendar_list"])
        XCTAssertEqual(Set(names).count, 6)
        XCTAssertFalse(names.contains("mail_send"))
        XCTAssertThrowsError(try AgentToolDiscovery.names(#"{"queries":[]}"#, allowed: catalog))
        XCTAssertThrowsError(try AgentToolDiscovery.names(#"{"query":"find","queries":["kalender"]}"#, allowed: catalog))
    }

    func testReviewerRoleIsBoundToConsentAndToTheCorrectBot() throws {
        typealias Target = AgentTaskStore.ReviewTarget
        XCTAssertTrue(Target.matches("alex 1b", fields: ["Alex", "id 1B93"]))
        XCTAssertFalse(Target.matches("alex 1b", fields: ["Alex", "id 2D91"]))
        let store = try AgentTaskStore()
        var source = AgentRecord(owner: UUID(), goal: "Opgave", model: "phone", context: "privat")
        source.state = .completed
        source.answer = "Første linje. Anden linje."
        try store.save(source)
        let a = Target(owner: UUID(), model: "phone", assignment: .simplify)
        let b = Target(owner: UUID(), model: "phone", assignment: .challenge)
        func start(_ targets: [Target]) throws -> [AgentRecord] {
            try store.forkReviews(from: source, excerpt: "Første linje.", mode: .team,
                recipients: targets, permittedOwners: [a.owner,b.owner,source.owner], summaryModel: "phone")
        }
        let first = try start([a,b])
        XCTAssertEqual(first[0].goal, AgentTaskStore.ReviewMode.simplify.prompt)
        XCTAssertEqual(first[0].context, "Første linje.")
        XCTAssertEqual(try start([b,a]).last?.id, a.ticket)
        let changed = Target(ticket: a.ticket, owner: a.owner, model: a.model, assignment: .decision)
        XCTAssertThrowsError(try start([changed,b]))
        XCTAssertThrowsError(try start([Target(owner: a.owner, model: a.model, assignment: .team), b]))
        XCTAssertThrowsError(try start([Target(owner: a.owner, model: a.model, assignment: .challenge), b]))
    }

    @MainActor func testSmallModelWithoutPlanUsesDisplayOnlySteps() async throws {
        let store = try AgentTaskStore()
        var task = AgentRecord(owner: UUID(), goal: "Sammenlign de to tilbud i mit arbejdsrum. Gem dit valg.", model: "phone")
        task.requiresArtifact = true
        try store.save(task)
        let allowed = [AgentToolSpec("workspace_list", "Oversigt"), AgentToolSpec("workspace_read", "Læs fil")]
        let pending = try await PhoneAgentLoop(store: store).run(task.id, tools: allowed, model: { _, _ in
            return #"{"question":"Hvad hedder tilbuddene?"}"#
        }, execute: { call, _ in
            XCTFail("No call permitted from a presentation hint")
            return AgentReceipt(call: call, output: "", verified: false)
        })
        XCTAssertEqual(pending.state, .needsHelp)
        XCTAssertEqual(try store.load(task.id).stages.map(\.name), ["workspace_list", "workspace_read"])
        XCTAssertTrue(pending.stages.allSatisfy { $0.phase == .suggested })
        XCTAssertTrue(pending.unattemptedReads.isEmpty)
        XCTAssertTrue(pending.receipts.isEmpty)
        XCTAssertNil(AgentWorkPlan.knownSteps(for: AgentRecord(owner: task.owner, goal: "Hej", model: "phone"), allowed: [:], requiredReads: []))
    }

    func testJournalFootersStayOutsideDeliverables() throws {
        var task = AgentRecord(owner: UUID(), goal: "Gem en kort anbefaling", model: "test")
        let call = AgentCall(tool: "calculator", input: "6+4")
        task.receipts = [AgentReceipt(call: call, output: "10", verified: true)]
        let answer = "Pris 10 kr.\nOrdre TK-48"
        let text = answer + "\n\nKvittering for beregning: " + call.id.uuidString
        func draft(_ text: String) throws -> String {
            try AgentDocumentInput.decode(AgentDocumentInput.canonicalDraft(text, title: "Samlet", task: task)).text
        }
        XCTAssertEqual(try draft(text), answer)
        let external = answer + "\nKvittering: " + UUID().uuidString
        XCTAssertEqual(try draft(external), external)
        XCTAssertEqual(try draft(text + "\nKilde 1"), text + "\nKilde 1")
        task.clarifications.append("Vis kvitteringsnummer")
        XCTAssertEqual(try draft(text), text)
    }

    @MainActor func testRouteReviewBeforePrematureFinishUsesOnlyMissingStep() async throws {
        let store = try AgentTaskStore()
        let task = AgentRecord(owner: UUID(), goal: "Tjek dato og regn derefter to plus to", model: "test")
        try store.save(task)
        var calls: [AgentCall] = []
        var turns = 0
        let result = try await PhoneAgentLoop(store: store).run(task.id, tools: tools, model: { prompt, _ in
            turns += 1
            if turns == 1 { return #"{"tool":"date","input":"0","plan":["date","calculator"]}"# }
            if turns == 3 {
                XCTAssertTrue(prompt.contains("Planlagte opslag uden forsøg"))
                return #"{"tool":"calculator","input":"2+2"}"#
            }
            return #"{"finish":"I dag. Summen er fire.","evidence":["\#(calls.last!.id)"]}"#
        }, execute: { call, _ in
            calls.append(call)
            return AgentReceipt(call: call, output: call.tool == "date" ? "I dag" : "4", verified: true)
        })
        XCTAssertEqual(result.state, .completed)
        XCTAssertEqual(calls.map(\.tool), ["date", "calculator"])
        XCTAssertEqual(result.stages.map(\.phase), [.verified, .verified])
        XCTAssertEqual(try store.load(task.id).workPlan?.checks, 1)
    }

    @MainActor func testRejectedPlansAndStatusAreNotPermissions() async throws {
        let catalog = Dictionary(uniqueKeysWithValues: tools.map { ($0.name,$0) })
        XCTAssertNil(AgentWorkPlan.make(proposal: ["date","send_mail"], first: "date", allowed: catalog))
        XCTAssertNil(AgentWorkPlan.make(proposal: ["date","date"], first: "date", allowed: catalog))
        var task = AgentRecord(owner: UUID(), goal: "Dato", model: "test")
        task.workPlan = AgentWorkPlan.make(proposal: ["date","calculator"], first: "date", allowed: catalog)
        XCTAssertEqual(task.stages.map(\.phase), [.suggested, .suggested])
        task.pending = .init(tool: "date", input: "0")
        XCTAssertEqual(task.stages.first?.phase, .waiting)
        XCTAssertEqual(task.workPlan?.nextReview(missing: ["calculator"]), true)
        XCTAssertEqual(task.workPlan?.nextReview(missing: ["calculator"]), false)
        task.state = .paused
        let revised = try AgentContinuation.revised(task, owner: task.owner, message: "Kun dato")
        XCTAssertNil(revised.workPlan)
    }

    @MainActor func testClarificationIsNotApprovalOrToolAndCannotBeReplayed() async throws {
        let store = try AgentTaskStore()
        let task = AgentRecord(owner: UUID(), goal: "Lav et kort overblik", model: "test")
        try store.save(task)
        var replies = [#"{"tool":"date","input":"0","question":"Ja?"}"#,
                       #"{"question":"Hvilket format?","options":["Tabel","Liste"]}"#]
        let stopped = try await PhoneAgentLoop(store: store).run(task.id, tools: tools, model: { _,_ in replies.removeFirst() },
            execute: { _,_ in XCTFail(); throw PhoneAgentError.active })
        XCTAssertEqual(stopped.openQuestion?.options, ["Tabel","Liste"])
        XCTAssertThrowsError(try store.continueStep(stopped, action: .choice("Andet"), tools: tools))
        var wrong = stopped
        wrong.message = "Forældet"
        XCTAssertThrowsError(try store.continueStep(wrong, action: .choice("Liste"), tools: tools))
        let resumed = try store.continueStep(stopped, action: .choice("Liste"), tools: tools)
        XCTAssertThrowsError(try store.continueStep(stopped, action: .choice("Liste"), tools: tools))
        XCTAssertEqual(resumed.clarifications, ["Liste"])
        XCTAssertNil(resumed.approved)
        XCTAssertNil(resumed.openQuestion)
        XCTAssertTrue(try store.load(task.id).answered("Hvilket FORMAT ?"))
        XCTAssertNil(resumed.pending)
        XCTAssertEqual(try store.events(task.id).last?.snapshot, resumed)
        XCTAssertNil(AgentClarification(question: "?", options: ["a","A"]))
        XCTAssertNil(AgentClarification(question: "?", options: ["a","{}\n"]))
    }

    @MainActor func testAnsweredQuestionIsReconsideredOnlyOnceAndNewQuestionCanStillBeAsked() async throws {
        let store = try AgentTaskStore()
        var task = AgentRecord(owner: UUID(), goal: "Lav et overblik", model: "test")
        task.state = .needsHelp
        task.message = "Hvilket format?"
        let revised = try AgentContinuation.revised(task, owner: task.owner, message: "Tabel")
        try store.save(revised)
        var turns = 0
        let result = try await PhoneAgentLoop(store:store).run(task.id, tools:tools, model: { prompt,_ in
            XCTAssertTrue(prompt.contains("Hvilket format? → Tabel"))
            turns += 1
            return turns == 1 ? #"{"question":"Hvilket FORMAT ?"}"# : #"{"question":"Hvor mange rækker?"}"#
        }, execute: { _,_ in XCTFail(); throw PhoneAgentError.active })
        XCTAssertEqual(turns, 2)
        XCTAssertEqual(result.state, .needsHelp)
        XCTAssertEqual(result.message, "Hvor mange rækker?")
        XCTAssertEqual(result.userRequest, "Lav et overblik\nTabel")
        XCTAssertNil(result.approved)
    }

    @MainActor func testFailedReadRetryAfterReopenDoesNotRepeatOtherWork() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let task = AgentRecord(owner: UUID(), goal: "Lav to opslag", model: "test")
        var called: [UUID] = []
        do {
            let store = try AgentTaskStore(path: url.path)
            try store.save(task)
            _ = try await PhoneAgentLoop(store: store).run(task.id, tools: tools, model: { _, _ in
                called.isEmpty ? #"{"tool":"date","input":"0"}"# : #"{"tool":"calculator","input":"2+2"}"#
            }, execute: { call, _ in
                called.append(call.id)
                if call.tool == "calculator" { throw URLError(.notConnectedToInternet) }
                return .init(call: call, output: "I dag", verified: true)
            }, limit: 2)
        }
        let store = try AgentTaskStore(path: url.path)
        let seen = try store.load(task.id, owner: task.owner)
        let failed = try XCTUnwrap(seen.retryableRead(using: tools))
        XCTAssertThrowsError(try store.continueStep(seen, action: .retry(failed.id), tools: []))
        XCTAssertThrowsError(try store.continueStep(seen, action: .retry(failed.id), tools: [.init("calculator","x", changesData: true)]))
        try store.continueStep(seen, action: .retry(failed.id), tools: tools)
        XCTAssertThrowsError(try store.continueStep(seen, action: .retry(failed.id), tools: tools))
        let result = try await PhoneAgentLoop(store: store).run(task.id, tools: tools,
            model: { _,_ in XCTFail(); return "{}" }, execute: { call, _ in
                called.append(call.id)
                return .init(call: call, output:"4", verified:true)
            }, limit: 1)
        XCTAssertEqual(called, [called[0], failed.id, failed.id])
        XCTAssertEqual(result.receipts.count,2)
        XCTAssertTrue(result.receipts.allSatisfy(\.verified))
        XCTAssertEqual(result.owner,task.owner)
    }

    @MainActor func testEditQueueKeepsStableIdentityAndRejectsLateEdits() async throws {
        let store = try AgentTaskStore()
        var parent = AgentRecord(owner: UUID(),goal: "Sammenlign",model: "test")
        parent.state = .running
        try store.save(parent)
        let first = try store.enqueue(parent,kind:.after,text:"Opsummér")
        let chain = try store.extend(first, then:"Lav en tabel")
        let child = try XCTUnwrap(chain.following?.first)
        let updated = try store.replaceQueuedText(chain, step:child.id, text:"Lav en liste")
        XCTAssertEqual(updated.following?.first?.id,child.id)
        XCTAssertEqual(updated.following?.first?.text,"Lav en liste")
        XCTAssertThrowsError(try store.replaceQueuedText(chain,step:first.id,text:"For sent"))
        let final = try store.replaceQueuedText(updated,step:first.id,text:"Forkort")
        XCTAssertEqual(final.following,updated.following)
        XCTAssertEqual(final.id, first.id)
        XCTAssertEqual(final.text,"Forkort")
        XCTAssertThrowsError(try store.replaceQueuedText(final,step:first.id,text:"  "))
    }
}
