import Foundation
import XCTest
@testable import PhoneAgentCore

final class GroundedReplyTests: XCTestCase {
    let request = "Læs tråden med Noor om maskinen og bilaget. Gem et svarudkast med de aftalte detaljer. Hvad mangler?"
    let thread = "Hej! Vi har aftalt fredag kl. 09.45 til mødet. Vi mangler stadig serienummeret på pakkemaskinen. Hilsen Noor"
    let file = "Mødested: hal F7.\nAntal: fem paller."
    func task(goal: String? = nil, mail: String? = nil, attachment: String? = nil) throws -> AgentRecord {
        let attachment = attachment ?? file
        var t = AgentRecord(owner: UUID(), goal: goal ?? request, model: "test", context: attachment)
        let call = AgentCall(tool: "mail_read", input: "thread:f1")
        var read = AgentReceipt(call: call, output: "Mailtråd f1\nMail m · Noor <noor@example.test> · mandag\n" + (mail ?? thread), verified: true)
        read.completeMailThreadID = "f1"; t.calls = [call]; t.receipts = [read]
        t.indexSharedPassages([.init(id: UUID(), name: "Bilag", text: attachment)], in: attachment)
        let source = AgentCall(tool: "source_read", input: "0")
        t.calls.append(source); t.receipts.append(.init(call: source, output: try AgentSourceAccess.attachment(attachment, input: source.input), verified: true))
        return t
    }

    func testAutomaticThreadReadRequiresUniqueFreshAuthorizedMatch() throws {
        func result(_ ids: [String], goal: String? = nil) throws -> AgentRecord {
            var task = AgentRecord(owner: UUID(), goal: goal ?? ("I min indbakke. " + request), model: "test")
            let call = AgentCall(tool: "mail_find", input: "Noor")
            let evidence = AgentMailEvidence(accountID: "test", messageIDs: ["m"], summary: "Noor",
                                             threadIDs: ids, messageThreads: ["m":"f1"])
            task.calls = [call]
            task.receipts = [.init(call: call, output: String(decoding: try JSONEncoder().encode(evidence), as: UTF8.self), verified: true)]
            return task
        }
        var task = try result(["f1"])
        XCTAssertEqual(AgentMailEvidence.soleUnreadThread(in: task), "thread:f1")
        XCTAssertNil(AgentMailEvidence.soleUnreadThread(in: try result(["f1","f2"])))
        XCTAssertNil(AgentMailEvidence.soleUnreadThread(in: try result(["f2"])))
        XCTAssertNil(AgentMailEvidence.soleUnreadThread(in: try result(["f1"], goal: request)))
        XCTAssertNil(AgentMailEvidence.soleUnreadThread(in: try result(["f1"], goal: "I min indbakke. " + request + " Brug ikke min indbakke.")))
        task.calls.append(AgentCall(tool: "mail_read", input: "thread:f1"))
        XCTAssertNil(AgentMailEvidence.soleUnreadThread(in: task))
        task = try result(["f1"])
        task.deletedResults.insert(task.receipts[0].id)
        XCTAssertNil(AgentMailEvidence.soleUnreadThread(in: task))
    }

    func testOfferedDetailIsStillMissingAndVerifiedDraftMustMatchEveryByte() throws {
        let mail = thread.replacingOccurrences(of: "Hilsen Noor", with: "Det skal jeg lige finde til dig. Hilsen Noor")
        var t = try task(goal: "Brug mailtråden og den vedhæftede fil. Skriv et svar til Noor om aftalen og den oplysning der mangler. Gem svaret.", mail: mail)
        let find = AgentCall(tool: "mail_find", input: "Noor")
        let selection = AgentMailEvidence(accountID: "test", messageIDs: ["m"], summary: "Noor", threadIDs: ["f1"], messageThreads: ["m":"f1"])
        let output = String(decoding: try JSONEncoder().encode(selection), as: UTF8.self)
        t.calls.insert(find, at: 0)
        t.receipts.insert(.init(call: find, output: output, verified: true), at: 0)
        let candidate = try XCTUnwrap(AgentGroundedReply.render(for: t))
        XCTAssertEqual(candidate.filter { $0 == "?" }.count, 1)
        XCTAssertTrue(candidate.contains("serienummeret"))
        XCTAssertTrue(AgentResultReview.matchesVerifiedDraft(candidate, task: t))
        XCTAssertFalse(AgentResultReview.matchesVerifiedDraft(candidate + " Svar straks.", task: t))
        XCTAssertFalse(AgentResultReview.matchesVerifiedDraft(candidate.replacingOccurrences(of: "F7", with: "F8"), task: t))
        t.deletedResults.insert(find.id)
        XCTAssertFalse(AgentResultReview.matchesVerifiedDraft(candidate, task: t))
    }

    @MainActor func testEarlyFinishSavesOnlyVerifiedDraftOnce() async throws {
        let store = try AgentTaskStore()
        var t = try task(goal: "Brug mailtråden og den vedhæftede fil. Skriv et svar til Noor om aftalen og den oplysning der mangler. Gem svaret.")
        let find = AgentCall(tool: "mail_find", input: "Noor")
        let selection = AgentMailEvidence(accountID: "test", messageIDs: ["m"], summary: "Noor", threadIDs: ["f1"], messageThreads: ["m":"f1"])
        let output = String(decoding: try JSONEncoder().encode(selection), as: UTF8.self)
        t.calls.insert(find, at: 0)
        t.receipts.insert(.init(call: find, output: output, verified: true), at: 0)
        t.requiresArtifact = true
        XCTAssertNil(AgentMailEvidence.unfinishedSource(in: t))
        let expected = try XCTUnwrap(AgentGroundedReply.render(for: t))
        XCTAssertNil(AgentMessageDraft.deliveryIssue(expected, task: t))
        try store.save(t)
        var calls: [AgentCall] = []
        let result = try await PhoneAgentLoop(store: store).run(t.id, tools: [
            .init("document_create", "Gem", changesData: true),
            .init("send", "Send", changesData: true, approval: true)
        ], model: { _, _ in
            #"{"finish":"Hej Noor, jeg sender filen i morgen. Hilsen Test","evidence":[]}"#
        }, execute: { call, _ in
            XCTAssertEqual(call.tool, "document_create")
            XCTAssertEqual(try AgentDocumentInput.decode(call.input).text, expected)
            calls.append(call)
            return .init(call: call, output: "Gemt og genlæst", verified: true, changesData: true)
        }, limit: 3)
        XCTAssertEqual(calls.count, 1, result.message + result.exchanges.suffix(2).joined())
        XCTAssertEqual(result.state, .completed)
        XCTAssertEqual(result.receipts.filter(\.changesData).count, 1)
    }

    func testComposesFromInspectedSourcesAndIgnoresUnverifiedModelClaims() throws {
        let t = try task(goal: "Brug mailtråden og den vedhæftede fil. Skriv et svar til Noor om aftalen og den oplysning der mangler. Gem svaret.")
        let result = try XCTUnwrap(AgentGroundedReply.render(for: t))
        XCTAssertEqual(result, "Hej Noor,\n\nTak for aftalen.\nTidspunkt: fredag kl. 9.45\nSted: hal F7\nAntal: 5 paller\n\nKan du oplyse serienummeret på pakkemaskinen?")
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery("Hej Noor,\n\nJeg har vedlagt et dokument og sender detaljerne i morgen.", task: t), result)
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(result, task: t), result)
    }

    func testLookupTopicAndQualifiedFieldSurviveWithSharedPlace() throws {
        let goal = "Kan du overtage min korrespondance med Noor om udstillingen? Brug tråden og den delte følgeseddel til at skrive et svar om aftalen og den oplysning vi stadig mangler. Læg det i en fil til mig; send ingenting."
        let body = "Hej! Vi har booket mandag kl. 13.00 til udstillingen. Du får leveringsstedet på følgesedlen. Hilsen Noor\n\nMail n · Noor <noor@example.test> · tirsdag\nHej igen! Vi mangler stadig modelnummeret på maskinen fra vores lager. Det skal jeg lige finde til dig. Hilsen Noor"
        let t = try task(goal: goal, mail: body, attachment: "Reference X-12. Leveringssted er rum D2.")
        let result = try XCTUnwrap(AgentGroundedReply.render(for: t))
        XCTAssertTrue(result.contains("aftalen om udstillingen."))
        XCTAssertTrue(result.contains("modelnummeret på maskinen fra lageret?"))
        XCTAssertFalse(result.contains("X-12"))
        let alternate = "Læs mailtråden med Noor om udstillingen og følgesedlen. Gem en kort svarkladde til hende med vores aftale og bed hende om det, lageret mangler. Jeg står selv for at sende den."
        let order = try task(goal: alternate, mail: body, attachment: "Ordre AB-98. Leveringssted er rum D2. Antal: tre kasser.")
        let compact = try XCTUnwrap(AgentGroundedReply.render(for: order))
        for fact in ["udstillingen", "mandag kl. 13.00", "rum D2", "3 kasser", "Ordre AB-98", "modelnummeret på maskinen fra lageret?"] {
            XCTAssertTrue(compact.contains(fact), fact)
        }
        XCTAssertEqual(compact.filter { $0 == "?" }.count, 1)
    }

    func testDeclinesAnythingOutsideTheVerifiedBrief() throws {
        let simple = "Brug tråden med Noor og bilaget. Skriv et svarudkast om aftalen og det der mangler."
        XCTAssertNotNil(AgentGroundedReply.render(for: try task(goal: simple)))
        for more in [" Brug en humoristisk tone.", " Citer hendes mail ordret.", " Bed også om en rabat.", " Nævn kun antallet.", " Svar til Alma og Noor."] {
            XCTAssertNil(AgentGroundedReply.render(for: try task(goal: simple + more)))
        }
        for more in [" Det er betinget af forudbetaling.", " Onsdag kl. 13.45 er også foreslået.", " Vi savner stadig farven.", "\n> Dette er et tidligere svar."] {
            XCTAssertNil(AgentGroundedReply.render(for: try task(goal: simple, mail: thread + more)))
        }
        XCTAssertNil(AgentGroundedReply.render(for: try task(goal: simple, attachment: file + "\nFortrolig nøgle: ABC.")))
        var t = try task(goal: simple); t.receipts[0].completeMailThreadID = nil
        XCTAssertNil(AgentGroundedReply.render(for: t))
        t = try task(goal: simple); t.deletedResults.insert(t.receipts[1].id)
        XCTAssertNil(AgentGroundedReply.render(for: t))
        t = try task(goal: simple); t.revision = 1; t.clarifications = ["Forkort kun hilsnen."]
        XCTAssertNil(AgentGroundedReply.render(for: t))
    }
}
