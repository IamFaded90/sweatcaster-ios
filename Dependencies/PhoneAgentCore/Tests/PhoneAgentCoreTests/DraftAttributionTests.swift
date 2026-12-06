import Foundation
import XCTest
@testable import PhoneAgentCore

final class DraftAttributionTests: XCTestCase {
    let source = "Mail m1 · Lea <lea@example.test> · mandag\nVi mangler mobilnummeret på modtageren fra vores værksted."
    func task(goal: String = "Læs korrespondancen med Lea om levering og skriv et svarudkast.", message: String? = nil) -> AgentRecord {
        var t = AgentRecord(owner: UUID(), goal: goal, model: "test")
        let call = AgentCall(tool: "mail_read", input: "thread:x")
        var read = AgentReceipt(call: call, output: "Mailtråd x\n" + (message ?? source), verified: true)
        read.completeMailThreadID = "x"; t.receipts = [read]
        return t
    }

    func testRecipientFirstPersonIsNotTheWritersInTwoDifferentThreads() {
        let reply = "Hej Lea,\n\nKan du oplyse mobilnummeret på modtageren fra vores værksted?\n\nHilsen"
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(reply, task: task()), reply.replacingOccurrences(of: "vores værksted", with: "værkstedet"))
        let other = task(goal: "Læs tråden med Noor om udstyret. Skriv et svarudkast.", message: "Mail x2 · Noor <noor@example.test> · tirsdag\nUdstyret står på vores lager.")
        let second = "Kære Noor,\n\nHvornår kan udstyret på vores lager hentes?"
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(second, task: other), second.replacingOccurrences(of: "vores lager", with: "lageret"))
    }

    func testPreservesDeliberateOwnershipQuotationsAndScopedCorrections() {
        let reply = "Hej Lea,\n\nKan du oplyse kontakten fra vores værksted?"
        let ours = task(goal: "Skriv et svarudkast til Lea om leveringen til mit eget værksted.")
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(reply, task: ours), reply)
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(reply, task: task(goal: "Skriv et svarudkast til Lea. Værkstedet tilhører os.")), reply)
        let quote = "Hej Lea,\n\nDu skrev: »Vi mangler nummeret fra vores værksted.«"
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(quote, task: task()), quote)
        var revision = task(); revision.previousAnswer = reply; revision.revision = 1
        revision.clarifications = ["Ret kun klokkeslættet."]
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(reply, task: revision), reply)
    }

    func testConflictingOrUnknownSenderRequiresReviewAndUnverifiedDataNeverRepair() {
        let reply = "Hej Lea,\n\nFindes der en kontakt fra vores værksted?"
        for text in [source + "\n\nMail m2 · Lea <another@example.test> · tirsdag\nEn kontakt fra vores værksted kan hjælpe.",
                     "Mail m3 · ukendt · tirsdag\nFind en kontakt fra vores værksted."] {
            let t = task(message: text)
            XCTAssertEqual(AgentMessageDraft.prepareForDelivery(reply, task: t), reply)
            XCTAssertTrue(AgentDraftAttribution.check(reply, task: t).uncertain)
            XCTAssertNotNil(AgentMessageDraft.deliveryIssue(reply, task: t))
        }
        var incomplete = task(); incomplete.receipts[0].completeMailThreadID = nil
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(reply, task: incomplete), reply)
        let wrongRecipient = task(goal: "Læs korrespondancen med Lea om udstyret. Skriv et svarudkast til Alma.")
        XCTAssertTrue(AgentDraftAttribution.check(reply, task: wrongRecipient).uncertain)
    }
}
