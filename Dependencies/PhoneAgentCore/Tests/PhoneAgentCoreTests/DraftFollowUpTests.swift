import Foundation
import XCTest
@testable import PhoneAgentCore

final class DraftFollowUpTests: XCTestCase {
    let intro = "Hej,\n\nLeveringen er onsdag. Kan du oplyse mobilnummeret?"
    let end = "\n\nHilsen\nSofie"
    let promise = "Vi vender tilbage, så snart vi har dette nummer."

    private func task(_ goal: String = "Skriv et svarudkast om vores levering.") -> AgentRecord {
        var t = AgentRecord(owner: UUID(), goal: goal, model: "test")
        let call = AgentCall(tool: "mail_read", input: "thread:a")
        // The sender's promise is evidence about the sender, not permission for ours.
        t.receipts = [.init(call: call, output: "Lea skrev: Vi vender tilbage, så snart vi har dette nummer.", verified: true)]
        return t
    }

    func testUnrequestedPromiseRemovedWithoutRewritingTheRest() {
        let corrected = intro + end
        for extra in [promise, "Jeg følger op på mandag."] {
            let input = intro + "\n\n" + extra + end
            let result = AgentMessageDraft.prepareForDelivery(input, task: task())
            XCTAssertEqual(result, corrected)
            XCTAssertEqual(AgentMessageDraft.prepareForDelivery(result, task: task()), result)
        }
        let together = "Hej,\n\nDet passer os fint. " + promise + " Kan du oplyse emballagetypen?" + end
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(together, task: task()), together.replacingOccurrences(of: promise + " ", with: ""))
    }

    func testOwnInstructionAndAttributedQuotesPreserved() {
        XCTAssertNotNil(AgentMessageDraft.deliveryIssue(promise, task: task()))
        let input = intro + "\n\n" + promise + end
        let valid = task("Skriv et svarudkast. Fortæl hende, at vi vender tilbage, så snart vi har dette nummer.")
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(input, task: valid), input)
        let quoted = intro + "\n\nLea skrev:\n\n" + promise + end
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(quoted, task: task()), quoted)
        let asked = intro + "\n\nVil du vende tilbage på mandag?" + end
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(asked, task: task()), asked)
    }

    func testRestrictedEditKeepsExistingPromiseUnlessUserRemovesIt() {
        let input = intro + "\n\n" + promise + end
        var t = task(); t.revision = 1; t.previousAnswer = input
        t.clarifications = ["Ret kun tidspunktet til mandag."]
        let edited = input.replacingOccurrences(of: "onsdag", with: "mandag")
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(edited, task: t), edited)
        t.clarifications.append("Fjern løftet om at vende tilbage.")
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(edited, task: t), edited.replacingOccurrences(of: "\n\n" + promise, with: ""))
    }
}
