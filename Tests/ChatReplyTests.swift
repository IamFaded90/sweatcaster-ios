import Foundation
import XCTest
#if canImport(PhoneAgentCore)
import PhoneAgentCore
#endif
@testable import SweatCaster

final class ChatReplyTests: XCTestCase {
    func testSplitControlMarkersCannotAppearDuringAResponse() {
        for token in ["<think>", "<tool_call>", "<|im_start|>", "{\"tool\":"] {
            for count in 1...token.count {
                let partial = "Her er svaret " + token.prefix(count)
                let visible = AgentReplyDriver.streamingConversationText(partial)
                XCTAssertTrue(visible == "Her er svaret" || visible == nil)
            }
        }
        XCTAssertFalse(AgentReplyDriver.isConversationText("<think>intern tekst</think>Hej"))
        XCTAssertEqual(AgentReplyDriver.streamingConversationText("2 < 5 og 7 < 10"), "2 < 5 og 7 < 10")
    }
    func testStreamingKeepsToolPayloadOutOfTheVisibleAnswer() {
        let updates = ["Jeg tjekker", "Jeg tjekker {", "Jeg tjekker {\"tool", #"Jeg tjekker {"tool":"web_search","input":"Aalborg"}"#]
        XCTAssertEqual(updates.map(AgentReplyDriver.streamingConversationText),
                       ["Jeg tjekker", "Jeg tjekker", "Jeg tjekker", nil])
        XCTAssertNil(AgentReplyDriver.streamingConversationText("<tool_call"))
        XCTAssertNil(AgentReplyDriver.streamingConversationText(#"{"tool":"web_search"#))
        XCTAssertEqual(AgentReplyDriver.streamingConversationText("Hej!"), "Hej!")
        XCTAssertNil(AgentLocalTool.requests(#"{"tool":"web_search","input":"Aalborg","finish":"udført"}"#))
    }

    func testRebuiltPublicLookupMatchesDecodedRequest() throws {
        let request = try JSONDecoder().decode(AgentLocalTool.Request.self,
            from: Data(#"{"tool":"web_search","input":"Aalborg"}"#.utf8))
        let rebuilt = AgentLocalTool.Request(tool: request.tool, input: " Aalborg\n")
        XCTAssertEqual(rebuilt, request)
    }

    func testIntentDistinguishesConversationLookupClarificationAndAttachments() {
        let fixtures: [(String, AgentChatIntent)] = [
            ("Kan du kigge efter brugt biler i Nordjylland, gerne hos en forhandler", .publicLookup),
            ("Hej 👋", .conversation), ("Tak for hjælpen!", .conversation),
            ("Hvordan er vejret i dag?", .clarifyWeather), ("Regner det i dag?", .clarifyWeather),
            ("Regner det i Aalborg i eftermiddag?", .publicLookup),
            ("Hej, find aktuelle brugte biler i Aalborg", .publicLookup),
            ("Find brugt biler i Nordjylland til omkring 60 70.000 hvor de tager en polo i bytte", .publicLookup),
            ("Hvilke forhandlere omkring Aalborg tager en bil i bytte?", .publicLookup),
            ("Hvad er den aktuelle valutakurs?", .publicLookup),
            ("Hvorfor regner det?", .conversation), ("Hvad betyder ordet indbytning?", .conversation),
            ("Hvad betyder vejret i dag som udtryk?", .automatic),
            ("Find seneste bilannoncer og gem listen", .automatic), ("Læs bilaget", .automatic)
        ]
        for (text, expected) in fixtures {
            XCTAssertEqual(AgentChatIntent.classify(text, hasSharedMaterial: false), expected, text)
            XCTAssertEqual(AgentChatIntent.classify(text, hasSharedMaterial: true), .automatic, text)
        }
    }

    func testWeatherClarificationUsesTheSameConversationsLatestReply() {
        let previous = "Hvordan bliver vejret i morgen?"
        let goal = AgentChatIntent.lookupGoal("Nørre Sundby", previousPrompt: previous, previousReply: AgentChatIntent.weatherQuestion)
        XCTAssertEqual(goal, "Hvordan bliver vejret i morgen i Nørre Sundby")
        XCTAssertEqual(AgentChatIntent.classify(goal, hasSharedMaterial: false), .publicLookup)
        XCTAssertEqual(AgentChatIntent.lookupGoal("Aalborg", previousPrompt: previous, previousReply: nil), "Aalborg")
        XCTAssertEqual(AgentChatIntent.lookupGoal("Aalborg", previousPrompt: "Vis mig en fil", previousReply: AgentChatIntent.weatherQuestion), "Aalborg")
        XCTAssertEqual(AgentChatIntent.lookupGoal("Hej", previousPrompt: previous, previousReply: AgentChatIntent.weatherQuestion), "Hej")
        XCTAssertEqual(AgentChatIntent.lookupGoal("Gem min fil", previousPrompt: previous, previousReply: AgentChatIntent.weatherQuestion), "Gem min fil")
    }

    func testPublicLookupRejectsClaimsAndUnrelatedCallsBeforeExecution() async throws {
        let call = #"{"tool":"web_search","input":"vejret Aalborg i dag"}"#
        let accepted = try await AgentReplyDriver.publicLookupReply { retry in retry ? call : "Det bliver solskin." }
        XCTAssertEqual(accepted, call)
        let rejected = try await AgentReplyDriver.publicLookupReply { _ in #"{"tool":"save_note","input":"Vejr"}"# }
        XCTAssertNil(rejected)
    }

    func testReadOnlyPublicLookupRecoversOneTrailingCallAndKeepsQueryBoundToRequest() async throws {
        let call = #"{"tool":"web_search","input":"vejr Aalborg i dag"}"#
        let reply = try await AgentReplyDriver.publicLookupReply { _ in "Jeg vil slå det op. " + call }
        XCTAssertEqual(reply, call)
        XCTAssertNil(PublicLookupEvidence.trailingSearch("Eksempel " + call + " bagefter."))
        XCTAssertNil(PublicLookupEvidence.trailingSearch("Eksempel " + call + "\n" + call))
        XCTAssertNil(PublicLookupEvidence.trailingSearch(#"Jeg starter. {"tool":"save_note","input":"vejret"}"#))
        XCTAssertEqual(PublicLookupEvidence.alignQuery("vejr Aalborg i dag", to: "Vejret i Aalborg i dag"), "vejret Aalborg i dag")
        XCTAssertEqual(PublicLookupEvidence.alignQuery("vejr Skagen i morgen", to: "Vejret i Aalborg i dag"), "vejret Skagen i morgen")
    }

    func testPublicEvidencePreservesTheQuotedTimeAndNeverAddsACourseOrForecast() {
        let url = "https://example.test/aalborg"
        let answer = PublicLookupEvidence.render(question: "Regner det i dag?", context: "[1] Vejr\n" + url + "\nSidens tekst: Nu: 0 mm.\n\n[2] Ukendt\nhttps://other.test/x\nKommer med sikkerhed ikke til at regne.",
                                                 urls: [url])
        XCTAssertTrue(answer.contains("Nu: 0 mm."))
        XCTAssertTrue(answer.contains("kun noget om det tidspunkt"))
        XCTAssertFalse(answer.contains("med sikkerhed"))
        let unrelated = PublicLookupEvidence.render(question: "Valutakurs SEK DKK",
            context: url + "\n2026-12-11 1 EUR = 7,46 DKK", urls: [url])
        XCTAssertFalse(unrelated.contains("7,46"))
        XCTAssertTrue(unrelated.contains("ikke en verificerbar dagskurs"))
        let datedPair = PublicLookupEvidence.render(question: "Valutakurs SEK DKK",
            context: url + "\nFiktiv testkilde: 2026-12-11 1 SEK = 0,68 DKK", urls: [url])
        XCTAssertTrue(datedPair.contains("2026-12-11 1 SEK = 0,68 DKK"))
    }

    func testCurrencyFallbackUsesOnlyExplicitPublicPairWhenModelDoesNotCallATool() async throws {
        let query = "Find den aktuelle valutakurs SEK DKK i dag."
        let raw = try await AgentReplyDriver.publicLookupReply(original: query) { _ in "En kurs uden kilde." }
        XCTAssertEqual(raw.flatMap { AgentLocalTool.requests($0)?.first?.input }, "valutakurs sek dkk i dag")
        for ambiguous in ["Hvad er min aktuelle valutakurs SEK DKK?", "Find valutakurs SEK DKK og min konto.",
                          "Find valutakurs SEK DKK. test@example.test"] {
            XCTAssertNil(PublicLookupEvidence.currencyQuery(ambiguous))
        }
    }

    func testPlainConversationRetriesOnceAndRejectsToolPayloads() async throws {
        var attempts: [Bool] = []
        let tool = #"{"tool":"web_search","input":"hej"}"#
        let reply = try await AgentReplyDriver.conversationReply { retry in
            attempts.append(retry)
            return retry ? "Hej! Hvordan går det?" : tool
        }
        XCTAssertEqual(attempts, [false, true])
        XCTAssertEqual(reply, "Hej! Hvordan går det?")
        let invalid = try await AgentReplyDriver.conversationReply { _ in tool }
        XCTAssertNil(invalid)
    }

    func testPlainPCInstructionsDoNotAdvertiseTools() throws {
        let plain = try AgentModelContract.chatInstructions(preferences: ["Svar kort."], tools: "")
        XCTAssertTrue(plain.contains(AgentModelContract.plainConversation))
        XCTAssertFalse(plain.contains("web_search"))
        let work = try AgentModelContract.chatInstructions(preferences: [], tools: "web_search")
        XCTAssertTrue(work.contains(AgentModelContract.toolChoice))
        XCTAssertTrue(work.contains("web_search"))
    }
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
