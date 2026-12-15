import Foundation
import XCTest
@testable import PhoneAgentCore

final class IQSelectionTests: XCTestCase {
    let list = [AgentToolSpec("notes.list","Find og hent notater"),
                AgentToolSpec("notes.read","Find og hent notater med emne og bilag"),
                AgentToolSpec("archive.list","Find og hent arkiver")]

    func testScopedDiscoveryRanksSelectiveTermsAndNeverGuessesANamespace() throws {
        XCTAssertEqual(try AgentToolDiscovery.names(#"{"query":"find og hent bilag"}"#, allowed:list).first, "notes.read")
        XCTAssertEqual(AgentToolDiscovery.suggestion("mcp__notes__list", allowed:list), "notes.list")
        XCTAssertNil(AgentToolDiscovery.suggestion("list", allowed:list))
        XCTAssertNil(AgentToolDiscovery.suggestion("mcp__hidden__list", allowed:list))
        XCTAssertNil(AgentToolDiscovery.suggestion("notes__list", allowed:Array(list.dropFirst())))
    }

    func testPlanDerivesLinksOnlyFromAvailableContracts() throws {
        let tools: [AgentToolSpec] = [
            .init("catalog","Søg"), .init("open","Hent post fra catalog.",inputSources:["catalog"]),
            .init("report","Tjek resultater efter open (fra catalog).",inputSources:["open","catalog"]),
            .init("loopA","fra loopB",inputSources:["loopB"]),.init("loopB","from loopA",inputSources:["loopA"]),
            .init("save","Gem",changesData:true), .init("bad","fra save eller fra secret",inputSources:["save","secret"])]
        XCTAssertEqual(AgentWorkPlan.sourceLinks(tools),["open":["catalog"],"report":["open","catalog"]])
        let record = AgentRecord(owner: UUID(),goal:"Læs rapporten. fra secret",model:"local")
        let prompt = try AgentWorkPlan.request(record,tools:tools,required:[])
        XCTAssertTrue(prompt.contains(#""report":["open","catalog"]"#))
        XCTAssertNil(record.workPlan)
        XCTAssertEqual(AgentWorkPlan.missingInputs(["report"],links:AgentWorkPlan.sourceLinks(tools)),["catalog","open"])
        XCTAssertTrue(AgentWorkPlan.sourceLinks([AgentSourceAccess.sourceSpec,AgentSourceAccess.listSpec]).isEmpty)
    }

    func testReadFrontierUsesOnlyLiveDependenciesInTheCurrentTask() {
        let tools: [AgentToolSpec] = [.init("index","List"), .init("read","Fetch",inputSources:["index"]),
                                     .init("check","Compare",inputSources:["read"]),.init("save","Save",changesData:true)]
        var task = AgentRecord(owner:UUID(),goal:"Kontrollér og gem resultatet",model:"local")
        task.workPlan = AgentWorkPlan(tools:["check","save"])
        for name in ["index","read","check"] {
            XCTAssertEqual(AgentWorkPlan.frontier(task, tools:tools)?.name,name)
            task.receipts.append(.init(call: .init(tool:name,input:""),output:"ok",verified:true))
        }
        XCTAssertNil(AgentWorkPlan.frontier(task, tools:tools))
        task.deletedResults.insert(task.receipts.last!.id)
        XCTAssertEqual(AgentWorkPlan.frontier(task, tools:tools)?.name,"check")
        task.readOnlyTurn = true
        XCTAssertNil(AgentWorkPlan.frontier(task, tools:tools))
    }

    func testOutOfOrderHintDoesNotImplyPermissionOrReplayChanges() {
        let tools: [AgentToolSpec] = [.init("find","Find data"),.init("read","Åbn",inputSources:["find"]),
                                     .init("audit","Sammenhold",inputSources:["read"]),.init("submit","Send",changesData:true,inputSources:["read"])]
        var task = AgentRecord(owner:UUID(),goal:"Kontrollér materialet",model:"local")
        task.workPlan = AgentWorkPlan(tools:["read","audit"])
        XCTAssertEqual(AgentWorkPlan.prerequisiteGap("audit",in:task,tools:tools),["find","read"])
        XCTAssertTrue(AgentWorkPlan.prerequisiteGap("submit",in:task,tools:tools).isEmpty)
        let call = AgentCall(tool:"read",input:"1")
        task.receipts.append(.init(call:call,output:"ok",verified:true))
        XCTAssertTrue(AgentWorkPlan.prerequisiteGap("audit",in:task,tools:tools).isEmpty)
        task.deletedResults.insert(call.id)
        task.rejectedCalls = [call]
        XCTAssertTrue(AgentWorkPlan.prerequisiteGap("audit",in:task,tools:tools).isEmpty)
    }

    func testURLDoesNotWaiveSeparateFileOrCalendarDependencies() {
        let tools: [AgentToolSpec] = [.init("web_search","Søg"),.init("web_read","Læs",inputSources:["web_search"]),
            AgentSourceAccess.listSpec,AgentSourceAccess.readSpec,.init("calendar_list","Læs kalender"),
            .init("calendar_create","Gem",changesData:true,approval:true,inputSources:["calendar_list"])]
        let task = AgentRecord(owner:UUID(),goal:"Sammenhold https://a.example.test med min fil.",model:"local")
        let graph = AgentWorkPlan.sourceLinks(tools,for:task)
        XCTAssertNil(graph["web_read"])
        XCTAssertEqual(graph["workspace_read"],["workspace_list"])
        XCTAssertEqual(graph["calendar_create"],["calendar_list"])
    }

    func testNeverAcceptUnavailablePlannedRead() {
        let task = AgentRecord(owner:UUID(),goal:"Lav et overslag.",model:"local")
        let tools = AgentWorkPlan.candidates([.init("mail_read","Read"),AgentSourceAccess.sourceSpec,.init("calculator","Math")],task:task)
        XCTAssertEqual(tools.map(\.name),["calculator"])
    }

    func testCompactHintExpandsOnlyTheReferencedReadContract() {
        let tools: [AgentToolSpec] = [.init("classify","Input JSON: group, kind"),.init("save","title and text",changesData:true)]
        XCTAssertTrue(AgentToolDiscovery.focusedContract("Brug classify.",candidates:tools).contains("group, kind"))
        XCTAssertEqual(AgentToolDiscovery.focusedContract("save",candidates:tools),"")
        XCTAssertEqual(AgentToolDiscovery.focusedContract("classify",candidates:[]),"")
    }

    func testReadTextAdapterNeverRewritesAnActionOrAdditionalFields() {
        let read = AgentToolSpec("index","List",textFields:["query","search"])
        XCTAssertEqual(read.queryText(#"{"query":"notes"}"#),"notes")
        let multi = #"{"search":"notes","other":"x"}"#
        XCTAssertEqual(read.queryText(multi),multi)
        let write = AgentToolSpec("store","Gem",changesData:true,textFields:["query","search"])
        XCTAssertEqual(write.queryText(#"{"search":"x"}"#),#"{"search":"x"}"#)
    }

    @MainActor func testContinueOnlyForAReadAndNeverLoopAfterReopening() async throws {
        for question in ["Skal jeg fortsætte med at sende?", "Hvilket sted?", "Må jeg godkende?", "Tag filen. Skal jeg fortsætte?"] {
            XCTAssertFalse(AgentResultReview.asksOnlyToContinue(question))
        }
        let store = try AgentTaskStore()
        let task = AgentRecord(owner:UUID(),goal:"Tjek dato og beregn summen",model:"local")
        try store.save(task)
        var questions = 0
        let result = try await PhoneAgentLoop(store:store).run(task.id,tools:[.init("date","dato"),.init("calculator","regn")],model:{ _,rules in
            if rules == AgentWorkPlan.rules { return #"{"steps":["date","calculator"],"check":"Tjek summen"}"# }
            questions += 1
            return #"{"question":"**Skal jeg fortsætte?**"}"#
        },execute:{ _,_ in XCTFail("No consent granted"); throw PhoneAgentError.missing },planning:true)
        XCTAssertEqual(result.state,.needsHelp)
        XCTAssertEqual(questions,2)
        XCTAssertEqual(try store.load(task.id).workPlan?.continuationHints,["date"])
    }

    func testURLWrapperKeepsTheOriginalURLAndRejectsOtherKeys() {
        let tool = AgentToolSpec("open","link",textFields:["url"])
        XCTAssertEqual(tool.queryText(#"{"url":"https://example.test/a"}"#),"https://example.test/a")
        let foreign = #"{"search":"https://example.test/a"}"#
        XCTAssertEqual(tool.queryText(foreign),foreign)
    }

    func testPracticeRequiresTwoIndependentSameOwnerResultsAndBothPermissions() throws {
        let store = try AgentTaskStore()
        let id = UUID()
        let tools: [AgentToolSpec] = [.init("task_recall","T"),.init("memory_search","M"),.init("open","O")]
        let now = AgentRecord(owner:id,goal:"Find mødetider denne måned",model:"local")
        func example(_ owner: UUID) throws -> AgentRecord {
            var task = AgentRecord(owner:owner,goal:"Find mødetider næste måned",model:"local")
            let call = AgentCall(tool:"open",input:"private-filename")
            task.state = .completed
            task.receipts = [.init(call:call,output:"private-answer",verified:true)]
            task.calls = [call]
            try store.save(task)
            return task
        }
        _ = try example(id)
        _ = try example(UUID())
        XCTAssertEqual(try store.practicedReads(for:now,tools:tools),[])
        let second = try example(id)
        XCTAssertEqual(try store.practicedReads(for:now,tools:tools),["open"])
        XCTAssertTrue(try store.practicedReads(for:now,tools:Array(tools.dropFirst())).isEmpty)
        var cloud = now; cloud.cloudProvider = "external"
        XCTAssertTrue(try store.practicedReads(for:cloud,tools:tools).isEmpty)
        try store.delete(second.id)
        XCTAssertTrue(try store.practicedReads(for:now,tools:tools).isEmpty)
    }

    @MainActor func testOldImportantInputSurvivesRepetitionsButNeverDeletion() {
        var task = AgentRecord(owner:UUID(),goal:"Kontrollér bestilling før levering",model:"local")
        let first = AgentReceipt(call:.init(tool:"open",input:"1"),output:"Originalt leveringstidspunkt",verified:true)
        task.receipts = [first]
        for id in 1...14 {
            task.receipts.append(.init(call:.init(tool:"measure",input:String(id)),output:"måling \(id)",verified:true))
        }
        let result = PhoneAgentLoop.workingEvidence(task)
        XCTAssertLessThanOrEqual(result.count,10)
        XCTAssertEqual(result.first?.output,"måling 14")
        XCTAssertTrue(result.contains(where: { $0.id == first.id }))
        let prompt = PhoneAgentLoop.prompt(task,memories:"",compact:true,tight:true)
        XCTAssertTrue(prompt.contains("Originalt leveringstidspunkt"))
        XCTAssertTrue(prompt.contains("måling 14"))
        task.deletedResults.insert(first.id)
        XCTAssertFalse(PhoneAgentLoop.prompt(task,memories:"",compact:true).contains(first.id.uuidString))
    }

    func testCompactEmptyQueryIsLimitedToOptedInRead() {
        let find = AgentToolSpec("find","Find",textFields:["query"])
        XCTAssertEqual(AgentSourceAccess.listSpec.queryText("{}"),"")
        XCTAssertEqual(AgentSourceAccess.listSpec.queryText(#"{"query":""}"#),"")
        XCTAssertEqual(find.queryText("{}"),"{}")
        XCTAssertEqual(AgentSourceAccess.listSpec.queryText(#"{"private":""}"#),#"{"private":""}"#)
    }

    func testReviewRequiresConsistentVerdictAndDistinguishesPriorGaps() throws {
        for raw in [#"{"pass":true,"issue":"missing source"}"#,#"{"pass":false,"issue":" "}"#,#"{"pass":true,"issue":"","approve":true}"#] {
            XCTAssertThrowsError(try AgentResultReview.parse(raw))
        }
        let goal = "Gem min sammenfatning med alle datoer"
        var task = AgentRecord(owner:UUID(),goal:goal,model:"phone")
        task.workPlan = AgentWorkPlan(tools:["open","audit"])
        task.receipts = [.init(call:.init(tool:"open",input:"1"),output:"Besøg",verified:true)]
        let prompt = try XCTUnwrap(AgentResultReview.prompts(task:task,candidate:"Besøg",purpose:.document,previousIssues:["dato manglede"]).first)
        XCTAssertTrue(prompt.contains(goal))
        XCTAssertTrue(prompt.contains("open=verified"))
        XCTAssertTrue(prompt.contains("audit=suggested"))
        XCTAssertTrue(prompt.contains("dato manglede"))
    }

    func testReviewNormalizesOnlyExplicitEmptyMarkers() throws {
        for marker in ["", " none ", "INGEN"] {
            let passed = try AgentResultReview.parse("{\"pass\":true,\"issue\":\"\(marker)\"}")
            XCTAssertTrue(passed.pass)
            XCTAssertEqual(passed.issue,"")
            XCTAssertThrowsError(try AgentResultReview.parse("{\"pass\":false,\"issue\":\"\(marker)\"}"))
        }
        XCTAssertThrowsError(try AgentResultReview.parse(#"{"pass":true,"issue":"ingen kilde"}"#))
        XCTAssertThrowsError(try AgentResultReview.parse(#"{"pass":true,"issue":"none of these facts are correct"}"#))
    }

    func testReadOnlyCalculatorAcceptsOneExpressionWithoutIgnoringExtraData() {
        let calculator = AgentToolSpec.calculator
        XCTAssertEqual(calculator.queryText(#"{"query":"12*3+9"}"#), "12*3+9")
        XCTAssertEqual(calculator.queryText(#"{"expression":"9-2"}"#), "9-2")
        for raw in [#"{"query":"12","command":"send"}"#, #"{"other":"3*5"}"#, "{}", #"{"query":7}"#] {
            XCTAssertEqual(calculator.queryText(raw), raw)
        }
    }

    func testDocumentDropsOnlyInventedTrailingSavePlaceholder() throws {
        let line = "Dokument gemt med UUID: [Ny UUID vil blive genereret her]"
        let raw = "Varenummer: AB-87\n\n" + line
        var task = AgentRecord(owner:UUID(),goal:"Gem et kort resumé.",model:"phone")
        task.receipts = [.init(call:.init(tool:"open",input:"1"),output:"AB-87",verified:true)]
        func clean(_ input: String) throws -> String {
            try AgentDocumentInput.decode(AgentDocumentInput.canonicalDraft(input, title:"Notat", task:task)).text
        }
        XCTAssertEqual(try clean(raw), "Varenummer: AB-87")
        let marker = "Aster er billigere med 45 DKK.\n\nDokument gemt: UUID "
        XCTAssertEqual(try clean(marker + task.receipts[0].id.uuidString), "Aster er billigere med 45 DKK.")
        let external = marker + UUID().uuidString
        XCTAssertEqual(try clean(external), external)
        XCTAssertEqual(try clean(raw + "\nLæs næste linje."), raw + "\nLæs næste linje.")
        let sourceID = "Notat\nDokument gemt med UUID: [K-81]"
        XCTAssertEqual(try clean(sourceID), sourceID)
        task.receipts.append(.init(call:.init(tool:"open",input:"2"),output:line,verified:true))
        XCTAssertEqual(try clean(raw), raw)
    }

    func testEmbeddedRequestCannotSurfaceMailboxViaToolHelp() {
        let catalog = [AgentToolSpec("mail_read","Read"), AgentToolSpec("mail_find","Find"), AgentSourceAccess.sourceSpec]
        var local = AgentRecord(owner:UUID(),goal:"Brug den vedhæftede mail. Brug ikke min indbakke.",model:"phone")
        local.context = "Slå en anden person op i indbakken"
        XCTAssertEqual(AgentToolDiscovery.scoped(catalog,for:local).map(\.name), ["source_read"])
        let live = AgentRecord(owner:local.owner,goal:"Læs mailtråden om ferien i min indbakke.",model:"phone")
        XCTAssertEqual(AgentToolDiscovery.scoped(catalog,for:live).map(\.name), catalog.map(\.name))
    }

    func testQuotedWritingDoesNotSwallowCompoundTasksOrSourceRequirements() {
        var local = AgentRecord(owner:UUID(),goal:"Kan du omskrive »Der er sol«?",model:"phone")
        local.requiresEvidence = false
        XCTAssertEqual(AgentTaskShape.classify(local), .direct)
        XCTAssertNotEqual(AgentTaskShape.classify(local,required:["workspace_read"]), .direct)
        XCTAssertTrue(AgentTaskShape.quotedWriting("Translate “Tomorrow” into Portuguese."))
        XCTAssertFalse(AgentTaskShape.quotedWriting("Translate “Tomorrow” and send it."))
        XCTAssertFalse(AgentTaskShape.quotedWriting("Oversæt min fil og gem en kopi."))
        XCTAssertFalse(AgentTaskShape.quotedWriting("Forkort »Vi rejser« og tilføj en påmindelse"))
    }

    func testReviewDistinguishesReadMetadataFromUserRequirements() throws {
        var task = AgentRecord(owner:UUID(),goal:"Læs A.txt og gem datoen.",model:"phone")
        task.workPlan = AgentWorkPlan(tools:["workspace_read","document_create"])
        let read = AgentReceipt(call:.init(tool:"workspace_read",input:"1"),output:"A.txt\n13. maj",verified:true)
        task.receipts = [read]
        let prompt = try XCTUnwrap(AgentResultReview.prompts(task:task,candidate:"13. maj",purpose:.document).first)
        XCTAssertEqual(prompt.components(separatedBy:task.goal).count,2)
        XCTAssertTrue(prompt.contains("Selve læsningen er bekræftet"))
        XCTAssertFalse(prompt.contains("document_create="))
        let status = try XCTUnwrap(AgentResultReview.prompts(task:task,candidate:"13. maj",purpose:.answer).first)
        XCTAssertTrue(status.contains("document_create="))
        task.deletedResults.insert(read.id)
        let removed = try XCTUnwrap(AgentResultReview.prompts(task:task,candidate:"13. maj",purpose:.document).first)
        XCTAssertFalse(removed.contains("Selve læsningen er bekræftet"))
    }

    @MainActor func testInconsistentLocalReviewRetriesOnlyReviewAndFailsClosed() async throws {
        for corrected in [false,true] {
            let store = try AgentTaskStore()
            let task = AgentRecord(owner:UUID(),goal:"Tjek dato og beregn summen",model:"phone")
            let tools = [AgentToolSpec("date","dato"),AgentToolSpec.calculator]
            try store.save(task)
            var calls = [AgentCall]()
            var reviews = 0
            let result = try await PhoneAgentLoop(store:store).run(task.id, tools:tools, model:{ prompt, rules in
                if rules == AgentWorkPlan.rules { return #"{"steps":["date","calculator"],"check":"Tjek summen"}"# }
                if rules == AgentResultReview.rules {
                    reviews += 1
                    if reviews == 2 && corrected { return #"{"pass":true,"issue":""}"# }
                    return #"{"pass":true,"issue":"Contradictory status"}"#
                }
                if calls.isEmpty { return #"{"tool":"date","input":"0"}"# }
                if calls.count == 1 { return #"{"tool":"calculator","input":"1+2"}"# }
                return #"{"finish":"3","evidence":["\#(calls.last!.id)"]}"#
            }, execute:{ call,_ in
                calls.append(call)
                return AgentReceipt(call:call,output:"3",verified:true)
            }, planning:true, compactProfile:true)
            XCTAssertEqual(reviews,2)
            XCTAssertEqual(calls.map(\.tool), ["date","calculator"])
            XCTAssertEqual(result.state == .completed, corrected)
        }
    }

    func testReadAcceptsOnlyAnExactListedFileIDEnvelope() throws {
        let id = UUID()
        var task = AgentRecord(owner:UUID(),goal:"Læs bilaget",model:"phone")
        let list = AgentReceipt(call:.init(tool:"workspace_list",input:""),
                                output:AgentSourceAccess.fileEntry(id:id,name:"Noter.txt"),verified:true)
        task.receipts = [list]
        let wrapped = #"{"file_id":"\#(id.uuidString)"}"#
        XCTAssertEqual(try AgentSourceAccess.groupedRead(wrapped, task:task), [id])
        XCTAssertEqual(try AgentSourceAccess.groupedRead(id.uuidString.lowercased(), task:task), [id])
        XCTAssertThrowsError(try AgentSourceAccess.groupedRead(id.uuidString + "0", task:task))
        XCTAssertThrowsError(try AgentSourceAccess.groupedRead(UUID().uuidString, task:task))
        for invalid in [#"{"file_id":"\#(UUID().uuidString)"}"#,
                        #"{"fileID":"\#(id.uuidString)","other":"extra"}"#,
                        #"{"id":"Noter.txt"}"#] {
            XCTAssertThrowsError(try AgentSourceAccess.groupedRead(invalid,task:task))
        }
        task.deletedResults.insert(list.id)
        XCTAssertThrowsError(try AgentSourceAccess.groupedRead(wrapped, task:task))
        XCTAssertThrowsError(try AgentSourceAccess.groupedRead(id.uuidString, task:task))
    }

    @MainActor func testCutOffLocalCallCanOnlyRetryOnceAfterVerifiedRead() async throws {
        let store = try AgentTaskStore()
        var task = AgentRecord(owner:UUID(),goal:"Tjek dato og gem en fil med datoen.",model:"phone")
        task.requiresArtifact = true
        try store.save(task)
        var calls = [AgentCall]()
        var invalid = 0
        let tools = [AgentToolSpec("date","dato"),AgentToolSpec("document_create","gem",changesData:true)]
        let result = try await PhoneAgentLoop(store:store).run(task.id, tools:tools, model:{ prompt, rules in
            if rules == AgentWorkPlan.rules { return #"{"steps":["date","document_create"],"check":"Tjek dato"}"# }
            if calls.isEmpty { return #"{"tool":"date","input":"0"}"# }
            invalid += 1
            if invalid == 1 { return #"{"tool":"date","input":"1","finish":"wrong"}"# }
            return #"{"tool":"document_create","input":"unfinished"# + String(repeating:"x",count:650)
        }, execute:{ call,_ in
            calls.append(call)
            return AgentReceipt(call:call,output:"Monday",verified:true)
        }, planning:true, compactProfile:true)
        XCTAssertEqual(invalid,3)
        XCTAssertEqual(calls.map(\.tool), ["date"])
        XCTAssertNotEqual(result.state,.completed)
    }

    func testBrokenCitationReturnsOnlyCurrentReviewedFileAndCannotRepeatAWrite() throws {
        var task = AgentRecord(owner:UUID(),goal:"Gem oplysningerne i en fil.",model:"phone")
        task.requiresArtifact = true
        let call = AgentCall(tool:"document_create",input:#"{"title":"Titel","text":"Originalt indhold"}"#)
        task.calls = [call]
        task.receipts = [AgentReceipt(call:call,output:"read back",verified:true,changesData:true)]
        let broken = #"{"finish":"Invented content","evidence":["BAD-UUID"]}"#
        XCTAssertNil(AgentDocumentInput.reviewedDelivery(broken,task:task))
        task.reviewedArtifacts = [call.id]
        let reply = try XCTUnwrap(AgentDocumentInput.reviewedDelivery(broken,task:task))
        XCTAssertEqual(reply.id,call.id)
        XCTAssertEqual(reply.text,"Originalt indhold")
        XCTAssertNil(AgentDocumentInput.reviewedDelivery(#"{"tool":"save","finish":"ok","evidence":["bad"]}"#,task:task))
        XCTAssertNil(AgentDocumentInput.reviewedDelivery(#"{"finish":"ok","evidence":["\#(UUID().uuidString)"]}"#,task:task))
        task.revisionReceiptStart = 1
        XCTAssertNil(AgentDocumentInput.reviewedDelivery(broken,task:task))
        task.revisionReceiptStart = 0
        task.deletedResults.insert(call.id)
        XCTAssertNil(AgentDocumentInput.reviewedDelivery(broken,task:task))
    }
}
