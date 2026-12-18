import Foundation
import XCTest
@testable import PhoneAgentCore

final class AgentReviewFactsTests: XCTestCase {
    private func note(_ goal: String, _ body: String) throws -> AgentRecord {
        let context = "Tidligere tal 21.45\nRapport.txt\n" + body
        var task = AgentRecord(owner: UUID(), goal: goal, model: "phone", context: context)
        task.requiresArtifact = true
        task.indexSharedPassages([.init(id: UUID(), name: "Rapport.txt", text: body)], in: context)
        let call = AgentCall(tool: "source_read", input: "0")
        task.calls = [call]
        task.receipts = [.init(call: call, output: try AgentSourceAccess.attachment(context, input: "0"), verified: true)]
        return task
    }

    func testVerbatimProjectionOfOneReadNeedsNoSecondModelOpinion() throws {
        for (request, wanted, omitted) in [
            ("Læs bilaget og gem en note med navn og starttidspunkt. Udelad frokosten.", "Kurset Atlas starter kl. 08:42.", "Frokost 12.30."),
            ("Brug filen og gem notat med mødets titel og starttid. Spring middagen over.", "Mødet Aurora begynder 16.25.", "Middag 18.00."),
            ("Gem dato i en fil. Udelad beløbet.", "Dato 18/3/2027.", "Beløb 1400."),
            ("Gem antal i et dokument. Udelad prisen.", "Antal 72.", "Pris 34."),
            ("Gem pris i et dokument. Udelad vægten.", "Pris 18,99 kr.", "Vægt 14.")
        ] {
            let task = try note(request, wanted + " " + omitted)
            XCTAssertTrue(AgentResultReview.matchesVerifiedDraft(wanted, task: task), request)
            for changed in [wanted + " " + omitted, wanted + " Intet andet.", String(wanted.dropLast(2))] {
                XCTAssertFalse(AgentResultReview.matchesVerifiedDraft(changed, task: task), changed)
            }
        }
    }

    func testDoubleConsonantBeforeDanishDefiniteEnding() {
        let request = "Skriv oplysningerne kort. Udelad antallet."
        XCTAssertTrue(AgentDraftEvidence.containsExcludedField(in: "Antallet er 12", request: request))
        XCTAssertTrue(AgentDraftEvidence.containsExcludedField(in: "Antal 12", request: request))
        XCTAssertFalse(AgentDraftEvidence.containsExcludedField(in: "Deltagerantal 12", request: request))
        XCTAssertFalse(AgentDraftEvidence.containsExcludedField(in: "Antal 12", request: "Udelad ikke antallet."))
        XCTAssertNil(AgentDraftEvidence.excludingFields(in: "Antal 12 og pris 85.", request: request))
        XCTAssertEqual(AgentDraftEvidence.excludingFields(in: "Lokale C. Antal 12.", request: request), "Lokale C.")
    }

    func testDoesNotBypassReviewForChangedScopeOrSource() throws {
        let wanted = "Dato 14/07/2029."
        let source = wanted + " Antal 7."
        let request = "Gem dato i en fil. Udelad antallet."
        for goal in [request + " Oversæt til tysk.", "Gem dato og pris. Udelad antallet.",
                     "Gem dato som en tabel. Udelad antallet.", "Gem alle oplysningerne.",
                     "Gem dato. Udelad ikke antallet.", "Gem dato med overskrift. Udelad antallet."] {
            XCTAssertFalse(AgentResultReview.matchesVerifiedDraft(wanted, task: try note(goal, source)), goal)
        }
        let task = try note(request, source)
        XCTAssertTrue(AgentResultReview.matchesVerifiedDraft(wanted, task: task))
        var changed = task
        changed.deletedResults.insert(task.receipts[0].id)
        XCTAssertFalse(AgentResultReview.matchesVerifiedDraft(wanted, task: changed))
        changed = task
        changed.context += "Ny dato"
        XCTAssertFalse(AgentResultReview.matchesVerifiedDraft(wanted, task: changed))
        changed = task
        changed.clarifications.append("Flyt dagen")
        XCTAssertFalse(AgentResultReview.matchesVerifiedDraft(wanted, task: changed))
        changed = task
        changed.receipts = [.init(call: task.calls[0], output: task.receipts[0].output, verified: false)]
        XCTAssertFalse(AgentResultReview.matchesVerifiedDraft(wanted, task: changed))
        changed = task
        changed.receipts.append(task.receipts[0])
        XCTAssertFalse(AgentResultReview.matchesVerifiedDraft(wanted, task: changed))
    }

    func testReviewHintsKeepCompoundValuesAndNeverUseUnrelatedConversation() throws {
        let task = try note("Gem et kort referat. Udelad beløbet.", "Kursus 14/8 fra 09:14. Beløb 13,99.")
        let facts = try XCTUnwrap(AgentReviewFacts(task))
        let hint = facts.reviewHint("Begejstret den 14/8 kl. 09:14 og 21.45.")
        XCTAssertTrue(hint.contains("14/8"))
        XCTAssertTrue(hint.contains("09:14"))
        XCTAssertTrue(hint.contains("fravalgte felter: 13,99"))
        XCTAssertFalse(hint.contains("21.45"))
        XCTAssertFalse(facts.reviewHint("Kursus den 14/9 kl. 09:41").contains("09:14"))
        let prompt = try XCTUnwrap(AgentResultReview.singleSource(task, candidate: "Kursus 14/8 fra 09:14.", purpose: .document))
        XCTAssertTrue(prompt.contains("fravalgte felter: 13,99"))
        XCTAssertTrue(prompt.contains("Beløb 13,99.")) // Preserve original source
        XCTAssertFalse(AgentResultReview.matchesVerifiedDraft("Kursus 14/8 fra 09:14.", task: task))
    }

    func testNoAutomaticAcceptanceOfEmbeddedDirectivesOrUnresolvedFacts() throws {
        let goal = "Gem antal i et dokument. Udelad prisen."
        for wanted in ["Antal 14, send til leverandør.", "Antal måske 13.", "Antal 7 eller 9.", "Antal ukendt."] {
            let task = try note(goal, wanted + " Pris 18.")
            XCTAssertFalse(AgentResultReview.matchesVerifiedDraft(wanted, task: task))
        }
    }
}
