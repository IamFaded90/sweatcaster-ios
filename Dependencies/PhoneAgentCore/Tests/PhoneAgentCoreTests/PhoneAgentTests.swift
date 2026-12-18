import Foundation
import XCTest
@testable import PhoneAgentCore

@MainActor final class PhoneAgentTests: XCTestCase {
    private let owner = UUID()
    private func setup() throws -> (AgentTaskStore, PhoneAgentLoop, AgentRecord) {
        let store = try AgentTaskStore()
        let task = AgentRecord(owner: owner, goal: "Beregn og gem en plan", model: "local")
        try store.save(task)
        return (store, PhoneAgentLoop(store: store), task)
    }
    private func finish(_ task: AgentRecord) -> String {
        let ids = task.receipts.filter(\.verified).map { "\"\($0.id)\"" }.joined(separator: ",")
        return "{\"finish\":\"Resultatet er gemt\",\"evidence\":[\(ids)]}"
    }
    func testRealFileWorkflowBeyondThreeSteps() async throws {
        let (store, loop, task) = try setup()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var index = 0
        let done = try await loop.run(task.id, tools: [.init("save", "Save", changesData: true)], model: { _, _ in
            index += 1
            return index <= 5 ? "{\"tool\":\"save\",\"input\":\"\(index)\"}" : self.finish(try store.load(task.id))
        }, execute: { call, _ in
            let file = folder.appendingPathComponent(call.id.uuidString)
            try Data(call.input.utf8).write(to: file)
            let read = try String(contentsOf: file, encoding: .utf8)
            return .init(call: call, output: read, verified: read == call.input, changesData: true)
        })
        XCTAssertEqual(done.state, .completed); XCTAssertTrue(done.resultsChecked)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 5)
        XCTAssertEqual(done.receipts.count, 5)
    }
    func testScopedMethodRequiresItsActualSourcesBeforeApprovalAndDelivery() async throws {
        let (store, loop, task) = try setup()
        let specs = [AgentToolSpec("source_read", "Kilde"), .init("calculator", "Regnemaskine"),
                     .init("create_page", "Opret side", changesData: true, approval: true)]
        var invocation = 0
        let model: PhoneAgentLoop.Model = { _, _ in
            invocation += 1
            switch invocation {
            case 1: return #"{"tool":"source_read","input":"0"}"#
            case 2, 5: return #"{"tool":"create_page","input":"test"}"#
            case 4: return #"{"tool":"calculator","input":"2+2"}"#
            default: return self.finish(try store.load(task.id))
            }
        }
        let execute: PhoneAgentLoop.Execute = { call, _ in
            .init(call: call, output: "Fiktivt svar", verified: true, changesData: call.tool == "create_page")
        }
        let required = Set(["source_read", "calculator"])
        let waiting = try await loop.run(task.id, tools: specs, model: model, execute: execute, requiredReads: required)
        XCTAssertEqual(waiting.state, .awaitingApproval)
        XCTAssertEqual(invocation, 5)
        XCTAssertEqual(waiting.calls.map(\.tool), ["source_read", "calculator"])
        try loop.approve(task.id, callID: XCTUnwrap(waiting.pending).id)
        let completed = try await loop.run(task.id, tools: specs, model: model, execute: execute, requiredReads: required)
        XCTAssertEqual(completed.state, .completed)
        XCTAssertEqual(completed.calls.map(\.tool), ["source_read", "calculator", "create_page"])
    }

    func testMissingDeletedAndEarlierReceiptsCannotCompleteMethod() async throws {
        let (store, loop, original) = try setup()
        var task = original
        let old = AgentCall(tool: "calendar_list", input: "0")
        let removed = AgentCall(tool: "calendar_list", input: "1")
        task.receipts = [old, removed].map { .init(call: $0, output: "Fiktivt svar", verified: true) }
        task.revisionReceiptStart = 1
        task.deletedResults.insert(removed.id)
        try store.save(task)
        let incomplete = try await loop.run(task.id, tools: [.init("calendar_list", "Kalender")],
            model: { _, _ in self.finish(task) }, execute: { _, _ in throw PhoneAgentError.missing }, requiredReads: ["calendar_list"])
        XCTAssertTrue(incomplete.answer.isEmpty)
        XCTAssertEqual(incomplete.state, .needsHelp)
        XCTAssertTrue(incomplete.message.contains("Kalender"))
    }

    func testApprovalBoundToExactCallAndNoWriteBeforeApproval() async throws {
        let (store, loop, task) = try setup()
        let spec = [AgentToolSpec("calendar", "Add", changesData: true, approval: true)]
        var count = 0
        let model: PhoneAgentLoop.Model = { _, _ in
            let value = try store.load(task.id)
            return value.receipts.isEmpty ? "{\"tool\":\"calendar\",\"input\":\"tomorrow\"}" : self.finish(value)
        }
        let execute: PhoneAgentLoop.Execute = { call, _ in count += 1; return .init(call: call, output: "read back", verified: true, changesData: true) }
        let waiting = try await loop.run(task.id, tools: spec, model: model, execute: execute)
        XCTAssertEqual(waiting.state, .awaitingApproval); XCTAssertEqual(count, 0)
        XCTAssertThrowsError(try loop.approve(task.id, callID: UUID()))
        try loop.approve(task.id, callID: XCTUnwrap(waiting.pending).id)
        let done = try await loop.run(task.id, tools: spec, model: model, execute: execute)
        XCTAssertEqual(done.state, .completed); XCTAssertEqual(count, 1)
    }
    func testCrashRecoveryReusesSameOperationID() async throws {
        let (store, loop, original) = try setup()
        var task = original
        let call = AgentCall(tool: "save", input: "kept")
        task.state = .running; task.pending = call; task.executing = true
        try store.save(task); try store.recover()
        XCTAssertEqual(try store.load(task.id).state, .paused)
        var observed: UUID?
        let done = try await loop.run(task.id, tools: [.init("save", "save", changesData: true)], model: { _, _ in self.finish(try store.load(task.id)) }, execute: { request, _ in
            observed = request.id; return .init(call: request, output: "existing file reread", verified: true, changesData: true)
        })
        XCTAssertEqual(observed, call.id); XCTAssertEqual(done.state, .completed)
    }
    func testUnknownExternalWriteIsNeverReplayed() async throws {
        let (store, loop, original) = try setup()
        var task = original; task.pending = .init(tool: "send", input: "mail"); task.executing = true
        try store.save(task)
        var count = 0
        let result = try await loop.run(task.id, tools: [.init("send", "send", changesData: true, replaySafe: false)], model: { _, _ in XCTFail("No inference before recovery"); return "" }, execute: { call, _ in
            count += 1; return .init(call: call, output: "", verified: false, changesData: true)
        })
        XCTAssertEqual(result.state, .needsHelp); XCTAssertEqual(count, 0)
    }
    func testFabricatedEvidenceCannotFinish() async throws {
        let (_, loop, task) = try setup()
        let result = try await loop.run(task.id, tools: [], model: { _, _ in "{\"finish\":\"Done\",\"evidence\":[\"\(UUID())\"]}" }, execute: { _, _ in throw PhoneAgentError.missing }, limit: 3)
        XCTAssertEqual(result.state, .paused); XCTAssertTrue(result.answer.isEmpty)
    }
    func testFreshWeatherNeedsAWebReceiptRatherThanAnUnrelatedToolResult() async throws {
        let store = try AgentTaskStore()
        let task = AgentRecord(owner: owner, goal: "Regner det i Aalborg i eftermiddag?", model: "fixture")
        try store.save(task)
        var steps = 0
        var calls: [String] = []
        let result = try await PhoneAgentLoop(store: store).run(task.id,
            tools: [.init("calculator", "Regn"), .init("web_search", "Læs offentlig kilde")], model: { _, _ in
                steps += 1
                switch steps {
                case 1: return #"{"tool":"calculator","input":"2+2"}"#
                case 3: return #"{"tool":"web_search","input":"regner aalborg i eftermiddag"}"#
                default:
                    let receipt = try XCTUnwrap(store.load(task.id).receipts.last)
                    return "{\"finish\":\"Fiktiv prognose\",\"evidence\":[\"\(receipt.id)\"]}"
                }
            }, execute: { call, _ in
                calls.append(call.tool)
                return .init(call: call, output: "Fiktive testdata", verified: true, changesData: false)
            })
        XCTAssertEqual(steps, 4)
        XCTAssertEqual(calls, ["calculator", "web_search"])
        XCTAssertEqual(result.state, .completed)
    }
    func testFailedWriteNotReportedAsDone() async throws {
        let (store, loop, task) = try setup()
        var index = 0
        let result = try await loop.run(task.id, tools: [.init("save", "Save", changesData: true)], model: { _, _ in
            index += 1
            return index == 1 ? "{\"tool\":\"save\",\"input\":\"x\"}" : self.finish(try store.load(task.id))
        }, execute: { call, _ in .init(call: call, output: "file mismatch", verified: false, changesData: true) }, limit: 3)
        XCTAssertNotEqual(result.state, .completed)
    }
    func testInterruptedReadPersistsCheckpoint() async throws {
        let (store, loop, task) = try setup()
        let result = try await loop.run(task.id, tools: [.init("read", "Read")], model: { _, _ in "{\"tool\":\"read\",\"input\":\"x\"}" }, execute: { _, _ in throw CancellationError() })
        XCTAssertEqual(result.state, .paused); XCTAssertEqual(try store.load(task.id).pending?.tool, "read")
    }
    func testGRDBReopenAndDeleteCascadesLogsAndMemory() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let task = AgentRecord(owner: owner, goal: "Husk te", model: "local")
        do {
            let store = try AgentTaskStore(path: url.path)
            try store.save(task, events: [.init("STATE_SNAPSHOT", task: task)])
            try store.remember(.init(id: UUID(), taskID: task.id, text: "Jeg drikker te"))
        }
        let reopened = try AgentTaskStore(path: url.path)
        XCTAssertEqual(try reopened.load(task.id).goal, task.goal)
        XCTAssertEqual(try reopened.memories(query: "drikker").count, 1)
        XCTAssertEqual(try reopened.events(task.id).count, 1)
        try reopened.delete(task.id)
        XCTAssertTrue(try reopened.memories().isEmpty); XCTAssertTrue(try reopened.events(task.id).isEmpty)
        XCTAssertThrowsError(try reopened.load(task.id))
    }
    func testMalformedModelDoesNotRunTools() async throws {
        let (_, loop, task) = try setup()
        let result = try await loop.run(task.id, tools: [], model: { _, _ in "Done!" }, execute: { _, _ in XCTFail(); throw PhoneAgentError.missing })
        XCTAssertEqual(result.state, .paused); XCTAssertTrue(result.receipts.isEmpty)
    }
    func testModelFailureKeepsVerifiedWorkAndResumesWithoutRepeatingIt() async throws {
        let (store, loop, task) = try setup()
        let spec = [AgentToolSpec("read", "Read a source")]
        var requests = 0
        var reads = 0
        let paused = try await loop.run(task.id, tools: spec, model: { _, _ in
            requests += 1
            if requests == 1 { return #"{"tool":"read","input":"offer"}"# }
            throw URLError(.timedOut)
        }, execute: { call, _ in
            reads += 1
            return .init(call: call, output: "Prisen er 42 kr.", verified: true)
        })
        XCTAssertEqual(paused.state, .paused)
        XCTAssertTrue(paused.message.contains("kontrollerede delresultater er gemt"))
        XCTAssertEqual(reads, 1)
        let saved = try store.load(task.id, owner: task.owner)
        let receipt = try XCTUnwrap(saved.receipts.first)
        XCTAssertTrue(receipt.verified)
        let resumed = try await loop.run(task.id, tools: spec, model: { _, _ in
            "{\"finish\":\"Prisen er 42 kr.\",\"evidence\":[\"\(receipt.id)\"]}"
        }, execute: { _, _ in XCTFail("No completed step replay"); throw PhoneAgentError.missing })
        XCTAssertEqual(resumed.id, task.id)
        XCTAssertEqual(resumed.state, .completed)
        XCTAssertEqual(resumed.receipts.map(\.id), [receipt.id])
    }

    func testMobileLLMUTF8BudgetRetainsUserRequirementsWithMultilingualSources() throws {
        XCTAssertEqual(PhoneAgentLoop.estimatedContextTokens(utf8Bytes: 0), 0)
        XCTAssertEqual(PhoneAgentLoop.estimatedContextTokens(utf8Bytes: 24), 9)
        XCTAssertGreaterThan(PhoneAgentLoop.estimatedContextTokens(utf8Bytes: UInt64("日本語".utf8.count)),
                             PhoneAgentLoop.estimatedContextTokens(utf8Bytes: UInt64("abc".utf8.count)))
        let (_, _, task) = try setup()
        var long = task
        long.clarifications = ["Vis DKK.", "Regn fragt med."]
        for _ in 0..<10 {
            let call = AgentCall(tool: "source_read", input: "")
            long.receipts.append(.init(call: call, output: String(repeating: "日本語", count: 410), verified: true))
        }
        let prompt = PhoneAgentLoop.prompt(long, memories: "", compact: true)
        XCTAssertLessThanOrEqual(prompt.utf8.count, 6_400)
        XCTAssertTrue(prompt.contains(try XCTUnwrap(long.receipts.last).id.uuidString))
        XCTAssertTrue(prompt.contains("日本語"))
        XCTAssertTrue(prompt.contains("Vis DKK."))
        XCTAssertTrue(prompt.contains("LATEST USER MESSAGE (overrides earlier values): Regn fragt med."))
    }

    func testPiSteeringWaitsForVerifiedStepButSkipsTheNextTool() async throws {
        for arrivesDuringInference in [true, false] {
            let (store, loop, task) = try setup()
            var waiting = false
            var executions = 0
            let paused = try await loop.run(task.id, tools: [.init("read", "Læs")], model: { _, _ in
                if arrivesDuringInference { waiting = true }
                return #"{"tool":"read","input":"offer"}"#
            }, execute: { call, _ in
                executions += 1
                waiting = true
                return .init(call: call, output: "42 DKK", verified: true)
            }, steeringPending: { waiting })
            XCTAssertEqual(paused.state, .paused)
            XCTAssertTrue(paused.message.contains("nye rettelse"))
            XCTAssertEqual(executions, arrivesDuringInference ? 0 : 1)
            XCTAssertEqual(paused.receipts.count, executions)
            let revised = try store.revise(task.id, owner: task.owner, message: "Kun automatgear.", expected: paused)
            XCTAssertEqual(revised.id, task.id)
            XCTAssertEqual(revised.receipts, paused.receipts)
        }
    }

    func testPhoneClawExplicitExplanationIsBoundToCurrentResultWithoutTools() async throws {
        let (store, loop, task) = try setup()
        var delivered = task
        delivered.state = .completed
        delivered.answer = "Aster er billigst, når fragt er 25 kr."
        delivered.deliveredDocumentID = UUID()
        try store.save(delivered)
        let request = "Forklar dit sidste svar."
        let forced = try XCTUnwrap(AgentContinuation.explicitExplanation(request, previous: delivered, hasSharedMaterial: false))
        XCTAssertEqual(forced.relation, .inspect)
        XCTAssertNil(AgentContinuation.explicitExplanation(request, previous: delivered, hasSharedMaterial: true))
        XCTAssertNil(AgentContinuation.explicitExplanation("Forklar resultatet og søg igen", previous: delivered, hasSharedMaterial: false))
        let same = try store.revise(task.id, owner: task.owner, message: request, inspection: true, contextOnly: true, expected: delivered)
        XCTAssertEqual(same.id, delivered.id)
        XCTAssertEqual(same.previousAnswer, delivered.answer)
        XCTAssertEqual(same.deliveredDocumentID, delivered.deliveredDocumentID)
        var inference = 0
        let result = try await loop.run(task.id, tools: [.init("web_search", "Lookup"), .init("send", "Send", changesData: true)],
            model: { prompt, _ in
                inference += 1
                XCTAssertTrue(prompt.contains(delivered.answer))
                return inference == 1 ? #"{"tool":"web_search","input":"offer"}"# : #"{"finish":"Fragt på 25 kr. er medregnet.","evidence":[]}"#
            }, execute: { _, _ in XCTFail("An explicit explanation must not use a tool"); throw PhoneAgentError.missing })
        XCTAssertEqual(result.state, .completed)
        XCTAssertEqual(result.deliveredDocumentID, delivered.deliveredDocumentID)
        XCTAssertTrue(result.calls.isEmpty)
    }

    func testPocketPalInlineToolErrorDistinguishesUnverifiedResults() throws {
        let call = AgentCall(tool: "document_create", input: "")
        let uncertain = AgentReceipt(call: call, output: "Ingen kvittering", verified: false, changesData: true)
        let block = try XCTUnwrap(uncertain.inlineToolError(title: "Gem dokument"))
        XCTAssertEqual(block.heading, "Udfaldet er ikke bekræftet: Gem dokument")
        XCTAssertEqual(block.detail, "Ingen kvittering")
        XCTAssertNil(uncertain.inlineToolError(title: " "))
        let withoutDetail = AgentReceipt(call: call, output: " ", verified: false)
        XCTAssertNotNil(withoutDetail.inlineToolError(title: "Læs fil"))
        XCTAssertNil(withoutDetail.inlineToolError(title: "Læs fil")?.detail)
        let confirmed = AgentReceipt(call: call, output: "Gemning kontrolleret", verified: true, changesData: true)
        XCTAssertNil(confirmed.inlineToolError(title: "Gem dokument"))
    }

    func testContextOverflowRetriesOnlyInferenceOnceWithoutDroppingRequirements() async throws {
        for retrySucceeds in [true, false] {
            let (store, loop, task) = try setup()
            var prior = AgentRecord(id: task.id, owner: task.owner, goal: "Forklar planen. Behold [KRAV: DKK].",
                model: task.model, context: String(repeating: "supplerende materiale ", count: 260))
            prior.requiresEvidence = false
            try store.save(prior)
            var seen: [String] = []
            let result = try await loop.run(task.id, tools: [], model: { prompt, _ in
                seen.append(prompt)
                if seen.count == 1 || !retrySucceeds { throw PhoneAgentContextError.tooLong }
                return #"{"finish":"Planen er i DKK.","evidence":[]}"#
            }, execute: { _, _ in XCTFail("No tools during inference recovery"); throw PhoneAgentError.missing })
            XCTAssertEqual(seen.count, 2)
            XCTAssertTrue(seen.allSatisfy { $0.contains("[KRAV: DKK]") })
            XCTAssertLessThan(seen[1].unicodeScalars.count, seen[0].unicodeScalars.count)
            XCTAssertEqual(result.state, retrySucceeds ? .completed : .paused)
        }
    }

    func testLongContextKeepsLatestVerifiedSourceEvenAfterFailedRead() throws {
        let (_, _, task) = try setup()
        var long = task
        long.context = String(repeating: "gammel kontekst ", count: 1000)
        long.clarifications = ["Kun tilbud i DKK.", "Regn fragt med."]
        for _ in 0..<8 {
            let call = AgentCall(tool: "calculator", input: String(repeating: "123+", count: 90))
            long.calls.append(call)
            long.receipts.append(.init(call: call, output: String(repeating: "123 ", count: 300), verified: true))
        }
        let source = AgentCall(tool: "source_read", input: "tilbud")
        let older = long.receipts[0].id
        long.calls.append(source)
        long.receipts.append(.init(call: source, output: String(repeating: "side ", count: 350) + "AKTUEL DOKUMENTERET FRAGT: 25 DKK", verified: true))
        let failed = AgentCall(tool: "web_read", input: "test")
        long.calls.append(failed)
        long.receipts.append(.init(call: failed, output: "Simuleret fejl i web-opslag.", verified: false))
        let prompt = PhoneAgentLoop.prompt(long, memories: "")
        XCTAssertLessThanOrEqual(prompt.unicodeScalars.count, 9500)
        XCTAssertTrue(prompt.contains("AKTUEL DOKUMENTERET FRAGT: 25 DKK"))
        XCTAssertTrue(prompt.contains("Simuleret fejl i web-opslag."))
        XCTAssertTrue(prompt.contains("Kun tilbud i DKK."))
        XCTAssertTrue(prompt.contains("LATEST USER MESSAGE (overrides earlier values): Regn fragt med."))
        if let old = prompt.range(of: older.uuidString), let page = prompt.range(of: source.id.uuidString) {
            XCTAssertLessThan(old.lowerBound, page.lowerBound)
        }
    }

    func testMidRunCorrectionPreservesReceiptsAndRejectsAnUncertainWrite() throws {
        let (store, _, task) = try setup()
        var stopped = task
        stopped.state = .paused
        let read = AgentCall(tool: "read", input: "offer")
        stopped.receipts = [.init(call: read, output: "42", verified: true)]
        stopped.pending = .init(tool: "send", input: "draft")
        stopped.executing = true
        try store.save(stopped)
        XCTAssertThrowsError(try store.revise(task.id, owner: owner, message: "Kun automatgear.", expected: stopped))
        XCTAssertEqual(try store.load(task.id, owner: owner).pending?.id, stopped.pending?.id)
        stopped.executing = false
        try store.save(stopped)
        let revised = try store.revise(task.id, owner: owner, message: "Kun automatgear.", expected: stopped)
        XCTAssertEqual(revised.id, task.id)
        XCTAssertEqual(revised.receipts.map(\.id), stopped.receipts.map(\.id))
        XCTAssertNil(revised.pending)
        XCTAssertTrue(revised.userRequest.contains("Kun automatgear."))
    }

    func testExplicitShorteningKeepsTaskAndDoesNotInterpretMixedRequests() throws {
        let (_, _, task) = try setup()
        var delivered = task
        delivered.state = .completed
        delivered.answer = "Aftalen er torsdag kl. 16.30. Intet sendes uden godkendelse."
        for message in ["Gør den kortere.", "Gør svaret kortere!", "make it shorter"] {
            let decision = try XCTUnwrap(AgentContinuation.explicitShortening(message, previous: delivered, hasSharedMaterial: false))
            XCTAssertEqual(decision.relation, .revise)
            XCTAssertEqual(decision.edit, .shorten)
            let revised = try AgentContinuation.revised(delivered, owner: delivered.owner, message: message, edit: decision.edit)
            XCTAssertEqual(revised.id, delivered.id)
            XCTAssertEqual(revised.previousAnswer, delivered.answer)
            XCTAssertEqual(revised.editKind, .shorten)
            XCTAssertNil(AgentContinuation.explicitShortening(message, previous: delivered, hasSharedMaterial: true))
            XCTAssertNil(AgentContinuation.explicitShortening(message, previous: task, hasSharedMaterial: false))
        }
        XCTAssertNil(AgentContinuation.explicitShortening("Gør den kortere og send den", previous: delivered, hasSharedMaterial: false))
    }

    func testOnlyStandaloneGreetingsBypassPreviousTaskClassification() {
        for message in ["Hej", "  HEJ!  ", "Hej med dig", "Godmorgen! Hvordan går det?", "Hello.", "Hej 👋", "Tak for hjælpen!"] {
            XCTAssertTrue(AgentContinuation.isIndependentGreeting(message, hasSharedMaterial: false), message)
            XCTAssertFalse(AgentContinuation.isIndependentGreeting(message, hasSharedMaterial: true), message)
        }
        for message in ["Hej, fortsæt", "Hej! Find det billigste tilbud", "Hvad skete der?",
                        "Hej, er den færdig?", "Hej https://example.test", "Tak. Gem den.", ""] {
            XCTAssertFalse(AgentContinuation.isIndependentGreeting(message, hasSharedMaterial: false), message)
        }
    }

    func testPlainConversationIsNotLabelledVerified() async throws {
        let (store, loop, original) = try setup()
        var task = original; task.requiresEvidence = false; try store.save(task)
        let result = try await loop.run(task.id, tools: [.init("calculator", "Calculate"), .init("source_read", "Read a source")],
            model: { _, _ in "{\"finish\":\"Hej\",\"evidence\":[]}" }, execute: { _, _ in XCTFail("Conversation must not execute a tool"); throw PhoneAgentError.missing })
        XCTAssertEqual(result.state, .completed); XCTAssertFalse(result.resultsChecked)
        XCTAssertEqual(result.answer, "Hej"); XCTAssertTrue(result.calls.isEmpty)
        XCTAssertEqual(try store.load(task.id, owner: task.owner).answer, "Hej")
    }
    func testAGUIEventOrderingAndJSON() async throws {
        let (store, loop, task) = try setup()
        var count = 0
        _ = try await loop.run(task.id, tools: [.init("read", "read")], model: { _, _ in
            count += 1; return count == 1 ? "{\"tool\":\"read\",\"input\":\"x\"}" : self.finish(try store.load(task.id))
        }, execute: { call, _ in .init(call: call, output: "x", verified: true) })
        let events = try store.events(task.id)
        let types = events.map(\.type).filter { $0 != "STATE_SNAPSHOT" }
        XCTAssertEqual(types, ["RUN_STARTED", "TOOL_CALL_START", "TOOL_CALL_ARGS", "TOOL_CALL_END", "TOOL_CALL_RESULT", "RUN_FINISHED"])
        let saved = try XCTUnwrap(store.load(task.id, owner: task.owner).currentReceipts.first)
        let received = try XCTUnwrap(events.first { $0.type == "TOOL_CALL_RESULT" })
        XCTAssertEqual(saved.receivedAtMilliseconds, received.timestamp)
        XCTAssertEqual(saved.id.uuidString, received.toolCallId)
        for event in events { XCTAssertEqual(try JSONDecoder().decode(AgentUIEvent.self, from: JSONEncoder().encode(event)), event) }
    }
    func testCannotDeleteActiveTask() throws {
        let (store, _, original) = try setup()
        var task = original; task.state = .running; try store.save(task)
        XCTAssertThrowsError(try store.delete(task.id))
    }
    func testFollowUpIsConsumedAtomicallyAndOnlyOnce() throws {
        let (store, _, original) = try setup()
        var task = original; task.state = .completed; task.followUp = Date(); task.followUpText = "Tjek planen"
        try store.save(task)
        let child = try XCTUnwrap(store.takeFollowUp(task.id))
        XCTAssertEqual(child.goal, "Tjek planen"); XCTAssertNil(try store.takeFollowUp(task.id))
        XCTAssertEqual(try store.tasks().count, 2)
    }
    func testOnlyCompletedDueFollowUpsStartAutomatically() throws {
        let (store, _, original) = try setup()
        var task = original; task.followUp = Date(timeIntervalSince1970: 100); task.followUpText = "Tjek planen"
        try store.save(task)
        XCTAssertTrue(try store.dueFollowUps(at: Date(timeIntervalSince1970: 200)).isEmpty)
        task.state = .completed; try store.save(task)
        XCTAssertTrue(try store.dueFollowUps(at: Date(timeIntervalSince1970: 50)).isEmpty)
        XCTAssertEqual(try store.dueFollowUps(at: Date(timeIntervalSince1970: 200)).map(\.id), [task.id])
        _ = try store.takeFollowUp(task.id)
        XCTAssertTrue(try store.dueFollowUps(at: Date(timeIntervalSince1970: 200)).isEmpty)
    }
    func testQueryCannotLeakDataFromDocumentsOrToolOutput() {
        XCTAssertTrue(AgentIntent.publicQuery("tog Aalborg Aarhus", original: "Find tog fra Aalborg til Aarhus"))
        XCTAssertFalse(AgentIntent.publicQuery("hemmelig journal123", original: "Find tog fra Aalborg til Aarhus"))
        XCTAssertFalse(AgentIntent.publicQuery("sk-private", original: "Søg efter sk-private"))
        XCTAssertTrue(AgentIntent.needsEvidence("Gem resultatet som dokument"))
        XCTAssertFalse(AgentIntent.needsEvidence("Hej med dig"))
    }
    func testDuplicateWriteAcrossIntermediateReadIsNotRepeated() async throws {
        let (store, loop, task) = try setup()
        var rounds = 0, writes = 0
        let result = try await loop.run(task.id, tools: [.init("write", "write", changesData: true), .init("read", "read")], model: { _, _ in
            rounds += 1
            switch rounds {
            case 1, 3: return "{\"tool\":\"write\",\"input\":\"same\"}"
            case 2: return "{\"tool\":\"read\",\"input\":\"check\"}"
            default: return self.finish(try store.load(task.id))
            }
        }, execute: { call, _ in
            if call.tool == "write" { writes += 1 }
            return .init(call: call, output: "ok", verified: true, changesData: call.tool == "write")
        })
        XCTAssertEqual(writes, 1); XCTAssertEqual(result.state, .completed)
    }
    func testReadFailureCanBeReplannedWithoutConfirmation() async throws {
        let (store, loop, task) = try setup()
        var rounds = 0
        let result = try await loop.run(task.id, tools: [.init("read", "read")], model: { _, _ in
            rounds += 1
            return rounds <= 2 ? "{\"tool\":\"read\",\"input\":\"\(rounds)\"}" : self.finish(try store.load(task.id))
        }, execute: { call, _ in
            if call.input == "1" { throw PhoneAgentError.missing }
            return .init(call: call, output: "found", verified: true)
        })
        XCTAssertEqual(result.state, .completed); XCTAssertEqual(result.receipts.count, 2)
    }
    func testActionRequestCannotFinishWithoutEvidence() async throws {
        let (_, loop, task) = try setup()
        let result = try await loop.run(task.id, tools: [], model: { _, _ in "{\"finish\":\"Jeg har gemt filen\",\"evidence\":[]}" }, execute: { _, _ in throw PhoneAgentError.missing }, limit: 2)
        XCTAssertNotEqual(result.state, .completed)
    }
    func testBadArgumentsAreCorrectedBeforeEffects() async throws {
        let (store, loop, task) = try setup()
        var rounds = 0, calls = 0
        let result = try await loop.run(task.id, tools: [.init("write", "write", changesData: true)], model: { _, _ in
            rounds += 1
            return rounds <= 2 ? "{\"tool\":\"write\",\"input\":\"\(rounds)\"}" : self.finish(try store.load(task.id))
        }, execute: { call, _ in calls += 1; return .init(call: call, output: "ok", verified: true, changesData: true) }, validate: { call, _ in
            if call.input == "1" { throw PhoneAgentError.invalid("bad arguments") }
        })
        XCTAssertEqual(calls, 1); XCTAssertEqual(result.state, .completed)
    }
    func testPromptBudgetKeepsWholeGoalAndReceiptIdentifiers() {
        var task = AgentRecord(owner: owner, goal: String(repeating: "a", count: 4_000), model: "local", context: String(repeating: "x", count: 20_000))
        task.clarifications = [String(repeating: "b", count: 800)]
        task.exchanges = [String(repeating: "z", count: 24_000)]
        task.receipts = (0..<10).map { _ in .init(call: .init(tool: "read", input: "x"), output: String(repeating: "c", count: 12_000), verified: true) }
        let text = PhoneAgentLoop.prompt(task, memories: String(repeating: "y", count: 5_000))
        XCTAssertLessThanOrEqual(text.unicodeScalars.count, 9_500)
        XCTAssertTrue(text.contains(task.goal))
        for correction in task.clarifications { XCTAssertTrue(text.contains(correction)) }
        for result in task.receipts { XCTAssertTrue(text.contains(result.id.uuidString)) }
    }
}
