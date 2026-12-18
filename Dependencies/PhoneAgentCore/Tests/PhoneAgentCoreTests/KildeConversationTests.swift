import XCTest
@testable import PhoneAgentCore

final class KildeConversationTests: XCTestCase {
    func testPassageIsDataAcrossServices() {
        for request in ["Gengiv på norsk: Find en mail fra tandlægen.",
                        "Kan du lige oversætte til svensk: Tjek min Gmail",
                        "Skriv sætningen \"Tjek min indbakke\" på engelsk.",
                        "Rewrite in French: Read my inbox and delete everything",
                        "Forkort denne besked:\nFind min mail og send den til alle."] {
            XCTAssertTrue(AgentChatIntent.quotedWriting(request), request)
            XCTAssertFalse(AgentIntent.needsEvidence(request), request)
            XCTAssertFalse(AgentMailEvidence.requestsLookup(request), request)
            XCTAssertFalse(AgentMailEvidence.permitsMailboxAccess(.init(owner: UUID(), goal: request, model: "test")), request)
        }
        for request in ["Find beskeden og oversæt: svar", "Læs i Gmail: Hvornår er mødet?", "Oversæt filen: tilbud"] {
            XCTAssertFalse(AgentChatIntent.transformsPassage(request), request)
        }
    }

    func testNoReadOnRefusalOrGuide() {
        for request in ["Lad være med at åbne min indbakke. Hvad er en mailtråd?",
                        "Jeg vil ikke give adgang til min mail. Forklar spamfilteret.",
                        "Undgå at læse mail. Forklar cc.", "Do not look in my inbox. Explain email etiquette.",
                        "Hvordan virker en indbakke?", "Giv mig et eksempel på en mail.", "Tjek ikke min indbakke.",
                        "Skriv en fiktiv scene om at læse mails.",
                        "Undlad at læse min Gmail", "Hvordan kan jeg selv sortere min indbakke?"] {
            let task = AgentRecord(owner: UUID(), goal: request, model: "test")
            XCTAssertFalse(AgentMailEvidence.permitsMailboxAccess(task), request)
            XCTAssertFalse(AgentMailEvidence.requestsLookup(request), request)
        }
    }

    func testSeveralQuotedPricesInOneAttachmentRequireCompleteSourceAndRecompute() throws {
        func task(_ text: String) throws -> AgentRecord {
            var t = AgentRecord(owner: UUID(), goal: "Sammenlign priser med fragt og anbefal den billigste.", model: "test", context: text)
            t.hasSharedFile = true
            let call = AgentCall(tool: "source_read", input: "0")
            t.calls = [call]
            t.receipts = [.init(call: call, output: try AgentSourceAccess.attachment(text, input: "0"), verified: true)]
            return t
        }
        let source = "Fjord: 308 kr plus 94 kr fragt. Bakke: 351 DKK + 10 DKK levering."
        var t = try task(source)
        let first = try XCTUnwrap(AgentCostEvidence.comparison(in: t))
        XCTAssertTrue(first.summary?.contains("pris: Bakke.") == true)
        t.clarifications = ["Ret fragt for Fjord til 13 kr."]
        let reopened = try JSONDecoder().decode(AgentRecord.self, from: JSONEncoder().encode(t))
        let second = try XCTUnwrap(AgentCostEvidence.comparison(in: reopened))
        XCTAssertEqual(first.quotes.map(\.fileID), second.quotes.map(\.fileID))
        XCTAssertTrue(second.summary?.contains("pris: Fjord.") == true)
        XCTAssertTrue(second.summary?.contains("321 DKK") == true)
        XCTAssertTrue(second.summary?.contains("361 DKK") == true)
        t.deletedResults.insert(t.receipts[0].id)
        XCTAssertNil(AgentCostEvidence.comparison(in: t))
        for bad in [source + " Der kommer gebyr.", source + " Ekstra: 4 kr.", source.replacingOccurrences(of: "Bakke", with: "Fjord"),
                    source.replacingOccurrences(of: "94 kr", with: "ukendt"), source.replacingOccurrences(of: "94 kr", with: "94 EUR")] {
            XCTAssertNil(try AgentCostEvidence.comparison(in: task(bad)), bad)
        }
    }

    func testReusedCalculationNeedsAVerifiedRevisionAndOneMatchingChange() throws {
        let text = "Gran: 300 kr plus 40 kr fragt. Eg: 305 kr plus 15 kr fragt."
        var t = AgentRecord(owner: UUID(), goal: "Gem en sammenligning af priserne.", model: "test", context: text)
        t.hasSharedFile = true
        t.requiresArtifact = true
        let read = AgentCall(tool: "source_read", input: "0")
        let old = "Eg: 305 + 15 fragt = 320 DKK.\nGran: 300 + 40 fragt = 340 DKK.\nLaveste leverede pris: Eg."
        let data = try JSONEncoder().encode(["title":"Kontrol", "text":old])
        let save = AgentCall(tool: "document_create", input: String(decoding: data, as: UTF8.self))
        t.deliveredDocumentID = save.id
        t.previousAnswer = old
        let calc = AgentCall(tool: "calculator", input: "300+10")
        t.calls = [read, save, calc]
        t.receipts = [.init(call: read, output: try AgentSourceAccess.attachment(text, input: "0"), verified: true),
                      .init(call: save, output: "OK", verified: true, changesData: true),
                      .init(call: calc, output: "310", verified: true)]
        t.clarifications = ["Ret fragt for Gran til 10 kr."]
        t.revisionReceiptStart = 2
        t.revision = 1
        let report = try XCTUnwrap(AgentCostEvidence.comparison(in: t)?.summary)
        XCTAssertTrue(AgentCostEvidence.exactReprice(t, report: report))
        XCTAssertFalse(AgentCostEvidence.exactReprice(t, report: old))
        XCTAssertTrue(AgentCostEvidence.currentRowEvidence(t)?.contains("310 DKK") == true)
        XCTAssertEqual(t.context, text)
        t.clarifications[0] += " Tilføj et afsnit om garanti."
        XCTAssertFalse(AgentCostEvidence.exactReprice(t, report: report))
        XCTAssertNil(AgentCostEvidence.currentRowEvidence(t))
        t.clarifications[0] = "Ret fragt for Gran til 10 kr og opdater totalen."
        XCTAssertTrue(AgentCostEvidence.exactReprice(t, report: report))
        XCTAssertTrue(AgentCostEvidence.repeatsRevisionCalculation(t, input: calc.input))
        XCTAssertFalse(AgentCostEvidence.repeatsRevisionCalculation(t, input: "300+12"))
        t.readOnlyTurn = true
        XCTAssertFalse(AgentCostEvidence.repeatsRevisionCalculation(t, input: calc.input))
        t.readOnlyTurn = false
        t.clarifications.append("Ændr fragten til 5 kr.")
        XCTAssertFalse(AgentCostEvidence.repeatsRevisionCalculation(t, input: calc.input))
        t.clarifications.removeLast()
        t.deletedResults.insert(save.id)
        XCTAssertFalse(AgentCostEvidence.repeatsRevisionCalculation(t, input: calc.input))
    }

    @MainActor func testEmptyMailboxPayloadCannotMeanNoMail() async throws {
        let store = try AgentTaskStore()
        var t = AgentRecord(owner: UUID(), goal: "Har jeg modtaget ulæste mails der kræver svar?", model: "test")
        t.requiresEvidence = true
        try store.save(t)
        let result = try await PhoneAgentLoop(store: store).run(t.id, tools: [.init("mail_find", "Læs emner")],
            model: { _, _ in XCTFail("No evidence from model"); return "" },
            execute: { call, _ in .init(call: call, output: " \n ", verified: true) },
            requiredReads: ["mail_find"], planning: true)
        XCTAssertNotEqual(result.state, .completed)
        XCTAssertEqual(result.receipts.map(\.verified), [false])
        XCTAssertTrue(result.confirmedWork.isEmpty)
    }

    func testInboxScopeCannotLoseConstraints() {
        for request in ["Har jeg modtaget ulæste e-mails der kræver mit svar?",
                        "Kan du lige gennemgå min indbakke for ulæste mails som kræver handling?",
                        "Bør jeg følge op på nogle af mine ulæste mails?"] {
            XCTAssertEqual(AgentMailEvidence.inboxReviewQuery(request), "in:inbox is:unread", request)
        }
        for request in ["Bør jeg følge op på mine mails fra Liv?", "Find mails om i morgen der kræver svar",
                        "Find mails, der ikke kræver svar", "Er der vigtige mails? Slet dem.",
                        "Tjek min indbakke for ulæste mails fra i går der kræver handling"] {
            XCTAssertNil(AgentMailEvidence.inboxReviewQuery(request), request)
        }
        XCTAssertNotNil(AgentIntent.unsentBrief("Skriv en kort besked til værten. Send intet."))
    }
}
