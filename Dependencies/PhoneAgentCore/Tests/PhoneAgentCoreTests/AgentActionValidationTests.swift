import Foundation
import XCTest
@testable import PhoneAgentCore

final class AgentActionValidationTests: XCTestCase {
    func testControlDataRejectsDuplicateKeysAndIncompleteEnvelopes() throws {
        for raw in [
            #"{"tool":"date","tool":"calculator","input":"0"}"#,
            #"{"tool":"date","in\u0070ut":"1","input":"0"}"#,
            #"{"tool":"x","input":{"a":1,"a":2}}"#,
            #"{"tool":"x","input":[{"a":1,"\u0061":2}]}"#,
            #"{"finish":"Hej","evidence":[],"evidence":[]}"#,
            #"{"tool":"date","input":"0",}"#,
            #"{"tool":"date","input":"0""#,
            #"{"tool":"date","input":"0"}{"finish":"done"}"#,
            #"Se her {"tool":"date","input":"0"}"#,
            #"{"tool":"date","input":"0"} færdig"#,
            #"{"tool":"date","input":"0"}"# + String(repeating: " ", count: 32_000)
        ] {
            XCTAssertNil(AgentActionValidation.object(raw), String(raw.prefix(100)))
        }
        let raw = #"{"tool":"x","input":[{"a":"tekst \"navn\": { }"},{"a":"ø 👋"}]}"#
        XCTAssertEqual(AgentActionValidation.object(raw)?["tool"] as? String, "x")
        XCTAssertNotNil(AgentActionValidation.object("```json\n" + raw + "\n```"))
        XCTAssertNil(AgentActionValidation.object("```json se her\n" + raw + "\n```"))
    }

    @MainActor func testInvalidEnvelopeNeverStartsToolOrCurrencyFallback() async throws {
        for raw in [
            #"Jeg finder kursen. {"tool":"web_search","input":"valutakurs sek dkk"}"#,
            #"{"tool":"web_search","input":"sek","input":"dkk"}"#,
            #"{"tool":"web_search","input":"{\"query\":\"sek\",\"query\":\"dkk\"}"}"#,
            #"{"tool":"web_search","input":"{\"query\":\"sek\""}"#,
            #"{"tool":"web_search","input":"dkk","finish":"klar"}"#,
            #"{"finish":"klar","finish":"ok","evidence":[]}"#
        ] {
            let store = try AgentTaskStore()
            let task = AgentRecord(owner: UUID(), goal: "Find den aktuelle valutakurs SEK DKK i dag.", model: "phone")
            try store.save(task)
            let result = try await PhoneAgentLoop(store: store).run(task.id, tools: [.init("web_search", "Søg")],
                model: { _, _ in raw },
                execute: { _, _ in XCTFail("No tool for \(raw)"); throw PhoneAgentError.missing })
            XCTAssertTrue(result.calls.isEmpty)
            XCTAssertNil(result.pending)
            XCTAssertNotEqual(result.state, .completed)
        }
    }

    @MainActor func testMixedProseCanBeRetriedOnlyAsAFreshCompleteCall() async throws {
        let store = try AgentTaskStore()
        let task = AgentRecord(owner: UUID(), goal: "Regner det i Aalborg i eftermiddag?", model: "phone")
        try store.save(task)
        var rounds = 0
        let result = try await PhoneAgentLoop(store: store).run(task.id, tools: [.init("web_search", "Søg")],
            model: { _, _ in
                rounds += 1
                if rounds == 1 { return #"Nu søger jeg. {"tool":"web_search","input":"regner"}"# }
                if rounds == 2 { return #"{"tool":"web_search","input":"Aalborg"}"# }
                let id = try XCTUnwrap(store.load(task.id).receipts.first?.id)
                return #"{"finish":"Kildetekst","evidence":["\#(id)"]}"#
            }, execute: { call, _ in
                XCTAssertEqual(rounds, 2)
                return .init(call: call, output: "Vejr", verified: true)
            })
        XCTAssertEqual(result.state, .completed)
        XCTAssertEqual(result.calls.map(\.input), ["Aalborg"])
    }

    @MainActor func testQuotedInstructionsAreDataEvenWithConversationHistory() async throws {
        let goal = "Oversæt: »Gem en fil og send den« til engelsk."
        XCTAssertFalse(AgentIntent.needsEvidence(goal))
        XCTAssertFalse(AgentIntent.needsSavedArtifact(goal))
        XCTAssertTrue(AgentIntent.needsSavedArtifact(goal + " Gem også en fil."))
        let store = try AgentTaskStore()
        var task = AgentRecord(owner: UUID(), goal: goal, model: "phone", context: goal + "\nTidligere samtale")
        task.requiresEvidence = AgentIntent.needsEvidence(goal)
        task.requiresArtifact = AgentIntent.needsSavedArtifact(goal)
        try store.save(task)
        var rounds = 0
        let result = try await PhoneAgentLoop(store: store).run(task.id,
            tools: [.init("document_create", "Gem", changesData: true)],
            model: { _, _ in
                rounds += 1
                return rounds == 1 ? #"{"tool":"document_create","input":"No"}"#
                    : #"{"finish":"Save a file and send it.","evidence":[]}"#
            }, execute: { _, _ in XCTFail("Quoted operation"); throw PhoneAgentError.missing },
            planning: true, compactProfile: true)
        XCTAssertEqual(result.answer, "Save a file and send it.")
        XCTAssertTrue(result.receipts.isEmpty)
    }

    @MainActor func testTypedOutputLimitNeverReplaysAWrite() async throws {
        let store = try AgentTaskStore()
        let task = AgentRecord(owner: UUID(), goal: "Opret en note", model: "phone")
        try store.save(task)
        var rounds = 0
        let result = try await PhoneAgentLoop(store: store).run(task.id, tools: [.init("write", "Gem", changesData: true)],
            model: { _, _ in
                rounds += 1
                if rounds == 2 { return #"{"tool":"write","input":"one"}"# }
                throw PhoneAgentGenerationError.truncated
            }, execute: { call, _ in .init(call: call, output: "ok", verified: true, changesData: true) },
            planning: true, compactProfile: true)
        XCTAssertEqual(rounds, 3)
        XCTAssertEqual(result.state, .paused)
        XCTAssertEqual(result.calls.map(\.input), ["one"])
        XCTAssertNil(result.pending)
    }

    @MainActor func testInvalidCompletionAfterAnEffectCannotIntroduceADifferentEffect() async throws {
        let store = try AgentTaskStore()
        let task = AgentRecord(owner: UUID(), goal: "Opret en note", model: "phone")
        try store.save(task)
        var rounds = 0
        let result = try await PhoneAgentLoop(store: store).run(task.id, tools: [.init("write", "Gem", changesData: true)],
            model: { _, _ in
                rounds += 1
                if rounds == 1 { return #"{"tool":"write","input":"one"}"# }
                if rounds == 2 { return #"{"finish":"afbrudt"# }
                return #"{"tool":"write","input":"two"}"#
            }, execute: { call, _ in .init(call: call, output: "ok", verified: true, changesData: true) })
        XCTAssertEqual(result.state, .paused)
        XCTAssertEqual(result.calls.map(\.input), ["one"])
        XCTAssertNil(result.pending)
    }

    @MainActor func testAmbiguousReviewCannotAuthorizeWrite() async throws {
        let store = try AgentTaskStore()
        var task = AgentRecord(owner: UUID(), goal: "Gem en fil.", model: "phone")
        task.requiresArtifact = true
        try store.save(task)
        let result = try await PhoneAgentLoop(store: store).run(task.id,
            tools: [.init("document_create", "Gem", changesData: true)],
            model: { _, _ in #"{"tool":"document_create","input":{"title":"Titel","text":"Tekst"}}"# },
            review: { _, _ in #"{"pass":false,"pass":true,"issue":""}"# },
            execute: { _, _ in XCTFail("Ambiguous review"); throw PhoneAgentError.missing })
        XCTAssertEqual(result.state, .paused)
        XCTAssertTrue(result.receipts.isEmpty)
    }

    @MainActor func testReadReceiptCannotProveDelivery() async throws {
        let store = try AgentTaskStore()
        let task = AgentRecord(owner: UUID(), goal: "Læs filen", model: "phone")
        try store.save(task)
        let result = try await PhoneAgentLoop(store: store).run(task.id,
            tools: [.init("read", "Læs")], model: { _, _ in
                guard let id = try store.load(task.id).receipts.first?.id else { return #"{"tool":"read","input":"x"}"# }
                return #"{"finish":"Jeg har sendt filen.","evidence":["\#(id)"]}"#
            }, execute: { call, _ in .init(call: call, output: "Tekst", verified: true) })
        XCTAssertNotEqual(result.state, .completed)
        XCTAssertTrue(result.answer.isEmpty)
        let saved = AgentReceipt(call: .init(tool: "document_create", input: ""), output: "", verified: true, changesData: true)
        XCTAssertFalse(AgentIntent.effectClaimsAreSupported("Mailen er sendt.", by: [saved]))
        XCTAssertTrue(AgentIntent.effectClaimsAreSupported("Jeg har gemt filen. Mailen er ikke sendt.", by: [saved]))
    }
}
