import Foundation
import XCTest
@testable import PhoneAgentCore

@MainActor final class ABCIntegrationTests: XCTestCase {
    func testTwoOwnersCannotRecallEachOthersTasksOrMemory() async throws {
        let store = try AgentTaskStore(), alice = UUID(), bob = UUID()
        let a = AgentRecord(owner: alice, goal: "Samme navn", model: "local")
        let b = AgentRecord(owner: bob, goal: "Samme navn", model: "local")
        try store.save(a); try store.save(b)
        let fact = AgentFact(id: UUID(), taskID: a.id, text: "Priser i DKK")
        try store.remember(fact)
        XCTAssertEqual(try store.tasks(owner: bob).map(\.id), [b.id])
        XCTAssertThrowsError(try store.load(a.id, owner: bob))
        XCTAssertTrue(try store.memories(owner: bob).isEmpty)
        XCTAssertThrowsError(try store.reviseMemory(fact.id, owner: bob, text: "ændret"))
        try store.reviseMemory(fact.id, owner: alice, text: "Vis altid DKK")
        XCTAssertEqual(try store.memories(owner: alice).first?.text, "Vis altid DKK")
        try store.forget(fact.id); XCTAssertTrue(try store.memories(owner: alice).isEmpty)
    }
    func testFailedNotificationRetriesAndRestartReconcilesStableID() async {
        enum Failure: Error { case enqueue }
        var attempts = 0
        let id = "parcel-fixture-123"
        let failed = await AgentNotificationDelivery.deliver(id: id, known: []) { attempts += 1; throw Failure.enqueue }
        XCTAssertFalse(failed)
        let retried = await AgentNotificationDelivery.deliver(id: id, known: []) { attempts += 1 }
        XCTAssertTrue(retried)
        let reopened = await AgentNotificationDelivery.deliver(id: id, known: [id]) { attempts += 1 }
        XCTAssertTrue(reopened); XCTAssertEqual(attempts, 2)
    }
    func testSaleEvidenceRejectsSearchSnippetsWrongVariantAndHiddenOffers() async throws {
        let identity: [String: Any] = ["name":"Pikachu", "language":"English", "set":"Base", "number":"58/102", "variant":"yellow", "grade":"ungraded"]
        let quote = "Sold 2026-11-01 Pikachu English Base 58/102 yellow ungraded 100 DKK"
        let url = "https://example.com/sold/1"
        let sale: [String: Any] = ["url":url,"date":"2026-11-01","amount":100,"currency":"DKK","quote":quote]
        let data = try JSONSerialization.data(withJSONObject: ["identity":identity,"sales":[sale]])
        let request = try JSONDecoder().decode(CardSaleEvidence.Request.self, from: data)
        let now = Date(timeIntervalSince1970: 1796428800)
        XCTAssertFalse(try CardSaleEvidence.report(request, pages: [:], now: now).contains("Kildeuddrag:"))
        XCTAssertTrue(try CardSaleEvidence.report(request, pages: [url:quote], now: now).contains("Kildeuddrag:"))
        XCTAssertFalse(try CardSaleEvidence.report(request, pages: [url:"Sold wrong language"], now: now).contains("Kildeuddrag:"))
        var hidden = sale; hidden["quote"] = quote + " best offer accepted"
        let hiddenRequest = try JSONDecoder().decode(CardSaleEvidence.Request.self, from: JSONSerialization.data(withJSONObject:["identity":identity,"sales":[hidden]]))
        XCTAssertFalse(try CardSaleEvidence.report(hiddenRequest, pages:[url:quote + " best offer accepted"], now:now).contains("Kildeuddrag:"))
    }
    func testNoAutomaticCloudFallbackOnResumeOrFollowUp() async throws {
        let store = try AgentTaskStore()
        var task = AgentRecord(owner: UUID(), goal: "Undersøg", model: "my-model")
        task.cloudProvider = "OpenAI"; task.state = .completed
        task.followUp = Date(); task.followUpText = "Tjek igen"
        try store.save(task)
        let child = try XCTUnwrap(store.takeFollowUp(task.id))
        XCTAssertEqual(child.cloudProvider, "OpenAI"); XCTAssertEqual(child.model, "my-model")
    }
    func testRejectedStepCannotBeRepeatedOrMadeCompleted() async throws {
        let store = try AgentTaskStore(), loop = PhoneAgentLoop(store: store)
        var task = AgentRecord(owner: UUID(), goal: "Opret aftale", model: "local")
        task.rejectedCalls = [.init(tool: "write", input: "same")]
        try store.save(task); var effects = 0
        let result = try await loop.run(task.id, tools: [.init("write", "Handling", changesData: true, approval: true)], model: { _, _ in
            "{\"tool\":\"write\",\"input\":\"same\"}"
        }, execute: { call, _ in effects += 1; return .init(call:call,output:"wrong",verified:true,changesData:true) }, limit: 3)
        XCTAssertEqual(effects,0); XCTAssertNotEqual(result.state,.completed); XCTAssertNil(result.pending)
    }

}
