import Foundation
import XCTest
@testable import PhoneAgentCore

final class DraftQuestionTests: XCTestCase {
    private func task(_ mail: String, request: String = "Gem et svarudkast om det aftalte og det, der mangler.") -> AgentRecord {
        var task = AgentRecord(owner: UUID(), goal: request, model: "test")
        let call = AgentCall(tool: "mail_read", input: "thread:sample")
        task.calls = [call]
        task.receipts = [.init(call: call, output: mail, verified: true)]
        return task
    }

    @MainActor func testSingleRepairKeepsSourceDetailsAndSameWriteAfterReopening() async throws {
        let store = try AgentTaskStore()
        var task = task("Vi mangler stadig beslagtypen. Den øvrige aftale er uændret.")
        let text = "Hej Kim,\n\nOnsdag kl. 12 ved port B. Bilaget angiver fem stativer, ikke syv. Vi savner stadig beslagtypen.\n\nVenlig hilsen\nBo"
        let input = try JSONEncoder().encode(["title":"Svar til Kim", "text":text])
        let initial = AgentCall(tool: "document_create", input: String(decoding: input, as: UTF8.self))
        task.pending = initial
        try store.save(task)
        var writes = 0
        let result = try await PhoneAgentLoop(store: store).run(task.id, tools: [.init("document_create", "Gem", changesData: true)], model: { _, _ in
            return #"{"finish":"Kladden er gemt","evidence":[""# + initial.id.uuidString + #""]}"#
        }, execute: { call, _ in
            writes += 1
            XCTAssertEqual(call.id, initial.id)
            let actual = try AgentDocumentInput.decode(call.input)
            XCTAssertEqual(actual.title, "Svar til Kim")
            XCTAssertEqual(actual.text, text.replacingOccurrences(of: "Venlig hilsen", with: "Kan du oplyse beslagtypen?\n\nVenlig hilsen"))
            return .init(call: call, output: actual.text, verified: true, changesData: true)
        })
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(result.state, .completed)
        XCTAssertEqual(try store.load(task.id, owner: task.owner).deliveredDocumentID, initial.id)
    }

    func testOnlyRequestedTimeDoesNotCopyOtherAttachmentFactsOrAddQuestion() {
        let record = task("Vi mangler stadig beslagtypen. Bilaget nævner fem stativer. Portkoden er 1155.",
                          request: "Skriv et svarudkast. Nævn kun tidspunktet, ikke antal eller hvad der mangler.")
        let text = "Hej Kim, vi ses onsdag kl. 12."
        XCTAssertNil(AgentMessageDraft.deliveryIssue(text, task: record))
        XCTAssertNil(AgentDraftQuestion.insert(in: text, task: record))
    }

    func testRealRecipientRequestIsRecognizedWithoutAddingAnotherQuestion() {
        let record = task("Vi mangler stadig serienummeret på måleudstyret fra vores lager.")
        let original = """
        Hej Nora,

        Vi bekræfter, at afhentningen er aftalt til fredag kl. 09.15. Stedet for afhentning er hal F3 (som står på pakkelisten).

        Vi mangler stadig serienummeret på måleudstyret fra jeres lager. Bede om, at du sender dette til os, så snart du har fundet det frem.

        Antal: 4 paller.

        Med venlig hilsen,
        Din assistent
        """
        XCTAssertNil(AgentMessageDraft.deliveryIssue(original, task: record))
        XCTAssertEqual(AgentDraftQuestion.insert(in: original, task: record), original)
        let doubled = original.replacingOccurrences(of: "Med venlig hilsen", with: "Kan du oplyse serienummeret?\n\nMed venlig hilsen")
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(doubled, task: record), original)
        let infinitive = "Som du nævnte, mangler vi stadig serienummeret på måleudstyret fra jeres lager. Bede om at sende dette nummer, så vi kan afslutte processen."
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(infinitive + "\n\nKan du oplyse serienummeret?", task: record), infinitive)
        let statement = "Vi mangler stadig serienummeret på måleudstyret fra jeres lager."
        for ask in ["Jeg håber, du kan finde det frem til mig, når du har tid.",
                    "Det ville være en hjælp, hvis I kunne fremskaffe det.",
                    "Vi ville sætte pris på, hvis du kunne videregive serienummeret fra lageret."] {
            let body = statement + " " + ask
            XCTAssertNil(AgentMessageDraft.deliveryIssue(body, task: record))
            XCTAssertEqual(AgentDraftQuestion.insert(in: body, task: record), body)
            XCTAssertEqual(AgentMessageDraft.prepareForDelivery(body + "\n\nKan du oplyse serienummeret?", task: record), body)
        }
        XCTAssertFalse(AgentDraftQuestion.alreadyRequested(in: statement + " Jeg håber, jeg selv kan finde det.", task: record))
        XCTAssertFalse(AgentDraftQuestion.alreadyRequested(in: statement + " Jeg håber, du kan finde en parkeringsplads.", task: record))
    }

    func testOnlyAnUnqualifiedRepeatOfTheSameOpenFieldIsRemoved() {
        let record = task("Vi mangler stadig mobilnummeret på modtageren.", request: "Gem en svarkladde om det, der mangler.")
        let original = "Hej Kim,\n\nModtageren kommer på tirsdag. Vil du oplyse modtagerens mobilnummer? Kan du også sende farvekoden?"
        let repeatAtEnd = original + " Kan du oplyse mobilnummeret?"
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(repeatAtEnd, task: record), original)
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(original, task: record), original)
        let distinct = "Kan du oplyse modtagerens mobilnummer? Kan du oplyse chaufførens mobilnummer?"
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(distinct, task: record), distinct)
        let qualified = "Kan du oplyse modtagerens mobilnummer fra værkstedet?"
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(qualified + " Vil du sende modtagerens mobilnummer fra værkstedet?", task: record), qualified)
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery("Hvad er mobilnummeret? Send os nummeret.", task: record), "Hvad er mobilnummeret?")
        let next = "Hvilket mobilnummer har modtageren? Send os desuden ordrenummeret."
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(next, task: record), next)
        let quote = "Kim skrev: »Kan du oplyse mobilnummeret?«\n\nKan du oplyse mobilnummeret?"
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(quote, task: record), quote)
        var correction = record
        correction.previousAnswer = repeatAtEnd
        correction.clarifications = ["Ret kun klokkeslættet."]
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(repeatAtEnd, task: correction), repeatAtEnd)
    }

    func testDeliberatelyAttachedTranscriptUsesCompleteReadWithoutAnAccount() throws {
        let body = "Vi mangler stadig mobilnummeret på modtageren."
        let slip = "Ordre XS-21. Antal: fire kasser."
        let context = body + "\n\n" + slip
        var t = AgentRecord(owner: UUID(), goal: "Læs den vedhæftede mailtråd og bilaget. Gem en svarkladde om det, der mangler.", model: "test", context: context)
        t.indexSharedPassages([.init(id: UUID(), name: "Mailtråden.txt", text: body), .init(id: UUID(), name: "Følgeseddel.txt", text: slip)], in: context)
        let doubled = "Vil du oplyse modtagerens mobilnummer? Kan du oplyse mobilnummeret?"
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(doubled, task: t), doubled)
        let read = AgentCall(tool: "source_read", input: "0")
        t.calls = [read]
        t.receipts = [.init(call: read, output: try AgentSourceAccess.attachment(context, input: "0"), verified: true)]
        XCTAssertFalse(AgentMailEvidence.permitsMailboxAccess(t))
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(doubled, task: t), "Vil du oplyse modtagerens mobilnummer?")
        t.deletedResults.insert(read.id)
        XCTAssertEqual(AgentMessageDraft.prepareForDelivery(doubled, task: t), doubled)
    }

    func testReceivingAMessageDoesNotImplyReceivingTheMissingItem() {
        let record = task("Vi mangler stadig beslagtypen.")
        let draft = "Jeg har modtaget din besked om, at I stadig mangler beslagtypen."
        XCTAssertTrue(AgentDraftQuestion.insert(in: draft, task: record)?.contains("Kan du oplyse beslagtypen?") == true)
        XCTAssertNil(AgentDraftQuestion.insert(in: "Vi har modtaget beslagtypen.", task: record))
        XCTAssertNil(AgentDraftQuestion.insert(in: "Jeg har modtaget din besked om, at vi har nu modtaget beslagtypen.", task: record))
    }

    func testReplaysRealFourBRecipientDraftWithAllItsOriginalFacts() throws {
        // The text below is the local four-billion-parameter model's actual fifth
        // response to a fictional thread, before its rewrite lost the quantity.
        let original = "Hej Lea,\n\nTak for aftalen om levering til prøverummet på onsdag kl. 14.30. Leveringsstedet er port J2, og forsendelsen omfatter tre kasser, som angivet i følgesedlen.\n\nVi har stadig brug for din oplysning om modtagerens mobilnummer fra værkstedet, så vi kan sikre, at leveringen bliver modtaget korrekt.\n\nHilsen\n[Deres navn]\n"
        let record = task("Hej igen! Vi mangler stadig mobilnummeret på modtageren fra vores værksted. Det skal jeg lige finde til dig. Hilsen Lea")
        XCTAssertEqual(AgentMessageDraft.deliveryIssue(original, task: record), AgentDraftQuestion.missing)
        let corrected = try XCTUnwrap(AgentDraftQuestion.insert(in: original, task: record))
        XCTAssertEqual(corrected.replacingOccurrences(of: "Kan du oplyse mobilnummeret?\n\n", with: ""), original)
        XCTAssertNil(AgentMessageDraft.deliveryIssue(corrected, task: record))
    }

    func testUnverifiedConflictingNegativeOrPrivateFactsAreNotPromotedToQuestions() {
        let text = "Vi venter stadig på beslagtypen."
        for mail in ["Vi mangler ikke beslagtypen.", "Vi mangler stadig beslagtypen. Vi har nu modtaget beslagtypen.",
                     "Vi mangler stadig beslagtypen. Det har vi siden fundet.", "Jeg mangler portkoden.",
                     "Vi mangler beslagtypen og portkoden."] {
            XCTAssertNil(AgentDraftQuestion.insert(in: text, task: task(mail)), mail)
        }
        var record = task("Vi mangler stadig beslagtypen.")
        record.deletedResults.insert(record.receipts[0].id)
        XCTAssertNil(AgentDraftQuestion.insert(in: text, task: record))
    }

    func testUnrequestedDeadlineOnAnOtherwiseUsableRequest() throws {
        let body = "Hej Kim,\n\nVi mangler stadig beslagtypen.\n\nVi vil gerne sikre os, at vi har den korrekte type, før mødet. Kan du oplyse den?"
        let record = task("Vi mangler stadig beslagtypen. Det skal jeg lige finde.")
        let corrected = try XCTUnwrap(AgentDraftQuestion.insert(in: body, task: record))
        XCTAssertEqual(corrected, body.replacingOccurrences(of: ", før mødet", with: ""))
        for qualified in [
            "Vi vil kun sikre os, at vi har den korrekte type, før mødet.",
            "Kim skrev: »Vi vil gerne sikre os, at vi har den korrekte type, før mødet.«"
        ] {
            let draft = "Vi mangler beslagtypen.\n\n" + qualified
            XCTAssertNil(AgentDraftQuestion.insert(in: draft, task: record))
        }
        let sourced = task("Vi mangler beslagtypen. Fristen er senest kl. 12.")
        XCTAssertNil(AgentDraftQuestion.insert(in: body, task: sourced))
    }

    func testRealV21DraftReplacesOnlyTheUnsupportedDeadlineAndApprovalParagraph() throws {
        let prefix = "Hej Lea,\n\nTak for aftalen om levering til prøverummet på onsdag kl. 14.30. Leveringsstedet er port J2, og forsendelsen omfatter tre kasser, som angivet i følgesedlen.\n\n"
        let unfounded = "Vi har stadig brug for din oplysning om modtagerens mobilnummer fra værkstedet, for at vi kan sikre, at leveringen bliver godkendt og modtaget korrekt. Vær venlig at sende dette inden leveringen."
        let ending = "\n\nHilsen\n[Navn]\n"
        let original = prefix + unfounded + ending
        let record = task("Hej igen! Vi mangler stadig mobilnummeret på modtageren fra vores værksted. Det skal jeg lige finde til dig. Hilsen Lea")
        XCTAssertEqual(AgentMessageDraft.deliveryIssue(original, task: record), AgentDraftQuestion.missing)
        let fixed = try XCTUnwrap(AgentDraftQuestion.insert(in: original, task: record))
        XCTAssertEqual(fixed, prefix + "Kan du oplyse modtagerens mobilnummer fra værkstedet?" + ending)
        XCTAssertNil(AgentMessageDraft.deliveryIssue(fixed, task: record))

        let mixed = prefix + "Ekstra etiket er vigtig. " + unfounded + ending
        XCTAssertNil(AgentDraftQuestion.insert(in: mixed, task: record))
        let legitimate = task("Vi mangler stadig mobilnummeret. Modtagerens mobilnummer skal være hos os inden leveringen.")
        let agreed = "Vi mangler stadig modtagerens mobilnummer. Vær venlig at sende dette inden leveringen."
        XCTAssertNil(AgentMessageDraft.deliveryIssue(agreed, task: legitimate))
        XCTAssertNil(AgentDraftQuestion.insert(in: original, task: legitimate))
        let negated = task("Vi mangler stadig mobilnummeret. Det er ikke nødvendigt at få det inden leveringen.")
        XCTAssertNotNil(AgentMessageDraft.deliveryIssue(agreed, task: negated))
    }
}
