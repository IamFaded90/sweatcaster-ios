import Foundation
import XCTest
@testable import PhoneAgentCore

@MainActor final class TaskCombinationTests: XCTestCase {
    func testExistingCurrencyWishIsReusedAndDeletionDoesNotLeakAcrossOwners() throws {
        let suite="phone-agent-pref-test-"+UUID().uuidString
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let owner=UUID(),other=UUID(),wish="jeg altid vil have priser i DKK"
        AgentChatPreferences.remember(wish,for:owner,defaults:defaults)
        XCTAssertTrue(AgentChatPreferences.instructions(for:owner,question:"Hvilket tilbud i euro er billigst?",defaults:defaults).contains(wish))
        XCTAssertFalse(AgentChatPreferences.instructions(for:other,question:"Hvilket tilbud i euro er billigst?",defaults:defaults).contains(wish))
        let entry=try XCTUnwrap(AgentChatPreferences.entries(for:owner,defaults:defaults).first)
        AgentChatPreferences.remove(entry,defaults:defaults)
        XCTAssertFalse(AgentChatPreferences.instructions(for:owner,question:"Hvilket tilbud i euro er billigst?",defaults:defaults).contains(wish))
    }
    func testScreenshotOrderToParcelStatusWithoutTurningOnAlerts() async throws {
        for wording in ["Se min Proshop-bestilling på billedet og fortæl hvor pakken er; ingen varsler", "Kan du undersøge forsendelsen fra denne ordrekvittering uden at følge den?"] {
            let store = try AgentTaskStore(), loop = PhoneAgentLoop(store: store)
            let task = AgentRecord(owner: UUID(), goal: wording, model: "scripted", context: "OCR-kilde: Ordre 87654321")
            try store.save(task); var turn = 0, tools: [String] = []
            let result = try await loop.run(task.id, tools: [.init("source_read", "Kilde"), .init("parcel_status", "Status")], model: { _, _ in
                turn += 1
                if turn == 1 { return "{\"tool\":\"source_read\",\"input\":\"0\"}" }
                if turn == 2 { return "{\"tool\":\"parcel_status\",\"input\":\"87654321\"}" }
                let ids = try store.load(task.id).receipts.map { "\"\($0.id)\"" }.joined(separator:",")
                return "{\"finish\":\"Pakken er anmeldt; ikke modtaget. Varsler er ikke slået til.\",\"evidence\":[\(ids)]}"
            }, execute: { call, record in
                tools.append(call.tool)
                if call.tool == "source_read" { return .init(call:call,output:record.context,verified:true) }
                let observation = AssistantParcelWatch.observation(sender:"info@postnord.dk",subject:"Din pakke",body:"Vi har fået besked om pakken ZZ000000001DK. Vi har ikke modtaget pakken endnu.",trackingID:"ZZ000000001DK",date:Date(timeIntervalSince1970:10000))
                return .init(call:call,output:observation?.status.label ?? "Ukendt",verified:observation != nil)
            })
            XCTAssertEqual(result.state,.completed); XCTAssertNil(result.monitorID); XCTAssertEqual(tools,["source_read","parcel_status"])
        }
    }
    func testCardReportToOwnedDocumentRetainsSameTaskOnReopen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let path = root.appendingPathComponent("tasks.sqlite").path
        let store = try AgentTaskStore(path:path), loop = PhoneAgentLoop(store:store), owner = UUID()
        let task = AgentRecord(owner:owner,goal:"Gem kortvurderingen i den AI-computer der udfører opgaven",model:"scripted")
        try store.save(task); var turn = 0
        let result = try await loop.run(task.id,tools:[.init("card_sales","Kortvurdering"),.init("document_create","Gem",changesData:true)],model:{ _,_ in
            turn += 1
            if turn == 1 { return "{\"tool\":\"card_sales\",\"input\":\"fixture\"}" }
            if turn == 2 { return "{\"tool\":\"document_create\",\"input\":{\"title\":\"Kortvurdering\",\"text\":\"For få offentlige salg; intet sikkert maksbud\"}}" }
            let ids = try store.load(task.id).receipts.map { "\"\($0.id)\"" }.joined(separator:",")
            return "{\"finish\":\"Vurderingen er gemt med begrænsningen.\",\"evidence\":[\(ids)]}"
        },execute:{ call,_ in
            if call.tool == "card_sales" { return .init(call:call,output:"For få offentlige salg; intet sikkert maksbud",verified:true) }
            let file = root.appendingPathComponent(owner.uuidString + ".txt")
            let document = try AgentDocumentInput.decode(call.input)
            try Data(document.text.utf8).write(to:file)
            return .init(call:call,output:file.lastPathComponent,verified:try String(contentsOf:file,encoding:.utf8)==document.text,changesData:true)
        })
        XCTAssertEqual(result.state,.completed)
        let reopened = try AgentTaskStore(path:path)
        XCTAssertEqual(try reopened.load(task.id,owner:owner).id, task.id)
        XCTAssertTrue(try reopened.tasks(owner:UUID()).isEmpty)
    }
}
