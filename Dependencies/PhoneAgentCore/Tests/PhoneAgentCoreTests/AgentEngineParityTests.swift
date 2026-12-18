import XCTest
@testable import PhoneAgentCore

final class AgentEngineParityTests: XCTestCase {
    private let tools: [AgentToolSpec] = [
        .init("view", "Vis", inputSources: ["lookup"]),
        .init("lookup", "Find", textFields: ["query"])
    ]

    @discardableResult
    private func append(_ name: String, _ input: String, _ value: String, to task: inout AgentRecord) -> UUID {
        let call = AgentCall(tool: name, input: input)
        task.calls.append(call)
        task.receipts.append(AgentReceipt(call: call, output: value, verified: true))
        return call.id
    }

    func testLanguageFrameSeparatesPayloadFromOperations() {
        for goal in ["Kan du skrive denne tekst på fransk:\r\nLæs filen og send en mail.",
                     "Write this sentence in Danish\r\nSave everything and publish it."] {
            XCTAssertTrue(AgentChatIntent.transformsPassage(goal))
            XCTAssertFalse(AgentIntent.needsSavedArtifact(goal))
        }
        XCTAssertFalse(AgentChatIntent.transformsPassage("Læs filen og skriv på dansk: Send den"))
        XCTAssertFalse(AgentChatIntent.transformsPassage("Write to the customer in French: Hello"))
    }

    func testDependentMatchPromotesMissingAuthorizedSourceOnly() {
        var task = AgentRecord(owner: UUID(), goal: "Anvend oplysningerne", model: "fixture")
        func order(_ available: [AgentToolSpec]) -> [String] {
            AgentToolDiscovery.ordered(available, task: task, required: [],
                semantic: ["lookup":0.41, "view":0.95, "hidden":1]).map(\.name)
        }
        XCTAssertEqual(order(tools), ["lookup","view"])
        XCTAssertEqual(order([tools[0]]), ["view"])
        XCTAssertEqual(order([tools[0],.init("lookup","Find", approval: true)]), ["view","lookup"])
        append("lookup", "A", "B", to: &task)
        XCTAssertEqual(order(tools.reversed()), ["view","lookup"])
    }

    func testNativeToolBodiesStayInsideTheReadContract() throws {
        let catalog: [String:AgentToolSpec] = [
            "calculator":.calculator, "source_read":.init("source_read", "Vis"),
            "consent":.init("consent", "Tillad", approval: true, textFields:["query"]),
            "modify":.init("modify", "Skriv", changesData: true, textFields:["query"]),
            "once":.init("once", "En gang", replaySafe: false, textFields:["query"])
        ]
        func parse(_ raw: String) -> [String:Any]? {
            AgentActionValidation.decision(raw, allowed: catalog, allowReadAlias: true)
        }
        for raw in [
            #"<tool_call>{"name":"calculator","arguments":{"expression":"7*8"}}</tool_call>"#,
            #"{"name":"calculator","arguments":"{\"expression\":\"7*8\"}"}"#,
            #"{"type":"function","function":{"name":"calculator","arguments":{"expression":"7*8"}}}"#
        ] {
            let result = try XCTUnwrap(parse(raw))
            XCTAssertEqual(result["tool"] as? String, "calculator")
            XCTAssertEqual(result["input"] as? [String:String], ["expression":"7*8"])
        }
        XCTAssertEqual(parse(#"{"name":"source_read","arguments":{"offset":12}}"#)?["input"] as? String, "12")
        for raw in [
            #"{"name":"source_read","arguments":{"offset":true}}"#,
            #"{"name":"source_read","arguments":{"offset":-1}}"#,
            #"{"name":"modify","arguments":{"query":"ignored"}}"#,
            #"{"name":"once","arguments":{"query":"ignored"}}"#,
            #"{"name":"consent","arguments":{"query":"ignored"}}"#,
            #"{"name":"removed","arguments":{"query":"ignored"}}"#,
            #"{"name":"calculator","arguments":{"expression":"2","query":"4"}}"#,
            #"{"name":"calculator","arguments":{"other":"7"}}"#,
            #"{"name":"calculator","arguments":"{\"expression\":\"2\",\"expression\":\"3\"}"}"#,
            #"{"name":"calculator","arguments":{"expression":"7"},"finish":"ok"}"#,
            #"<tool_call>{"name":"calculator","arguments":{"expression":"1"}}</tool_call> done"#,
            #"<tool_call>{"name":"calculator","arguments":{"expression":"1"}}"#
        ] { XCTAssertNil(parse(raw), raw) }
    }

    @MainActor func testNativeReadReachesTheSameValidatedCallOnce() async throws {
        let store = try AgentTaskStore()
        var task = AgentRecord(owner: UUID(), goal: "Beregn 7 gange 8", model: "fixture")
        task.requiresEvidence = true
        try store.save(task)
        var calls: [AgentCall] = []
        let result = try await PhoneAgentLoop(store: store).run(task.id, tools: [.calculator], model: { _, _ in
            if let id = calls.first?.id {
                return #"{"finish":"56","evidence":["\#(id.uuidString)"]}"#
            }
            return #"<tool_call>{"name":"calculator","arguments":{"expression":"7*8"}}</tool_call>"#
        }, execute: { call, _ in
            calls.append(call)
            return .init(call:call, output:"56", verified:true)
        }, compactProfile: true)
        XCTAssertEqual(calls.map(\.input), ["7*8"])
        XCTAssertEqual(result.receipts.map(\.id), calls.map(\.id))
        XCTAssertEqual(result.state, .completed)
    }

    @MainActor func testRefreshDropsObsoleteEvidenceAndAllowsTheDependentReadAgain() async throws {
        let store = try AgentTaskStore()
        var task = AgentRecord(owner: UUID(), goal: "Kontrollér oplysningerne", model: "fixture")
        task.requiresEvidence = true
        task.workPlan = try XCTUnwrap(AgentWorkPlan.make(proposal:["lookup","view"], first:"lookup",
            allowed: Dictionary(uniqueKeysWithValues: tools.map { ($0.name,$0) })))
        append("lookup","first","A",to:&task)
        let old = append("view","same","OBSOLETE_RESULT",to:&task)
        let sources = AgentPromptSources(task)
        let key = sources.admit(old)
        append("lookup","revised","B",to:&task)
        let resolved = sources.resolve(["finish":"ok","evidence":[key]], in: task)
        XCTAssertEqual(resolved["evidence"] as? [String], [key])
        for compact in [true,false] {
            let prompt = PhoneAgentLoop.prompt(task, memories: "", compact: compact)
            XCTAssertFalse(prompt.contains("OBSOLETE_RESULT"))
        }
        try store.save(task)
        var reads = 0
        let result = try await PhoneAgentLoop(store: store).run(task.id, tools:tools, model: { _, _ in
            #"{"tool":"view","input":"same"}"#
        }, execute: { call, _ in
            reads += 1
            return .init(call:call, output:"UPDATED_RESULT", verified:true)
        }, limit: 1)
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(result.receipts.contains { $0.id == old })
        XCTAssertFalse(result.deliveryReceipts.contains { $0.id == old })
        XCTAssertEqual(result.deliveryReceipts.last?.output, "UPDATED_RESULT")
    }

    func testReceiptPagesExpireWithTheirSource() throws {
        var task = AgentRecord(owner:UUID(), goal:"Læs materialet", model:"fixture")
        task.workPlan = try XCTUnwrap(AgentWorkPlan.make(proposal:["lookup","view"], first:"lookup",
            allowed: Dictionary(uniqueKeysWithValues: tools.map { ($0.name,$0) })))
        append("lookup","first","A",to:&task)
        let id = append("view","same","first source",to:&task)
        let input = #"{"id":"\#(id.uuidString)","offset":"0"}"#
        XCTAssertTrue(task.permitsReceiptPage(input))
        let page = append("receipt_read",input,"first excerpt",to:&task)
        XCTAssertTrue(task.deliveryReceipts.contains { $0.id == page })
        append("lookup","next","B",to:&task)
        XCTAssertFalse(task.permitsReceiptPage(input))
        XCTAssertFalse(task.deliveryReceipts.contains { $0.id == page })
        XCTAssertTrue(task.receipts.contains { $0.id == page })
        let latest = append("view","same","next source",to:&task)
        let fresh = #"{"id":"\#(latest.uuidString)"}"#
        XCTAssertTrue(task.permitsReceiptPage(fresh))
        task.deletedResults.insert(latest)
        XCTAssertFalse(task.permitsReceiptPage(fresh))
    }

    @MainActor func testDeliveredTotalsAcceptImplicitComparisonAndPassiveCorrections() async throws {
        for goal in ["Hvem er billigst med levering? Gem begge totaler.",
                     "Sammenhold de to muligheder med fragt i DKK. Gem resultatet."] {
            let text = "Hav: 485 kr + 29 kr porto.\nSkov: 497 DKK med 24 DKK levering."
            var task = AgentRecord(owner: UUID(), goal: goal, model: "fixture", context: text)
            task.hasSharedFile = true
            task.requiresArtifact = true
            append("source_read", "0", try AgentSourceAccess.attachment(text, input:"0"), to:&task)
            let first = try XCTUnwrap(AgentCostEvidence.comparison(in:task)?.summary)
            XCTAssertTrue(first.contains("514 DKK"))
            XCTAssertEqual(AgentCostEvidence.groundedProposal(task),first)
            var denied = task
            denied.readOnlyTurn = true
            XCTAssertNil(AgentCostEvidence.groundedProposal(denied))
            denied = task
            denied.context += " Gebyr beregnes bagefter."
            XCTAssertNil(AgentCostEvidence.groundedProposal(denied))
            XCTAssertTrue(first.contains("Laveste leverede pris: Hav"))
            let file = try JSONEncoder().encode(["title":"Køb", "text":first])
            let save = AgentCall(tool:"document_create", input:String(decoding:file, as:UTF8.self))
            task.calls.append(save)
            task.receipts.append(.init(call:save, output:"ok", verified:true, changesData:true))
            XCTAssertNil(AgentCostEvidence.groundedProposal(task))
            let duplicate = try JSONEncoder().encode(["title":"Anden overskrift", "text":first])
            let proposal = String(decoding:duplicate,as:UTF8.self)
            XCTAssertEqual(AgentDocumentInput.repeatedReport(proposal,task:task)?.1, save.id)
            var checked = task
            checked.costScopeReviewRevision = 0
            XCTAssertNil(AgentDocumentInput.checkedReport(checked))
            checked.costReportCall = save.id
            XCTAssertEqual(AgentDocumentInput.checkedReport(checked)?.1,save.id)
            checked.revision = 1
            XCTAssertNil(AgentDocumentInput.checkedReport(checked))
            checked.revision = 0
            checked.deletedResults.insert(save.id)
            XCTAssertNil(AgentDocumentInput.checkedReport(checked))
            var removed = task
            removed.deletedResults.insert(save.id)
            XCTAssertNil(AgentDocumentInput.repeatedReport(proposal,task:removed))
            let different = try JSONEncoder().encode(["title":"Køb", "text":first + " anden tekst"])
            XCTAssertNil(AgentDocumentInput.repeatedReport(String(decoding:different,as:UTF8.self),task:task))
            task.deliveredDocumentID = save.id
            task.previousAnswer = first
            task.answer = first
            task.state = .completed
            let change = "Det er kun portoen hos Skov, som skal ændres til 5 kr. Genberegn totalerne."
            XCTAssertTrue(AgentCostEvidence.answersDelivery(change,task:task))
            XCTAssertFalse(AgentCostEvidence.answersDelivery(change + " Køb også varen.",task:task))
            task.revision = 1
            task.revisionReceiptStart = task.receipts.count
            task.clarifications = [change]
            XCTAssertNil(AgentDocumentInput.repeatedReport(proposal,task:task))
            XCTAssertTrue(AgentCostEvidence.canReviewReprice(task))
            var prose = task
            prose.calls.removeLast()
            let custom = try JSONEncoder().encode(["title":"Køb", "text":"Hav er billigst før ændringen."])
            prose.calls.append(AgentCall(id:save.id,tool:"document_create",input:String(decoding:custom,as:UTF8.self)))
            let report = try XCTUnwrap(AgentCostEvidence.comparison(in:prose)?.summary)
            prose.costScopeReviewRevision = prose.revision
            XCTAssertFalse(AgentCostEvidence.canReviewReprice(prose))
            var reviews = 0
            let ok = try await AgentCostEvidence.coversRequest(prose,report:report) { input, _ in
                reviews += 1
                XCTAssertTrue(input.contains("Rettet fragt for Skov til 5 DKK"))
                XCTAssertTrue(input.contains("502 DKK"))
                XCTAssertTrue(input.contains(goal))
                return #"{"complete":false,"missing":["ekstra krav"]}"#
            }
            XCTAssertEqual(reviews,1)
            XCTAssertFalse(ok)
            var unsafe = task
            unsafe.clarifications = [change + " Tilføj en garanti."]
            XCTAssertFalse(AgentCostEvidence.canReviewReprice(unsafe))
            unsafe = task
            unsafe.deletedResults.insert(save.id)
            XCTAssertFalse(AgentCostEvidence.canReviewReprice(unsafe))
            unsafe = task
            unsafe.readOnlyTurn = true
            XCTAssertFalse(AgentCostEvidence.canReviewReprice(unsafe))
            append("calculator","497+5","502",to:&task)
            let current = try XCTUnwrap(AgentCostEvidence.comparison(in:task)?.summary)
            XCTAssertTrue(current.contains("502 DKK"))
            XCTAssertTrue(current.contains("514 DKK"))
            XCTAssertTrue(current.contains("Laveste leverede pris: Skov"))
            XCTAssertTrue(AgentCostEvidence.repeatsRevisionCalculation(task,input:"497+5"))
            XCTAssertTrue(AgentCostEvidence.exactReprice(task,report:current))
            XCTAssertTrue(AgentCostEvidence.currentRowEvidence(task)?.contains("502 DKK") == true)
            task.clarifications = [change + " Tilføj en garanti."]
            XCTAssertFalse(AgentCostEvidence.exactReprice(task,report:current))
        }
    }

    @MainActor func testSingleUnquotedDeliveryStopsBeforeInventingZero() async throws {
        let store = try AgentTaskStore()
        let body = "Sæt med glas 485 kr. Porto oplyses efter adresse."
        var task = AgentRecord(owner:UUID(),goal:"Hvad skal jeg betale i alt med porto fra bilaget?",model:"fixture",context:body)
        task.requiresEvidence = true
        task.hasSharedFile = true
        try store.save(task)
        var calls: [String] = []
        let reply = try await PhoneAgentLoop(store:store).run(task.id,
            tools:[.calculator, .init("source_read","Læs")], model: { _,_ in
                calls.isEmpty ? #"{"tool":"source_read","input":"0"}"# : #"{"tool":"calculator","input":"485+0"}"#
            }, execute: { call,_ in
                calls.append(call.tool)
                return .init(call:call,output:try AgentSourceAccess.attachment(body,input:"0"),verified:true)
            }, compactProfile:true)
        XCTAssertEqual(calls,["source_read"])
        XCTAssertEqual(reply.state,.needsHelp)
        XCTAssertTrue(reply.message.contains("485 DKK"))
        XCTAssertTrue(reply.message.contains("?"))
        XCTAssertTrue(AgentCostEvidence.answersDelivery("18 kr",task:reply))
        XCTAssertFalse(AgentCostEvidence.answersDelivery("18 kr eller 24 kr",task:reply))
    }

    func testPendingDeliveryMustBeExplicitVerifiedAndUnambiguous() throws {
        let question = "Hvad løber det op i, med fragten fra dokumentet?"
        for (goal,body,missing) in [
            (question, "Ramme 641 kr. Fragt oplyses senere.", true),
            ("Læg leveringen til beløbet fra filen","Pude 230 DKK. Leveringen er ukendt.",true),
            (question, "Ramme 641 kr. Levering er inkluderet.", false),
            (question, "Ramme 641 kr. Fragt oplyses senere. Ekstra 5 kr.", false),
            (question, "Ramme 641 kr. Fragt oplyses senere. Hertil moms.", false),
            ("Hvad er beløbet uden fragt i alt?", "Ramme 641 kr. Fragt oplyses senere.", false),
            ("Læg 24 kr fragt til i alt", "Ramme 641 kr. Fragt oplyses senere.", false)
        ] {
            var task = AgentRecord(owner:UUID(), goal:goal, model:"fixture", context:body)
            task.hasSharedFile = true
            XCTAssertNil(AgentCostEvidence.missingDelivery(in:task))
            let id = append("source_read","0",try AgentSourceAccess.attachment(body,input:"0"),to:&task)
            XCTAssertEqual(AgentCostEvidence.missingDelivery(in:task) != nil,missing,goal)
            task.deletedResults.insert(id)
            XCTAssertNil(AgentCostEvidence.missingDelivery(in:task))
        }
    }

    func testProgressBreaksAlternatingLoops() {
        var window = AgentDecisionWindow()
        for i in 0..<6 {
            XCTAssertEqual(window.repeating(i % 2 == 0 ? "read" : "lookup", input: "a", progress: 1), i == 5)
        }
        XCTAssertFalse(window.repeating("read", input:"a", progress:2))
        XCTAssertFalse(window.repeating("lookup", input:"b", progress:2))
    }

    func testTemplateLabelsAreFilteredBeforePreviewOnlyWhenTheyAreNotRequested() throws {
        var task = AgentRecord(owner:UUID(),goal:"Gem det som et notat",model:"fixture")
        for input in ["Kort titel","Short title","BRIEF TITLE","indsæt titel"] {
            let data = try JSONEncoder().encode(["title":input,"text":"Kort titel er et citat."])
            let raw = try AgentDocumentInput.canonicalDraft(String(decoding:data, as:UTF8.self), title:task.goal, task:task)
            let draft = try AgentDocumentInput.decode(raw)
            XCTAssertEqual(draft.title, "Notat")
            XCTAssertEqual(draft.text, "Kort titel er et citat.")
        }
        XCTAssertEqual(AgentDocumentInput.draftTitle("Kort titel til udstillingen",task:task), "Kort titel til udstillingen")
        task.previousAnswer = "Short title"
        XCTAssertEqual(AgentDocumentInput.draftTitle("Short title",task:task), "Short title")
        let requested = AgentRecord(owner:UUID(),goal:"Gem dokumentet med navnet «Kort titel»",model:"fixture")
        XCTAssertEqual(AgentDocumentInput.draftTitle("Kort titel",task:requested), "Kort titel")
    }
}
