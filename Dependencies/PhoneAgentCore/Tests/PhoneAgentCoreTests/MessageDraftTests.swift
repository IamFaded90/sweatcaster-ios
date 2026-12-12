import Foundation
import XCTest
@testable import PhoneAgentCore

final class MessageDraftTests: XCTestCase {
    func testConflictingLabelsKeepObservationWithoutInventingAnAction() throws {
        let notes = try XCTUnwrap(AgentMessageDraft.notes(request: "Skriv en besked om aftalen.", passages: [
            "Vilkår fra mig: Ring først. Status fra Mia: Mødet er afsluttet. Kvitteringen mangler."
        ]))
        let raw = #"{"conditions":[1,2],"facts":[1,2],"open":[2,3],"omit":[]}"#
        let layout = try XCTUnwrap(AgentMessageDraft.layout(raw, notes: notes))
        XCTAssertEqual(layout.conditions, [1])
        XCTAssertEqual(layout.facts, [2])
        XCTAssertEqual(layout.open, [3])
    }

    func testLiteralReferenceMustBeCompleteAndUniqueAndTimesRemainWhole() throws {
        let notes = try XCTUnwrap(AgentMessageDraft.notes(request: "Skriv en besked om prøverne.", passages: [
            "STATUS fra dem: Klar kl. 16.30. 8 prøver bestod. Svar senest fredag."
        ]))
        XCTAssertEqual(notes.map(\.text), ["Klar kl. 16.30.", "8 prøver bestod.", "Svar senest fredag."])
        let selected = try XCTUnwrap(AgentMessageDraft.layout(#"{"facts":["STATUS fra dem: Klar kl. 16.30.","8 prøver bestod."],"conditions":["Svar senest fredag."],"open":[],"omit":[]}"#, notes: notes))
        XCTAssertEqual(selected.facts, [1, 2])
        for invalid in [#"{"facts":["Klar kl.",2],"conditions":[3],"open":[],"omit":[]}"#,
                        #"{"facts":[true,2],"conditions":[3],"open":[],"omit":[]}"#] {
            XCTAssertThrowsError(try AgentMessageDraft.layout(invalid, notes: notes))
        }
        XCTAssertThrowsError(try AgentMessageDraft.layout(#"{"facts":["Klar kl. 16.30."],"conditions":[],"open":[],"omit":[]}"#, notes: [notes[0], notes[0]]))
    }

    @MainActor func testUnsupportedFileCitationCannotReplaceActualDraftOrBypassRead() async throws {
        let store = try AgentTaskStore()
        let notes = "Krav fra mig: Ring først. Status fra Mia: Afhentning kl. 16.30."
        var task = AgentRecord(owner: UUID(), goal: "Skriv en besked om afhentning. Gem en kladde til mig.", model: "test", context: notes)
        task.requiresArtifact = true
        task.messageNotes = AgentMessageDraft.notes(request: task.goal, passages: [notes])
        try store.save(task)
        let result = try await PhoneAgentLoop(store: store).run(task.id, tools: [
            .init("source_read", "Læs noter"), .init("document_create", "Gem", changesData: true)
        ], model: { _, rules in
            if rules == AgentMessageDraft.rules {
                return #"{"conditions":[1],"facts":[2],"open":[],"omit":[]}"#
            }
            return #"{"finish":"Jeg har sendt kladden til en butik.","evidence":["doc-placeholder"]}"#
        }, execute: { call, _ in
            .init(call: call, output: call.tool == "source_read" ? notes : "Gemt og genlæst",
                  verified: true, changesData: call.tool == "document_create")
        })
        XCTAssertEqual(result.state, .completed, result.message)
        XCTAssertEqual(result.calls.map(\.tool), ["source_read", "document_create"])
        XCTAssertTrue(result.answer.contains("Ring først."))
        XCTAssertTrue(result.answer.contains("16.30"))
        XCTAssertFalse(result.answer.contains("butik"))
        XCTAssertEqual(result.deliveredDocumentID, result.calls.last?.id)
    }

    @MainActor func testSharedNotesBecomeChatDraftWithoutSavingOrIncludingHistory() async throws {
        let db = try AgentTaskStore()
        var task = AgentRecord(owner: UUID(), goal: "Skriv en besked om tilbuddet, som jeg selv kan sende.", model: "test",
                               context: "Tidligere privat samtale om en fødselsdag")
        task.messageNotes = AgentMessageDraft.notes(request: task.goal, passages: [
            "Vilkår fra mig: Ring først. Status fra Mia: Svaret kommer først kl. 16.30. Internt telefonnummer 33333333."
        ])
        try db.save(task)
        var calls: [String] = []
        let result = try await PhoneAgentLoop(store: db).run(task.id, tools: [
            AgentToolSpec("source_read", "Læs materialet"), AgentToolSpec("document_create", "Gem", changesData: true)
        ], model: { prompt, rules in
            if rules == AgentMessageDraft.rules {
                XCTAssertFalse(prompt.contains("fødselsdag"))
                return #"{"conditions":[1],"facts":["2"],"open":[],"omit":[3]}"#
            }
            return #"{"tool":"document_create","input":"Jeg kræver også en forsikring."}"#
        }, execute: { call, _ in
            calls.append(call.tool)
            return AgentReceipt(call: call, output: "Udvalgte noter", verified: true, changesData: false)
        })
        XCTAssertEqual(result.state, .completed)
        XCTAssertEqual(calls, ["source_read"])
        XCTAssertNil(result.deliveredDocumentID)
        XCTAssertTrue(result.answer.contains("Ifølge Mia: Svaret kommer først kl. 16.30."))
        XCTAssertTrue(result.answer.contains("Ring først."))
        for excluded in ["fødselsdag", "33333333", "forsikring", "Vilkår fra mig:"] {
            XCTAssertFalse(result.answer.contains(excluded))
        }
        let shorter = try XCTUnwrap(AgentMessageDraft.shorter(result.answer, task: result))
        XCTAssertTrue(shorter.contains("Ring først."))
        XCTAssertTrue(shorter.contains("16.30"))
        XCTAssertNil(AgentMessageDraft.shorter(result.answer + " Ny aftale.", task: result))
    }

    @MainActor func testMissingExplicitRequirementAndUnknownIDsCannotBecomeCompletedDraft() async throws {
        var task = AgentRecord(owner: UUID(), goal: "Skriv en besked fra mig.", model: "test")
        task.messageNotes = AgentMessageDraft.notes(request: task.goal, passages: [
            "KRAV fra mig: Vent med arbejdet, til jeg har godkendt ændringen. Status: Aflevering klokken 10.00."
        ])
        for rejected in [#"{"conditions":[],"facts":[2],"open":[],"omit":[1]}"#,
                         #"{"conditions":[1],"facts":[3],"open":[],"omit":[]}"#,
                         #"{"conditions":[1],"facts":[],"open":[],"omit":[]}"#] {
            do {
                _ = try await AgentMessageDraft.arrange(task, model: { _, _ in rejected })
                XCTFail("Unaccounted-for source ID or explicit requirement")
            } catch PhoneAgentError.invalid { }
        }
        XCTAssertNil(AgentMessageDraft.notes(request: "Skriv en besked og bed dem også ringe inden levering.", passages: ["Pakken er klar."]))
        XCTAssertNil(AgentMessageDraft.notes(request: "Skriv en rapport til teamet.", passages: ["Pakken er klar."]))
        XCTAssertNil(AgentMessageDraft.notes(request: task.goal, passages: [String(repeating: "A", count: 4_001)]))
    }
}
