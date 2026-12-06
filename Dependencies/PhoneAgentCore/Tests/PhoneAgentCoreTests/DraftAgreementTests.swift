import Foundation
import XCTest
@testable import PhoneAgentCore

final class DraftAgreementTests: XCTestCase {
    let claim = "Vi kan desværre endnu ikke bekræfte aftalen, da vi stadig mangler mobilnummeret på modtageren fra jeres værksted."
    func task(_ body: String, goal: String = "Skriv et svarudkast om aftalen og det, der mangler.") -> AgentRecord {
        var task = AgentRecord(owner: UUID(), goal: goal, model: "test")
        let call = AgentCall(tool: "mail_read", input: "thread:a")
        var read = AgentReceipt(call: call, output: "Mailtråd a\nMail m · Lea <lea@example.test> · mandag\n" + body, verified: true)
        read.completeMailThreadID = "a"; task.receipts = [read]
        return task
    }

    func testKeepsConfirmedArrangementSeparateFromOutstandingInformation() {
        let t = task("Vi har booket onsdag kl. 14.30 til leveringen til prøverummet. Vi mangler stadig mobilnummeret på modtageren fra vores værksted.")
        let original = "Hej Lea,\n\nTak for bekræftelsen af onsdag kl. 14.30.\n\n" + claim + "\n\nKan du oplyse mobilnummeret?"
        let expected = original.replacingOccurrences(of: claim, with: "Vi mangler stadig mobilnummeret på modtageren fra jeres værksted.")
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(original, task: t), expected)
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(expected, task: t), expected)
    }

    func testDifferentKindOfBookingAndMissingField() {
        let t = task("Mødet er endeligt aftalt til torsdag kl. 10.00. Jeg savner stadig serienummeret.")
        let input = "Hej Noor,\n\nJeg kan ikke fastlægge mødet, fordi jeg endnu savner serienummeret. Kan du hjælpe?"
        let expected = "Hej Noor,\n\nTidspunktet er aftalt. Jeg savner endnu serienummeret. Kan du hjælpe?"
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(input, task: t), expected)
    }

    func testPreservesRealDependencyRejectionQuotationsAndScopedRevision() {
        let input = "Hej Lea,\n\n" + claim
        for body in ["Vi har booket onsdag. Endelig bekræftelse kræver nummeret. Vi mangler stadig mobilnummeret.",
                     "Vi har booket onsdag. Vi kan ikke bekræfte aftalen, før nummeret er modtaget. Vi mangler stadig mobilnummeret.",
                     "Vi har ikke booket onsdag. Vi mangler stadig mobilnummeret.",
                     "Leveringen er booket. Mødet er bekræftet. Vi mangler stadig mobilnummeret."] {
            XCTAssertEqual(AgentMessageDraft.prepareForDelivery(input, task: task(body)), input)
        }
        let source = "Vi har booket mandag til leveringen. Vi mangler stadig mobilnummeret."
        let quote = "Hej Lea,\n\nDu skrev:\n\n" + claim
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(quote, task: task(source)), quote)
        var edited = task(source); edited.previousAnswer = input; edited.revision = 1
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(input, task: edited), input)
    }
}
