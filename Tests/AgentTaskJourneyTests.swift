import Foundation
import XCTest
@testable import SweatCaster

final class AgentTaskJourneyTests: XCTestCase {
    func testExistingCurrencyWishAppliesToNewOfferAndCanBeDeletedWithoutSharing() throws {
        let suite="agent-wishes-"+UUID().uuidString
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let a=UUID(),b=UUID(),wish="jeg altid vil have priser i DKK"
        AgentChatPreferences.remember(wish,for:a,defaults:defaults)
        XCTAssertTrue(AgentChatPreferences.instructions(for:a,question:"Sammenlign tilbuddene i euro",defaults:defaults).contains(wish))
        XCTAssertFalse(AgentChatPreferences.instructions(for:b,question:"Sammenlign tilbuddene i euro",defaults:defaults).contains(wish))
        let entry=try XCTUnwrap(AgentChatPreferences.entries(for:a,defaults:defaults).first)
        AgentChatPreferences.remove(entry,defaults:defaults)
        XCTAssertFalse(AgentChatPreferences.instructions(for:a,question:"Sammenlign tilbuddene i euro",defaults:defaults).contains(wish))
    }
    func testSharedFilesRetainSeparateSourcesAndTextPastChatNoteLimit() {
        let late = String(repeating:"materiale ",count:300) + "Afsluttende krav: 200 DKK"
        let document = AgentDocument(id:UUID(),name:"To tilbud",model:nil,passages:[
            .init(page:1,text:"Tilbud A: 1000 EUR",vector:nil,location:"A.pdf · kilde A"),
            .init(page:2,text:late,vector:nil,location:"B.pdf · kilde B")])
        let source = document.phoneAgentContext
        XCTAssertTrue(source.contains("A.pdf · kilde A · side 1"))
        XCTAssertTrue(source.contains("B.pdf · kilde B · side 2"))
        XCTAssertTrue(source.hasSuffix("Afsluttende krav: 200 DKK"))
        XCTAssertGreaterThan(source.count,2000)
    }
    func testSharedFileTurnPreservesOwnerOnRelaunchAndReadsLegacyTurns() throws {
        let owner=UUID()
        let turn=ChatTurn(prompt:"Sammenlign",agentOwnerID:owner,attachedFileName:"A.pdf + B.pdf")
        let loaded=try JSONDecoder().decode(ChatTurn.self,from:JSONEncoder().encode(turn))
        XCTAssertEqual(loaded.agentOwnerID,owner);XCTAssertEqual(loaded.attachedFileName,"A.pdf + B.pdf")
        let legacy=try JSONSerialization.data(withJSONObject:["id":UUID().uuidString,"prompt":"Hej","reply":"Hej"])
        let old=try JSONDecoder().decode(ChatTurn.self,from:legacy)
        XCTAssertNil(old.agentOwnerID);XCTAssertNil(old.attachedFileName)
    }
    func testDraftAndReminderAloneCannotFinishTask() {
        var value = AgentTaskJourney(botID: UUID()); value.replyBody = "Et forslag"; value.reminderReceipt = "Gemt"
        XCTAssertFalse(value.readyForChat)
        XCTAssertFalse(value.acceptMail("https://mail.google.com.evil.example/receipt"))
        XCTAssertTrue(value.acceptMail("https://mail.google.com/mail/u/0/#all/thread"))
        XCTAssertTrue(value.readyForChat)
        XCTAssertTrue(value.summary.contains("mangler stadig"))
    }
    func testJourneyAndStableMailIdentitySurviveRelaunch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let bot = UUID(); let store = AgentTaskJourney.Store(botID: bot, root: root)
        var value = AgentTaskJourney(botID: bot); value.messageID = "message"; value.replyBody = "Kladde"
        try store.save(value); XCTAssertEqual(try store.load(), value)
        XCTAssertEqual(try store.load()?.mailRequestID, value.mailRequestID)
        XCTAssertNil(try AgentTaskJourney.Store(botID: UUID(), root: root).load())
    }
}

extension AgentTaskJourneyTests {
    @MainActor
    func testRealWorkspaceReadAndSaveStaysInThisAgentAndSurvivesReopening() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let workspace = AgentWorkspace(botID: id, root: root)
        let a = try workspace.addFile(name: "Plan", text: "Første kilde")
        let b = try workspace.addFile(name: "Status", text: "Anden kilde")
        let outsider = try AgentWorkspace(botID: UUID(), root: root).addFile(name: "Privat", text: "Anden agent")
        let runtime = AssistantToolRuntime(original: "Saml det vigtigste og gem et notat.",
            context: nil, botID: id, api: nil, automaticWorkspaceReads: true, workspaceRoot: root)
        func call(_ id: AssistantToolCatalog.ID, _ input: Any) throws -> AgentLocalTool.Request {
            let data = try JSONSerialization.data(withJSONObject: ["tool": id.rawValue, "input": input])
            return try XCTUnwrap(AgentLocalTool.requests(String(decoding: data, as: UTF8.self))?.first)
        }
        let listing = try await runtime.execute(call(.listFiles, ""))
        let sources = try await runtime.execute(call(.readFiles, [a.id.uuidString, b.id.uuidString]))
        let text = "Begge kilder er med. " + String(repeating: "Et åbent punkt. ", count: 40) + "Slut."
        let receipt = try await runtime.execute(call(.saveNote, text))
        runtime.finishWorkspaceTurn()
        XCTAssertTrue(listing?.contains(a.id.uuidString) == true)
        XCTAssertTrue(sources?.contains("Første kilde") == true)
        XCTAssertTrue(sources?.contains("Anden kilde") == true)
        XCTAssertEqual(receipt, runtime.verifiedNoteReceipt)
        let reopened = try AgentWorkspace(botID: id, root: root).load().files
        XCTAssertEqual(reopened.map(\.text), [a.text, b.text, text])

        let isolated = AssistantToolRuntime(original: "Opsummér, men gem ikke noget.",
            context: nil, botID: id, api: nil, automaticWorkspaceReads: true, workspaceRoot: root)
        let unlisted = try await isolated.execute(call(.readFile, a.id.uuidString))
        XCTAssertTrue(unlisted?.hasPrefix(AssistantToolLoop.refusalPrefix) == true)
        XCTAssertFalse(unlisted?.contains(a.text) == true)
        let rejected = try await isolated.execute(call(.readFiles, [a.id.uuidString, outsider.id.uuidString]))
        let blocked = try await isolated.execute(call(.saveNote, "Må ikke gemmes"))
        XCTAssertTrue(rejected?.contains("Ingen kilder læst") == true)
        XCTAssertFalse(rejected?.contains(outsider.text) == true)
        XCTAssertTrue(blocked?.contains("Værktøjet blev ikke kørt") == true)
        XCTAssertNil(isolated.verifiedNoteReceipt)
        XCTAssertEqual(try workspace.load().files, reopened)
    }
}

extension AgentTaskJourneyTests {
    @MainActor
    func testRevokingFileAccessAfterDiscoveryStopsTheLegacyRuntimeBeforeItReadsOrWrites() async throws {
        let owner = UUID(), root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let key = "phone-agent.denied-tools." + owner.uuidString
        defer {
            UserDefaults.standard.removeObject(forKey: key)
            try? FileManager.default.removeItem(at: root)
        }
        let workspace = AgentWorkspace(botID: owner, root: root)
        let file = try workspace.addFile(name: "Plan", text: "Fortroligt eksempel")
        let runtime = AssistantToolRuntime(original: "Saml det vigtigste og gem et notat.",
            context: nil, botID: owner, api: nil, automaticWorkspaceReads: true, workspaceRoot: root)
        defer { runtime.finishWorkspaceTurn() }
        UserDefaults.standard.set(["workspace_read", "document_create"], forKey: key)
        XCTAssertFalse(PhoneAgentToolAccess.allowed("workspace_read", owner: owner))
        XCTAssertTrue(PhoneAgentToolAccess.allowed("workspace_read", owner: UUID()))
        XCTAssertTrue(PhoneAgentToolAccess.allowed("workspace_list", owner: owner))
        for (tool, input) in [(AssistantToolCatalog.ID.readFile, file.id.uuidString), (AssistantToolCatalog.ID.saveNote, "Må ikke gemmes")] {
            let data = try JSONSerialization.data(withJSONObject: ["tool": tool.rawValue, "input": input])
            let request = try XCTUnwrap(AgentLocalTool.requests(String(decoding: data, as: UTF8.self))?.first)
            let result = try await runtime.execute(request)
            XCTAssertTrue(result?.contains("slået fra") == true)
            XCTAssertFalse(result?.contains(file.text) == true)
        }
        XCTAssertEqual(try workspace.load().files.map(\.id), [file.id])
    }

    @MainActor
    func testInterruptedChatTaskResumesLocallyAndNeverWritesTwice() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let workspace = AgentWorkspace(botID: id, root: root)
        let source = try workspace.addFile(name: "Plan", text: "Bevar kilden.")
        let prompt = "Find planen, og gem et kort notat."
        func make(_ resume: UUID? = nil) -> AssistantToolRuntime {
            AssistantToolRuntime(original: prompt, context: nil, botID: id, api: nil,
                actions: [.browser], automaticWorkspaceReads: true, workspaceRoot: root, resumeID: resume)
        }
        func tool(_ name: AssistantToolCatalog.ID, _ input: String) throws -> AgentLocalTool.Request {
            let bytes = try JSONSerialization.data(withJSONObject: ["tool": name.rawValue, "input": input])
            return try XCTUnwrap(AgentLocalTool.requests(String(decoding: bytes, as: UTF8.self))?.first)
        }
        let first = make()
        _ = try await first.execute(tool(.listFiles, ""))
        let active = try XCTUnwrap(workspace.load().assistantRuns?.first)
        XCTAssertEqual(active.phase, .running)
        XCTAssertEqual(active.step, .foundFiles)
        XCTAssertTrue(AssistantToolRuntime.isWorkspaceRunActive(active.id))
        first.finishWorkspaceTurn()
        let paused = try XCTUnwrap(AgentWorkspace(botID: id, root: root).load().assistantRuns?.first)
        XCTAssertEqual(paused.phase, .paused)
        XCTAssertFalse(AssistantToolRuntime.isWorkspaceRunActive(active.id))

        let resumed = make(paused.id)
        XCTAssertFalse(resumed.initialTools.contains(.web))
        XCTAssertFalse(resumed.initialTools.contains(.browser))
        let receipt = try await resumed.execute(tool(.saveNote, "Fra planen: Bevar kilden."))
        XCTAssertEqual(receipt, resumed.verifiedNoteReceipt)
        resumed.finishWorkspaceTurn()
        let final = try workspace.load()
        XCTAssertEqual(final.assistantRuns?.first?.phase, .completed)
        XCTAssertEqual(final.assistantRuns?.first?.fileID, paused.id)
        XCTAssertEqual(final.files.first, source)
        XCTAssertEqual(final.files.count, 2)
        XCTAssertEqual(try workspace.completeAssistantNote(paused.id, text: "En dublet").text, "Fra planen: Bevar kilden.")
        XCTAssertThrowsError(try workspace.beginAssistantRun(request: prompt, resuming: paused.id))
        let differentAgent = AgentWorkspace(botID: UUID(), root: root)
        XCTAssertThrowsError(try differentAgent.beginAssistantRun(request: prompt, resuming: paused.id))
        XCTAssertEqual(try workspace.load(), final)
    }
}
