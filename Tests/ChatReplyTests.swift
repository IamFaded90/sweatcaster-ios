import Foundation
import XCTest
@testable import SweatCaster

final class ChatReplyTests: XCTestCase {
    func testConversationNeverExecutesATool() async throws {
        for answer in ["Hej! Hvad har du lyst til at tale om?", "Det betyder, at tallet er afrundet."] {
            let result = try await AgentReplyDriver.finishToolRounds(first: answer, repair: {
                XCTFail("Ordinary text must not be repaired"); return ""
            }, resolve: { _ in XCTFail("No tool for ordinary text"); return nil },
            followUp: { _, _ in XCTFail("No extra inference"); return "" })
            XCTAssertEqual(result, answer)
        }
    }

    func testUnknownAndMalformedCallsCanRecoverOnceWithoutInventingAnAction() async throws {
        for invalid in [#"{"tool":"chat","input":"hej"}"#, #"{"tool":"none","text":"hej"}"#] {
            var repairs = 0, executions = 0
            let result = try await AgentReplyDriver.finishToolRounds(first: invalid, repair: {
                repairs += 1; return "Hej! Hvordan går det?"
            }, resolve: { call in
                if call.tool == "calculator" { executions += 1; return "42" }
                return nil
            }, followUp: { _, _ in XCTFail("No tool ran"); return "" })
            XCTAssertEqual(repairs, 1); XCTAssertEqual(executions, 0)
            XCTAssertEqual(result, "Hej! Hvordan går det?")
        }
    }

    func testRepairCanSelectARealToolAndStillPassesThroughTheResolver() async throws {
        var executions: [String] = []
        let result = try await AgentReplyDriver.finishToolRounds(first: #"{"tool":"search","input":"Aalborg"}"#,
            repair: { #"{"tool":"web_search","input":"Aalborg"}"# }, resolve: { call in
                guard call.tool == "web_search" else { return nil }
                executions.append(call.input); return "Fixture: ingen verificerede fund."
            }, followUp: { values, _ in values.joined(separator: "\n") })
        XCTAssertEqual(executions, ["Aalborg"])
        XCTAssertEqual(result, "Fixture: ingen verificerede fund.")
    }

    func testASecondBadAnswerStopsWithoutRunningOrRetryingAnything() async throws {
        var repairs = 0
        let bad = #"{"tool":"send_mail","input":"do it"}"#
        let answer = try await AgentReplyDriver.finishToolRounds(first: bad,
            repair: { repairs += 1; return bad }, resolve: { _ in nil },
            followUp: { _, _ in XCTFail(); return "" })
        XCTAssertEqual(repairs, 1)
        XCTAssertTrue(answer.contains("ikke gennemført"))
        XCTAssertFalse(answer.contains("vælg opgaven i chatmenuen"))
    }

    func testCompletedWriteAndUncertainRequestNeverUseFormatRepair() async throws {
        var writes = 0
        let write = #"{"tool":"save_note","input":"note"}"#
        let answer = try await AgentReplyDriver.finishToolRounds(first: write,
            repair: { XCTFail("A write already happened"); return "" }, resolve: { _ in
                writes += 1; return "Gemt og genlæst"
            }, followUp: { _, _ in write })
        XCTAssertEqual(writes, 1); XCTAssertEqual(answer, "Gemt og genlæst")
        let stopped = try await AgentReplyDriver.finishToolRounds(first: write,
            repair: { XCTFail("Outcome is unknown"); return "" },
            failureMessage: { _ in "Forbindelsen blev afbrudt. Udfaldet er ukendt." },
            resolve: { _ in throw URLError(.timedOut) }, followUp: { _, _ in XCTFail(); return "" })
        XCTAssertEqual(stopped, "Forbindelsen blev afbrudt. Udfaldet er ukendt.")
    }

    func testCancellationInFormatRepairStopsTheTurn() async throws {
        do {
            _ = try await AgentReplyDriver.finishToolRounds(first: #"{"tool":"none"}"#,
                repair: { throw CancellationError() }, resolve: { _ in XCTFail(); return nil },
                followUp: { _, _ in XCTFail(); return "" })
            XCTFail("Expected cancellation")
        } catch is CancellationError { }
    }

    func testFailedToolProtocolIsNotUsedAsConversationHistory() {
        XCTAssertFalse(AgentReplyDriver.isConversationText(#"{"tool":"chat","input":"hej"}"#))
        XCTAssertFalse(AgentReplyDriver.isConversationText("Jeg fik ikke gennemført handlingen. Prøv at skrive..."))
        XCTAssertFalse(AgentReplyDriver.isConversationText(AgentReplyDriver.displayText(#"{"tool":"none"}"#)))
        XCTAssertTrue(AgentReplyDriver.isConversationText("Søgningen gav ingen verificerbare resultater."))
    }

    func testKnownShortEnvelopeUsesSameToolContractButMixedProseDoesNotExecute() throws {
        let alias = #"{"web_search":"Aalborg"}"#
        let call = try XCTUnwrap(AgentLocalTool.requests(alias)?.first)
        XCTAssertEqual(call.tool, "web_search"); XCTAssertEqual(call.input, "Aalborg")
        XCTAssertTrue(AgentReplyDriver.isToolPayload(alias))
        XCTAssertNil(AgentLocalTool.requests(#"{"send_mail":"private"}"#))
        XCTAssertNil(AgentLocalTool.requests(#"{"web_search":"Aalborg","extra":"ignored?"}"#))
        XCTAssertNil(AgentLocalTool.requests("Jeg søger nu.\n" + alias))
        XCTAssertTrue(AgentReplyDriver.isToolPayload("Jeg søger nu.\n" + alias))
        XCTAssertNil(AgentLocalTool.requests(#"{"web_search":""# + String(repeating: "a", count: 601) + #""}"#))
    }

    func testPublicSearchDiscoveryDoesNotDependOnExactWordingAndRetainsPrivacyGate() {
        for question in ["Find brugt biler i Nordjylland til omkring 60 70.000 hvor de tager en polo i bytte",
                         "Hvilke forhandlere omkring Aalborg tager en bil i bytte?", "hej"] {
            XCTAssertTrue(AssistantToolCatalog.discover(question, kind: nil, workspace: true, actions: [], web: true).contains(.web))
            XCTAssertFalse(AssistantToolCatalog.discover(question, kind: nil, workspace: true, actions: [], web: false).contains(.web))
        }
        var gate = AssistantToolGate()
        XCTAssertEqual(gate.admit(.web, input: "private-token", offered: [.web], original: "Find biler i Aalborg"), .needsPublicSearch)
        XCTAssertEqual(gate.admit(.web, input: "biler Aalborg", offered: [.web], original: "Find biler i Aalborg"), .allowed)
    }

    func testPCInstructionsKeepWholeToolsAndReserveForRepair() throws {
        let tools = AgentLocalTool.instructions + AssistantToolCatalog.instructions([.findTools, .context, .capabilities, .web])
        let rules = try AgentModelContract.chatInstructions(preferences: [String(repeating: "lang præference ", count: 500), "Brug DKK."], tools: tools)
        XCTAssertTrue(rules.contains(tools)); XCTAssertTrue(rules.contains("Brug DKK."))
        XCTAssertLessThanOrEqual((rules + "\n" + AgentReplyDriver.formatRepairInstructions).unicodeScalars.count, 3_000)
        XCTAssertThrowsError(try AgentModelContract.chatInstructions(preferences: [], tools: String(repeating: "x", count: 3_001)))
    }

    /// Optional development export: the real-model probe consumes the actual Swift
    /// prompt, not a separately maintained Python copy. No network request in tests.
    func testExportPromptFixturesWhenRequested() throws {
        guard let path = ProcessInfo.processInfo.environment["FADED_CHAT_PROMPTS"] else { return }
        let questions = ["hej", "Godmorgen! Hvordan går det?", "Tak, det var lige det jeg mente.",
            "Forklar forskellen på RAM og lagerplads helt kort.",
            "Find brugt biler i Nordjylland til omkring 60 70.000 hvor de tager en polo i bytte",
            "Hvilke forhandlere omkring Aalborg tager en bil i bytte?"]
        let fixtures = try questions.map { question -> [String: String] in
            let tools = AgentLocalTool.instructions + AssistantToolCatalog.instructions(
                AssistantToolCatalog.discover(question, kind: nil, workspace: true, actions: [.song, .images], web: true))
            return ["question": question, "instructions": try AgentModelContract.chatInstructions(preferences: ["Brug DKK ved priser."], tools: tools),
                    "repair": AgentReplyDriver.formatRepairInstructions]
        }
        try JSONEncoder().encode(fixtures).write(to: URL(fileURLWithPath: path))
    }
}
