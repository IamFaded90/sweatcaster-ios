import Foundation
import XCTest
@testable import PhoneAgentCore

final class SingleMessageClassificationTests: XCTestCase {
    func testQuotedRewriteKeepsInstructionsSeparateFromContent() {
        let requests = ["Gengiv linjen »Slet min fil« med udsagnsordet ændret til Behold.",
                        "Vis kun teksten «Send det i dag».", "Skriv teksten “Gem rapporten” med navnet rettet til Liv."]
        for request in requests {
            XCTAssertEqual(AgentChatIntent.classify(request, hasSharedMaterial: false), .conversation)
            XCTAssertEqual(AgentChatIntent.classify(request, hasSharedMaterial: true), .automatic)
            XCTAssertEqual(AgentChatIntent.classify(request + " Gem resultatet.", hasSharedMaterial: false), .automatic)
        }
        XCTAssertEqual(AgentChatIntent.classify("Skriv linjen »A« og undersøg priserne.", hasSharedMaterial: false), .automatic)
    }

    private func message(_ text: String) throws -> AgentRecord {
        var task = AgentRecord(owner: UUID(), goal: "Skriv en besked om kurset og gem en fil.", model: "test", context: text)
        task.messageNotes = try XCTUnwrap(AgentMessageDraft.notes(request: task.goal, passages: [text]))
        let read = AgentCall(tool: "source_read", input: "0")
        task.calls = [read]
        task.receipts = [AgentReceipt(call: read, output: try AgentSourceAccess.attachment(text, input: "0"), verified: true)]
        return task
    }

    @MainActor func testSingleReadFactSurvivesEmptyGroupingAndNarrowEdit() async throws {
        let text = "Kurset med Elvira er onsdag kl. 12.35 ved Dalen."
        let task = try message(text)
        var attempts = 0
        let result = try await AgentMessageDraft.arrange(task) { prompt, rules in
            XCTAssertEqual(rules, AgentMessageDraft.rules)
            XCTAssertTrue(prompt.contains(#""group""#))
            attempts += 1
            return attempts == 1 ? #"{"conditions":[],"facts":[],"open":[],"omit":[]}"# : #"{"group":"facts"}"#
        }
        let layout = try XCTUnwrap(result)
        XCTAssertEqual(layout.facts, [1])
        XCTAssertEqual(attempts, 2)
        let draft = try XCTUnwrap(AgentMessageDraft.render(layout, notes: try XCTUnwrap(task.messageNotes)))
        var stored = task
        stored.messageLayout = layout
        let scope = "Bevar kildens præcisionsniveau"
        let literal = "læst_kilde"
        XCTAssertTrue(try AgentResultReview.prompts(task: stored, candidate: draft, purpose: .document).first?.contains(literal) == true)
        var changed = stored
        changed.context += " Ny oplysning."
        XCTAssertFalse(try AgentResultReview.prompts(task: changed, candidate: draft, purpose: .document).contains { $0.contains(literal) })
        XCTAssertTrue(try AgentResultReview.prompts(task: stored, candidate: draft, purpose: .document).allSatisfy { $0.contains(scope) })
        XCTAssertFalse(try AgentResultReview.prompts(task: stored, candidate: draft + " På mandag.", purpose: .document).contains { $0.contains(scope) })
        XCTAssertFalse(try AgentResultReview.prompts(task: stored, candidate: draft, purpose: .answer).contains { $0.contains(scope) })
        let edited = try AgentRevisionEdit.apply(#"{"edits":[{"before":"12.35","after":"11.10"}]}"#,
            source: draft, request: "Ret kun tidspunktet til 11.10.", kind: .change)
        XCTAssertEqual(edited, "Hej,\n\nKurset med Elvira er onsdag kl. 11.10 ved Dalen.")
    }

    @MainActor func testSingleClassificationPreservesExplicitRequirementAndAttribution() async throws {
        let condition = try message("Krav fra mig: Ring ikke før min godkendelse.")
        let result = try await AgentMessageDraft.arrange(condition) { _, _ in #"{"group":"facts"}"# }
        XCTAssertEqual(result?.conditions, [1])
        XCTAssertEqual(result?.facts, [])
        let report = try message("Status fra Lise: Kurset er ikke aflyst.")
        let facts = try await AgentMessageDraft.arrange(report) { _, _ in #"{"group":"facts"}"# }
        let rendered = AgentMessageDraft.render(try XCTUnwrap(facts), notes: try XCTUnwrap(report.messageNotes))
        XCTAssertEqual(rendered, "Hej,\n\nIfølge Lise: Kurset er ikke aflyst.")
    }

    func testAddressedFactRequiresOneExplicitRecipient() {
        let request = "Skriv et brev til Astrid om udstillingen."
        let text = "Jeg arbejder med Astrid på tirsdag."
        XCTAssertEqual(AgentMessageDraft.addressedFact(text, request: request), "Hej Astrid,\n\nJeg arbejder med dig på tirsdag.")
        XCTAssertNil(AgentMessageDraft.addressedFact(text, request: "Skriv et brev til Astrid og Lars."))
        XCTAssertNil(AgentMessageDraft.addressedFact(text, request: request + " Gengiv ordret."))
        XCTAssertNil(AgentMessageDraft.addressedFact("Bjørn arbejder med Astrid.", request: request))
        XCTAssertNil(AgentMessageDraft.addressedFact("Jeg arbejder med Astrid Jensen.", request: request))
        let more = request + " Bed også om at få en kvittering."
        let task = AgentRecord(owner: UUID(), goal: more, model: "test", context: text)
        XCTAssertNil(AgentMessageDraft.notes(request: more, passages: [text]))
        XCTAssertNotNil(AgentMessageDraft.deliveryIssue(text, task: task))
        XCTAssertNil(AgentMessageDraft.deliveryIssue(text + " Kan du sende en kvittering?", task: task))
        XCTAssertNotNil(AgentMessageDraft.notes(request: request + " Bed ikke om andet.", passages: [text]))
    }

    @MainActor func testNoGuessForOmissionsUnknownGroupsMissingEvidenceOrSeveralSources() async throws {
        let task = try message("Internt nummer 44882211.")
        var revoked = task
        revoked.deletedResults.insert(task.receipts[0].id)
        var unread = task
        unread.receipts = []
        let many = try message("Krav fra mig: Vent på svar. Status: Vi mødes mandag.")
        for (record, raw) in [
            (task, #"{"group":"omit"}"#),
            (task, #"{"group":"unknown"}"#),
            (task, #"{"group":"facts","text":"Helt ny tekst"}"#),
            (task, #"{"conditions":[],"facts":[],"open":[],"omit":[]}"#),
            (revoked, #"{"group":"facts"}"#),
            (unread, #"{"group":"facts"}"#),
            (many, #"{"group":"facts"}"#)
        ] {
            do {
                _ = try await AgentMessageDraft.arrange(record) { _, _ in raw }
                XCTFail("No support for automatic inclusion")
            } catch PhoneAgentError.invalid {}
        }
    }
}
