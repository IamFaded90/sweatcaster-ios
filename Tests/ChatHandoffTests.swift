import XCTest
@testable import SweatCaster

final class ChatNavigationTests: XCTestCase {
    func testSpecializationOnlyRunsAtPhoneAutoSend() {
        for mask in 0..<64 {
            XCTAssertEqual(ChatHandoff.canSpecialize(onPhone: mask & 1 != 0, automatic: mask & 2 != 0,
                    explicit: mask & 4 != 0, demo: mask & 8 != 0, companion: mask & 16 != 0,
                    lowPower: mask & 32 != 0), mask == 3)
        }
    }

    func testOnlyThanksCanBeSkippedToReachAnOwnerScopedPhoneTask() {
        let owner = UUID(), id = UUID()
        let prior = ChatTurn(prompt: "Mit dokument", reply: "Teksten", source: "Telefon",
                             phoneTaskID: id, agentOwnerID: owner, attachedFileName: "min.pdf")
        let thanks = ChatTurn(prompt: "Mange tak!", reply: "Velbekomme", source: "Telefon", agentOwnerID: owner)
        let question = ChatTurn(prompt: "Hvorfor regner det?", reply: "Vand", source: "Telefon", agentOwnerID: owner)
        XCTAssertEqual(ChatHandoff.beforeThanks(in: [prior, thanks], owner: owner)?.phoneTaskID, id)
        XCTAssertNil(ChatHandoff.beforeThanks(in: [prior], owner: owner))
        XCTAssertNil(ChatHandoff.beforeThanks(in: [prior, question, thanks], owner: owner))
        XCTAssertNil(ChatHandoff.beforeThanks(in: [prior, thanks], owner: UUID()))
        var boundary = thanks
        boundary.source = "PC"
        XCTAssertNil(ChatHandoff.beforeThanks(in: [prior, boundary], owner: owner))
        boundary = thanks
        boundary.branchSource = "Telefon"
        XCTAssertNil(ChatHandoff.beforeThanks(in: [prior, boundary], owner: owner))
        boundary = thanks
        boundary.notice = "Afbrudt"
        XCTAssertNil(ChatHandoff.beforeThanks(in: [prior, boundary], owner: owner))
    }

    func testFeedbackFollowsStoredLocalAutoAnswerOnly() throws {
        let owner = UUID()
        var saved = ChatTurn(prompt: "Emne", reply: "Tekst", source: "Telefon",
                             replyModelID: "original", agentOwnerID: owner, specialistRole: "agent")
        let reopened = try JSONDecoder().decode(ChatTurn.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(ChatHandoff.feedbackModel(reopened, owner: owner), "original")
        XCTAssertNil(ChatHandoff.feedbackModel(reopened, owner: UUID()))
        let branch = try XCTUnwrap(ChatHandoff.branch([saved], through: saved.id, owner: owner,
                                                   taskSources: [:], local: "Telefon")?.last)
        XCTAssertNil(ChatHandoff.feedbackModel(branch, owner: owner))
        saved.source = "PC"
        XCTAssertNil(ChatHandoff.feedbackModel(saved, owner: owner))
        saved.source = "Telefon"
        saved.notice = "Afbrudt"
        XCTAssertNil(ChatHandoff.feedbackModel(saved, owner: owner))
        saved.notice = nil
        saved.specialistRole = nil
        XCTAssertNil(ChatHandoff.feedbackModel(saved, owner: owner))
    }

    func testBranchUsesCompletedOwnerTextOnlyAndHasNoTaskOrApproval() throws {
        let owner = UUID(), task = UUID()
        let older = ChatTurn(prompt: "Budget?", reply: "500 kr.", source: "PC", agentOwnerID: owner)
        let chosen = ChatTurn(prompt: "Hvad fandt du?", reply: "Tre tilbud", favorite: true,
                              phoneTaskID: task, agentOwnerID: owner, attachedFileName: "min.pdf")
        let all = [older, ChatTurn(prompt: "Afbrudt", reply: "Halvvejs", notice: "Stop"),
                   ChatTurn(prompt: "Anden AI", reply: "Hemmelig", agentOwnerID: UUID()),
                   ChatTurn(prompt: "Vent", reply: "Godkend", phoneTaskID: UUID(), agentOwnerID: owner),
                   ChatTurn(prompt: "Billede", reply: "Klar", imageRequest: true),
                   chosen, ChatTurn(prompt: "Nyere spørgsmål", reply: "Ikke i grenen")]
        let copy = try XCTUnwrap(ChatHandoff.branch(all, through: chosen.id, owner: owner,
                                                   taskSources: [task: "Claude"], local: "Telefon"))
        XCTAssertEqual(copy.map(\.reply), ["500 kr.", "Tre tilbud"])
        XCTAssertTrue(copy.allSatisfy { $0.agentOwnerID == owner && $0.phoneTaskID == nil &&
            $0.attachedFileName == nil && $0.favorite == nil && !all.map(\.id).contains($0.id) })
        let saved = try JSONDecoder().decode([ChatTurn].self, from: JSONEncoder().encode(copy))
        XCTAssertTrue(saved[1].permitsReplay(to: "Telefon", local: "Telefon"))
        XCTAssertTrue(saved[1].permitsReplay(to: "Claude", local: "Telefon"))
        XCTAssertFalse(saved[1].permitsReplay(to: "OpenAI", local: "Telefon"))
        XCTAssertFalse(saved[1].permitsReplay(to: "PC", local: "Telefon"))
        XCTAssertTrue(ChatHandoff.pcMessage("Husk prisen", turns: [saved[0]]).contains("500 kr."))
        XCTAssertNil(ChatHandoff.branch(all, through: chosen.id, owner: owner, taskSources: [:], local: "Telefon"))
        XCTAssertNil(ChatHandoff.branch(all, through: UUID(), owner: owner, taskSources: [:], local: "Telefon"))
    }

    func testHistoryMatchesExactArchivedMessageWithContextAndStableIdentity() {
        let owner = UUID(), legacy = UUID(), session = UUID(), otherSession = UUID()
        let answer = ChatTurn(prompt: "Emne", reply: String(repeating: "a", count: 300) + " ved Farsø fredag",
                              agentOwnerID: owner)
        let exact = ChatTurn(prompt: "Farsø", reply: "Farsø", agentOwnerID: owner)
        let snapshot = [(id: session, turns: [answer, answer, ChatTurn(prompt: "Farsø", agentOwnerID: UUID()),
                         ChatTurn(prompt: "Farsø", phoneTaskID: UUID(), agentOwnerID: owner), ChatTurn(prompt: "Farsø")]),
                        (id: otherSession, turns: [exact])]
        let hits = ChatHistoryMatch.find("farsø", sessions: snapshot, owner: owner, legacyOwner: legacy, taskOwners: [:], limit: 3)
        XCTAssertEqual(hits.map(\.id.turn), [exact.id, answer.id])
        XCTAssertEqual(hits.map(\.id.session), [otherSession, session])
        XCTAssertTrue(hits[1].preview.contains("ved Farsø fredag"))
        XCTAssertTrue(hits[1].inReply)
        XCTAssertLessThan(hits[1].preview.count, 100)
    }

    func testLocalHistoryRecallsAnEarlierRelevantRequirementAndPreservesCurrentTurns() {
        let first = PhoneModels.ChatExchange(prompt: "Elcyklen må højst koste 8000 kr.", reply: "OK")
        let turns = [first] + (0..<7).map { PhoneModels.ChatExchange(prompt: "Punkt \($0)", reply: String(repeating: "ø", count: 950)) }
        let history = PhoneModels.ChatExchange.recent(turns, for: "Hvad med elcyklen?")
        XCTAssertEqual(history.first?.prompt, first.prompt)
        XCTAssertEqual(history.last?.prompt, "Punkt 6")
        XCTAssertFalse(PhoneModels.ChatExchange.recent(turns, for: "Hvad er brunch?").contains { $0.prompt == first.prompt })
        let corrected = PhoneModels.ChatExchange(prompt: "Rettelse, elcyklen må koste 9500 kr.", reply: "OK")
        XCTAssertFalse(PhoneModels.ChatExchange.recent(turns + [corrected], for: "Elcyklen?").contains { $0.prompt == first.prompt })
        let result = PhoneModels.ChatExchange.compactedAnswer(["Hej", "A" + String(repeating: "ø", count: 900) + "rettelse"])
        XCTAssertEqual(result?.index, 1)
        XCTAssertTrue(result?.text.hasPrefix("A") == true && result?.text.hasSuffix("rettelse") == true)
        XCTAssertNil(PhoneModels.ChatExchange.compactedAnswer(["Hej", "Ja"]))
    }
}

final class ChatHandoffTests: XCTestCase {
    func testArchivedAgentSelectionRoundTripsAndOldSessionsRemainReadable() throws {
        let owner = UUID(), id = UUID()
        let turn = ChatTurn(prompt: "Mit tilbud", agentOwnerID: owner)
        let saved = SavedAgentSession(id: id, turns: [turn], toolSteps: [], pending: true, activeOwnerID: owner)
        let bytes = try JSONEncoder().encode(saved)
        XCTAssertEqual(ChatArchive.decodeSession(bytes)?.activeOwnerID, owner)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        old.removeValue(forKey: "activeOwnerID")
        let decoded = try XCTUnwrap(ChatArchive.decodeSession(try JSONSerialization.data(withJSONObject: old)))
        XCTAssertNil(decoded.activeOwnerID)
        XCTAssertEqual(decoded.turns.first?.agentOwnerID, owner)
    }

    func testHistoryCombinesSameTurnIdentityAndKeepsIndependentRequests() throws {
        let owner = UUID()
        let sent = ChatTurn(prompt: "Læs filen", favorite: true, agentOwnerID: owner, attachedFileName: "A.pdf")
        var delivered = sent
        delivered.reply = "Godkendt resultat"
        delivered.attachedFileName = nil
        let separate = ChatTurn(prompt: sent.prompt, agentOwnerID: owner)
        var conflicting = delivered
        conflicting.agentOwnerID = UUID()
        conflicting.reply = "Fra en anden AI"
        let snapshot = SavedAgentSession(id: UUID(), turns: [sent, delivered, separate, sent, conflicting],
                                         toolSteps: [], pending: false, activeOwnerID: owner)
        let reopened = try XCTUnwrap(ChatArchive.decodeSession(JSONEncoder().encode(snapshot)))
        XCTAssertEqual(reopened.turns.map(\.id), [sent.id, separate.id])
        XCTAssertEqual(reopened.turns[0].reply, "Godkendt resultat")
        XCTAssertEqual(reopened.turns[0].favorite, true)
        XCTAssertEqual(reopened.turns[0].attachedFileName, "A.pdf")
        XCTAssertEqual(reopened.activeOwnerID, owner)
    }

    func testSwitchToPCCarriesCompletedTurnsSincePCLastAnswered() {
        let turns = [
            ChatTurn(prompt: "Earlier PC request", reply: "Answered", source: "PC"),
            ChatTurn(prompt: "Min figur hedder Anna", reply: "Hun kan flyve", source: "Telefon"),
            ChatTurn(prompt: "Mislykket", reply: "Ufuldstændigt", notice: "Afbrudt", source: "Telefon"),
            ChatTurn(prompt: "Lav et billede", reply: "Billede klar", source: "Telefon", imageRequest: true),
            ChatTurn(prompt: "Vælg en farve", reply: "Turkis", source: "OpenAI")
        ]
        let question = "Hvad hedder figuren, og hvilken farve valgte vi?"
        let sent = ChatHandoff.pcMessage(question, turns: turns)
        XCTAssertTrue(sent.hasPrefix(question))
        XCTAssertEqual(sent.components(separatedBy: question).count, 2)
        XCTAssertTrue(sent.contains("Anna"))
        XCTAssertTrue(sent.contains("Turkis"))
        for excluded in ["Earlier PC request", "Mislykket", "Lav et billede"] {
            XCTAssertFalse(sent.contains(excluded))
        }
        XCTAssertEqual(ChatHandoff.pcMessage(question, turns: turns + [
            ChatTurn(prompt: question, reply: "Anna, turkis", source: "PC")
        ]), question)
    }

    func testHandoffFitsPCContractWithoutTruncatingCurrentQuestion() throws {
        let previous = ChatTurn(prompt: String(repeating: "a", count: 2_000),
                                reply: String(repeating: "🎗️", count: 3_000), source: "Telefon")
        for length in [20, 1_800, 1_999, 2_000] {
            let question = String(repeating: "ø", count: length)
            let sent = ChatHandoff.pcMessage(question, turns: [previous])
            XCTAssertTrue(sent.hasPrefix(question))
            XCTAssertLessThanOrEqual(sent.unicodeScalars.count, 2_000)
            XCTAssertNoThrow(try V2ChatRequest(message: sent))
        }
    }
}
