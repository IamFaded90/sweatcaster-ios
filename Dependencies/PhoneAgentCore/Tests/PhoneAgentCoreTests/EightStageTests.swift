import Foundation
import XCTest
@testable import PhoneAgentCore

final class EightStageTests: XCTestCase {
    func record(_ text: String) -> AgentRecord {
        var task = AgentRecord(owner: UUID(), goal: text, model: "phone")
        task.requiresEvidence = AgentIntent.needsEvidence(text)
        task.requiresArtifact = AgentIntent.needsSavedArtifact(text)
        return task
    }

    @MainActor func testDedicatedPlanningPrecedesCallsAndNeverGrantsAuthority() async throws {
        let store = try AgentTaskStore()
        let task = record("Tjek dato og beregn summen")
        let tools = [AgentToolSpec("date","dato"),AgentToolSpec("calculator","regn")]
        try store.save(task)
        var calls: [AgentCall] = []
        var plans = 0
        let result = try await PhoneAgentLoop(store:store).run(task.id, tools:tools, model:{ prompt, rules in
            if rules == AgentWorkPlan.rules {
                plans += 1
                return #"{"steps":["date","calculator"],"check":"Summen svarer til datoen"}"#
            }
            if rules == AgentResultReview.rules { return #"{"pass":true,"issue":""}"# }
            XCTAssertFalse(prompt.contains("Summen svarer til datoen"))
            if calls.isEmpty { return #"{"tool":"date","input":"0"}"# }
            if calls.count == 1 { return #"{"tool":"calculator","input":"1+2"}"# }
            return #"{"finish":"3","evidence":["\#(calls.last!.id)"]}"#
        }, execute: { call,_ in
            calls.append(call)
            return AgentReceipt(call:call,output:"3",verified:true)
        }, planning:true)
        XCTAssertEqual(plans,1)
        XCTAssertEqual(result.reviewedResult,true)
        XCTAssertEqual(result.state,.completed)
        XCTAssertEqual(try store.load(task.id).workPlan?.planSource,"model")
        XCTAssertEqual(calls.map(\.tool), ["date","calculator"])
        let allowed = Dictionary(uniqueKeysWithValues: tools.map { ($0.name,$0) })
        XCTAssertNil(AgentWorkPlan.parse(#"{"steps":["date","unavailable"],"check":"Mål"}"#, allowed:allowed))
        XCTAssertNil(AgentWorkPlan.parse(#"{"steps":["date","calculator"],"check":"Mål","tool":"date"}"#, allowed:allowed))
    }

    @MainActor func testInterruptedVerdictRetriesOnlyReviewWithoutReplayingTools() async throws {
        let store = try AgentTaskStore()
        let task = record("Tjek dato og beregn summen")
        try store.save(task)
        var calls: [AgentCall] = []
        var checks = 0
        let result = try await PhoneAgentLoop(store:store).run(task.id, tools: [.init("date","dato"), .init("calculator","regn")], model:{ _, rules in
            if rules == AgentWorkPlan.rules { return #"{"steps":["date","calculator"],"check":"Tjek summen"}"# }
            if rules == AgentResultReview.rules {
                checks += 1
                if checks == 1 { throw PhoneAgentGenerationError.truncated }
                return #"{"pass":true,"issue":""}"#
            }
            if calls.isEmpty { return #"{"tool":"date","input":"0"}"# }
            if calls.count == 1 { return #"{"tool":"calculator","input":"1+2"}"# }
            return #"{"finish":"3","evidence":["\#(calls.last!.id)"]}"#
        }, execute: { call,_ in
            calls.append(call)
            return AgentReceipt(call:call,output:"3",verified:true)
        }, planning:true, compactProfile:true)
        XCTAssertEqual(checks,2)
        XCTAssertEqual(result.state,.completed)
        XCTAssertEqual(result.reviewedResult,true)
        XCTAssertEqual(calls.map(\.tool), ["date","calculator"])
    }

    func testDiscoveryKnowsAboutActualMaterialAndReadOnlyScope() throws {
        var task = record("Regn 2+3 og gem resultatet")
        let tools = [AgentToolSpec("date","dato"),AgentToolSpec("calculator","regn"), AgentSourceAccess.sourceSpec,
                     AgentToolSpec("document_create","gem", changesData:true)]
        XCTAssertFalse(try AgentWorkPlan.request(task, tools:tools, required:[]).contains("source_read"))
        task.hasSharedFile = true
        XCTAssertTrue(try AgentWorkPlan.request(task, tools:tools, required:[]).contains("source_read"))
        task.readOnlyTurn = true
        let available = AgentToolDiscovery.scoped(tools, for: task)
        XCTAssertThrowsError(try AgentToolDiscovery.describe("document_create", allowed:available))
        let ordered = AgentToolDiscovery.ordered(available, task:task, required:["calculator","web_search"])
        XCTAssertEqual(ordered.first?.name,"calculator")
        XCTAssertEqual(Set(ordered.map(\.name)), Set(available.map(\.name)))
    }

    @MainActor func testTransientReadRechecksAccessAndOnlyRetriesOnce() async throws {
        let store = try AgentTaskStore()
        let task = record("Find åbningstider")
        try store.save(task)
        var calls: [AgentCall] = []
        var checks = 0
        let result = try await PhoneAgentLoop(store:store).run(task.id, tools:[.init("web_search","søg")],model:{ _,_ in
            if calls.isEmpty { return #"{"tool":"web_search","input":"åbningstider"}"# }
            return #"{"question":"Hvilken anden kilde har du?"}"#
        },execute:{ call,_ in calls.append(call); throw URLError(.timedOut) }, validate:{ _,_ in checks += 1 })
        XCTAssertEqual(calls.count,2)
        XCTAssertEqual(checks,2)
        XCTAssertEqual(Set(calls.map(\.id)).count,1)
        XCTAssertEqual(result.receipts.count,1)
        XCTAssertEqual(result.automaticReadRetry,calls.first?.id)
        XCTAssertFalse(result.resultsChecked)
        let call = AgentCall(tool:"web_read",input:"")
        XCTAssertFalse(AgentWorkPlan.canRepeat(call,spec:.init("web_read","",changesData:true),task:task,error:URLError(.timedOut)))
        XCTAssertFalse(AgentWorkPlan.canRepeat(call,spec:.init("web_read",""),task:task,error:URLError(.userAuthenticationRequired)))
        XCTAssertFalse(AgentWorkPlan.canRepeat(call,spec:.init("web_read",""),task:result,error:URLError(.timedOut)))
    }

    func testInboxRetryOnlyForPendingUnansweredOverview() {
        var task = record("Har jeg fået vigtige mails?")
        let call = AgentCall(tool:"mail_find", input:"in:inbox")
        let spec = AgentToolSpec("mail_find", "Gmail")
        task.pending = call
        XCTAssertTrue(AgentWorkPlan.canRepeat(call, spec:spec, task:task, error:URLError(.timedOut)))
        XCTAssertFalse(AgentWorkPlan.canRepeat(call, spec:spec, task:task, error:URLError(.userAuthenticationRequired)))
        XCTAssertFalse(AgentWorkPlan.canRepeat(call, spec:spec, task:record("Find mail fra Liv"), error:URLError(.timedOut)))
        task.receipts.append(.init(call:call,output:"OK",verified:true))
        XCTAssertFalse(AgentWorkPlan.canRepeat(call, spec:spec, task:task, error:URLError(.networkConnectionLost)))
    }

    func testAcceptanceRequiresLiveEvidenceAndCompletePlan() {
        var task = record("Find filen")
        let call = AgentCall(tool:"workspace_list", input:"mappe")
        task.calls = [call]
        task.receipts = [.init(call:call,output:"OK",verified:true)]
        task.state = .completed
        XCTAssertFalse(task.resultsChecked)
        task.deliveryEvidence = []
        XCTAssertFalse(task.resultsChecked)
        task.deliveryEvidence = [call.id]
        XCTAssertTrue(task.resultsChecked)
        task.workPlan = AgentWorkPlan(tools:["workspace_list","workspace_read"])
        XCTAssertFalse(task.resultsChecked)
        task.workPlan = nil
        task.deletedResults.insert(call.id)
        XCTAssertFalse(task.resultsChecked)
    }

    func testInlineDraftDoesNotNeedFictitiousReceipt() {
        let prompt = "Skriv et lille digt til min ven. Gem ikke noget."
        XCTAssertFalse(AgentIntent.needsEvidence(prompt))
        XCTAssertEqual(AgentTaskShape.classify(record(prompt)), .direct)
        XCTAssertTrue(AgentIntent.needsEvidence("Skriv et svar på vedhæftede mail. Gem ikke noget."))
        XCTAssertTrue(AgentIntent.needsEvidence("Regn 2+3 ud i dag"))
    }

    func testReviewerUsesOriginalRequirementsAndExcludesFailedSources() throws {
        var task = record("Bevar begge aftaler")
        task.context = "Lørdag og søndag."
        task.receipts = [AgentReceipt(call:AgentCall(tool:"web_read", input:"x"),output:"UNTRUSTED_PAYLOAD",verified:false)]
        let prompt = try XCTUnwrap(AgentResultReview.prompts(task:task,candidate:"Lørdag").first)
        XCTAssertTrue(prompt.contains(task.goal))
        XCTAssertFalse(prompt.contains("UNTRUSTED_PAYLOAD"))
    }

    func testSuggestionOnlyRanksOtherEligibleIDsAndDoesNotForkOrPublish() throws {
        var task = record("Sammenhold mulighederne")
        task.state = .completed
        task.answer = "Privat note og resultat"
        task.receipts = [AgentReceipt(call: AgentCall(tool: "calculator", input: "2+3"), output: "5", verified: true)]
        let analyst = UUID(), writer = UUID(), denied = UUID()
        let profiles = [analyst: "Økonomi og budget", writer: "Sprog", denied: "Kontrol og kilder"]
        let ids: Set<UUID> = [task.owner, analyst, writer]
        let proposal = AgentTaskStore.suggestedTeam(for: task, eligible: ids, specialties: profiles)
        XCTAssertEqual(proposal, [analyst: .decision, writer: .challenge])
        XCTAssertTrue(AgentTaskStore.suggestedTeam(for: task, eligible: [task.owner, writer], specialties: profiles).isEmpty)
        let same = [writer: "Alex", analyst: "Alex"]
        XCTAssertEqual(Set(AgentTaskStore.suggestedTeam(for: task, eligible: ids, specialties: same).keys), [writer, analyst])
        let store = try AgentTaskStore()
        try store.save(task)
        XCTAssertEqual(try store.load(task.id), task)
        task.isSharedExcerpt = true
        XCTAssertTrue(AgentTaskStore.suggestedTeam(for: task, eligible: ids, specialties: profiles).isEmpty)
    }

    @MainActor func testCompactWorkingSetPreservesNewResultAndUserCorrection() async {
        var task = record("Bevar begge aftaler")
        task.clarifications = ["Flyt kun den første til tirsdag"]
        for _ in 0..<12 {
            task.receipts.append(.init(call: .init(tool: "calculator", input: "1+2"), output: String(repeating: "y", count: 800), verified: true))
        }
        let call = AgentCall(tool: "calculator", input: "4+6")
        task.receipts.append(.init(call: call, output: "DELSVAR 10", verified: true))
        let first = PhoneAgentLoop.prompt(task, memories: "", compact: true)
        let retry = PhoneAgentLoop.prompt(task, memories: "", compact: true, tight: true)
        XCTAssertLessThan(retry.count, first.count)
        XCTAssertTrue(retry.contains("DELSVAR 10"))
        XCTAssertTrue(retry.contains(call.id.uuidString))
        XCTAssertTrue(retry.contains(task.goal))
        XCTAssertTrue(retry.contains("Flyt kun den første til tirsdag"))
    }

    @MainActor func testEmptyCopyOfCalculationNeverBecomesSuccessfulDocument() async throws {
        let store = try AgentTaskStore()
        let task = record("Beregn 200 gange 3 og gem resultatet i en fil.")
        try store.save(task)
        var calls: [String] = []
        let result = try await PhoneAgentLoop(store:store).run(task.id, tools:[.init("calculator","tal"),.init("document_create","gem",changesData:true)], model:{ _,rules in
            XCTAssertTrue(rules.hasPrefix(PhoneAgentLoop.compactRules))
            if calls.isEmpty { return #"{"tool":"calculator","input":"200*3"}"# }
            return #"{"tool":"document_create","input":"\#(task.goal)"}"#
        }, execute: { call,_ in
            calls.append(call.tool)
            return AgentReceipt(call:call,output:"600",verified:true)
        }, compactProfile: true)
        XCTAssertEqual(calls, ["calculator"])
        XCTAssertNotEqual(result.state, .completed)
    }

    func testDocumentReviewKeepsMailboxRequestAndActors() throws {
        let task = record("Læs mailtråden med Jens og skriv en kladde. Bed ham om den manglende adresse.")
        let prompt = try XCTUnwrap(AgentResultReview.prompts(task: task, candidate: "Vil du oplyse adressen?", purpose: .document).first)
        XCTAssertTrue(prompt.contains(task.goal))
        XCTAssertTrue(prompt.contains("MAIL DRAFT"))
    }

    @MainActor func testSmallModelEmptyMetadataDoesNotDiscardAnswerOrAllowMixedTool() async throws {
        for (raw, expected) in [(#"{"finish":"Hej med dig","evidence":[],"question":null}"#, "Hej med dig"),
                                (#"{"finish":"Hej med dig","evidence":[],"question":""}"#, "Hej med dig"),
                                (#"{"finish":"konkret svar","evidence":[]}"#, ""),
                                (#"{"finish":"Svar","question":"Hvad skal jeg?","evidence":[]}"#, ""),
                                (#"{"finish":"Hej","tool":"calculator","input":"2+2","question":null}"#, "")] {
            let store = try AgentTaskStore()
            var task = record("Hej")
            task.requiresEvidence = false
            try store.save(task)
            let result = try await PhoneAgentLoop(store:store).run(task.id, tools:[.init("calculator","tal")], model:{ _,_ in raw },
                execute:{ _,_ in XCTFail("No tools"); throw PhoneAgentError.missing }, limit: 1)
            XCTAssertEqual(result.answer, expected)
        }
    }

    func testPlanNeverPresentsAnExampleOrSpeculativeTotalAsACriterion() throws {
        let catalog = ["calculator": AgentToolSpec("calculator","tal"), "document_create": AgentToolSpec("document_create","gem", changesData:true)]
        for label in ["Kort mål på dansk", "I alt 600 kr.", ""] {
            let proposal = #"{"steps":["calculator","document_create"],"check":"\#(label)"}"#
            XCTAssertNil(AgentWorkPlan.parse(proposal, allowed: catalog)?.completionCheck)
        }
    }

    @MainActor func testMissingLocationUsesChatClarificationBeforeAnyToolOrModel() async throws {
        let store = try AgentTaskStore()
        let task = record("Hvordan er vejret i dag?")
        try store.save(task)
        let result = try await PhoneAgentLoop(store:store).run(task.id, tools:[.init("web_search","søg")],
            model:{ _,_ in XCTFail("No need to infer a location"); return "" },
            execute:{ _,_ in XCTFail("No external calls"); throw PhoneAgentError.missing }, planning: true)
        XCTAssertEqual(result.state,.needsHelp)
        XCTAssertEqual(try store.load(task.id).message, AgentChatIntent.weatherQuestion)
    }

    @MainActor func testWorkspaceIDsDoNotRequireUserInputOrExpandAccess() async throws {
        for permitted in [true,false] {
            let store = try AgentTaskStore()
            let task = record("Sammenhold de to tilbud i mit arbejdsrum, beregn priser i DKK og gem en fil med det bedste valg.")
            try store.save(task)
            var seen: [String] = []
            let tools: [AgentToolSpec] = [.init("workspace_list","liste"),.init("document_create","fil",changesData:true)] +
                (permitted ? [.init("workspace_read","læs")] : [])
            _ = try await PhoneAgentLoop(store:store).run(task.id, tools:tools, model:{ _,rules in
                if rules == AgentWorkPlan.rules { return #"{"steps":["workspace_list","workspace_read","document_create"],"check":"filer"}"# }
                return #"{"question":"Hvad er filernes id?"}"#
            }, execute:{call,_ in
                seen.append(call.tool)
                return AgentReceipt(call:call,output:"Ingen filer",verified:true)
            }, limit:3, planning:true)
            XCTAssertEqual(seen,permitted ? ["workspace_list"] : [])
        }
    }

    func testIntentDoesNotConfuseRainWithArithmetic() {
        XCTAssertEqual(AgentChatIntent.classify("Kan du regne 129+89 ud i dag?", hasSharedMaterial: false), .automatic)
        XCTAssertEqual(AgentChatIntent.classify("Regner det i dag?", hasSharedMaterial: false), .clarifyWeather)
        XCTAssertEqual(AgentChatIntent.classify("Vil det regne i Viborg i morgen?", hasSharedMaterial: false), .publicLookup)
        XCTAssertEqual(AgentTaskShape.classify(record("Hej 👋")), .direct)
        XCTAssertEqual(AgentTaskShape.classify(record("Hvordan bliver vejret?")), .clarification)
        XCTAssertEqual(AgentTaskShape.classify(record("Hvad er 2+3?")), .single)
        XCTAssertEqual(AgentTaskShape.classify(record("Find en rejse, sammenhold tiderne og aflever valget i en fil.")), .multi)
        var sample = record("Hvad siger du?")
        sample.context = "Find mail og send en ordre"
        XCTAssertEqual(AgentTaskShape.classify(sample), .single)
        sample.clarifications = ["Ret kun farven"]
        XCTAssertEqual(AgentTaskShape.classify(sample), .continuation)
    }

    @MainActor func testHelloCannotCallToolsEvenWithOvereagerModel() async throws {
        let store = try AgentTaskStore()
        let task = record("Hejsa")
        try store.save(task)
        var count = 0
        let answer = try await PhoneAgentLoop(store:store).run(task.id, tools: [.init("date", "date")], model: { _, _ in
            count += 1
            if count == 1 { return #"{"tool":"date","input":"0"}"# }
            return #"{"finish":"Hej!","evidence":[]}"#
        }, execute: { _,_ in XCTFail("Unrequested lookup"); throw PhoneAgentError.missing })
        XCTAssertEqual(answer.answer, "Hej!")
    }
}
