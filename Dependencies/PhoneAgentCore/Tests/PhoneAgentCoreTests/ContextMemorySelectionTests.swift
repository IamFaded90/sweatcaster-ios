import Foundation
import XCTest
@testable import PhoneAgentCore

final class ContextMemorySelectionTests: XCTestCase {
    private func task(_ db: AgentTaskStore, owner: UUID = UUID()) throws -> AgentRecord {
        var task = AgentRecord(owner: owner, goal: "Hvad foretrækker jeg?", model: "phone")
        task.requiresEvidence = false
        try db.save(task)
        return task
    }

    @discardableResult private func remember(_ db: AgentTaskStore, _ task: AgentRecord, _ text: String,
                                            at seconds: TimeInterval, scope: AgentFact.Scope = .owner) throws -> AgentFact {
        var item = AgentFact(id: UUID(), taskID: task.id, text: text)
        item.scope = scope
        item.created = Date(timeIntervalSince1970: seconds)
        try db.remember(item)
        return item
    }

    func testLatestMatchingRevisionWinsWithoutChangingOrMergingPersistedRecords() throws {
        let db = try AgentTaskStore()
        let source = try task(db)
        let original = try remember(db, source, "Jeg foretrækker DKK", at: 100)
        let newer = try remember(db, source, " JEG  foretrækker\nDKK ", at: 200)
        let distinct = try remember(db, source, "Jeg foretrækker ikke DKK", at: 50)
        func selected() throws -> [AgentFact] {
            try db.contextMemories(owner: source.owner, query: "priser", taskID: source.id)
        }
        XCTAssertEqual(try selected(), [newer, distinct])
        try db.reviseMemory(original.id, owner: source.owner, text: original.text, expected: original)
        let revised = try XCTUnwrap(selected().first)
        XCTAssertEqual(revised.id, original.id)
        XCTAssertGreaterThan(revised.version, newer.version)
        XCTAssertEqual(try db.memories(owner: source.owner).count, 3)
        try db.reviseMemory(original.id, owner: source.owner, text: original.text, scope: .paused, expected: revised)
        XCTAssertEqual(try selected(), [newer, distinct])
        try db.forget(newer.id)
        XCTAssertEqual(try selected(), [distinct])
        let recreated = try remember(db, source, newer.text, at: 300)
        XCTAssertNotEqual(recreated.id, newer.id)
        XCTAssertEqual(try selected(), [recreated, distinct])
        try db.delete(source.id)
        XCTAssertTrue(try db.contextMemories(owner: source.owner, query: "DKK").isEmpty)
    }

    func testTaskScopePrecedesOwnerAndSharedOrForeignDestinationsAreExcluded() throws {
        let db = try AgentTaskStore()
        let current = try task(db), other = try task(db, owner: current.owner), foreign = try task(db)
        let personal = try remember(db, other, "Altid kort svar", at: 100)
        let local = try remember(db, current, "ALTID kort svar", at: 50, scope: .task)
        try remember(db, other, "Altid lang forklaring", at: 200, scope: .task)
        try remember(db, foreign, "Altid et fremmed svar", at: 300)
        try remember(db, current, "Altid udeladt", at: 400, scope: .paused)
        func selected(_ id: UUID?) throws -> [AgentFact] {
            try db.contextMemories(owner: current.owner, query: "svar", taskID: id)
        }
        XCTAssertEqual(try selected(nil), [personal])
        XCTAssertEqual(try selected(current.id), [local])
        XCTAssertTrue(try selected(foreign.id).isEmpty)
        XCTAssertTrue(try selected(UUID()).isEmpty)
        var shared = current
        shared.isSharedExcerpt = true
        try db.save(shared)
        XCTAssertTrue(try selected(current.id).isEmpty)
    }

    func testTiesUseStableIdentityAndUnrelatedFactsDoNotFillAvailableSpace() throws {
        let db = try AgentTaskStore()
        let item = try task(db)
        let a = try remember(db, item, "Rød cykel", at: 200)
        let b = try remember(db, item, "Blå cykel", at: 200)
        let closer = try remember(db, item, "Stor cykel", at: 20)
        try remember(db, item, "Søndag morgen", at: 300)
        let ties = [a,b].sorted { $0.id.uuidString < $1.id.uuidString }
        XCTAssertEqual(try db.contextMemories(owner: item.owner, query: "stor cykel"), [closer] + ties)
    }

    @MainActor func testDisabledMemoryReachesNeitherPromptNorUsageLog() async throws {
        let db = try AgentTaskStore()
        let item = try task(db)
        let fact = try remember(db, item, "Jeg foretrækker en blå solhat", at: 200)
        let result = try await PhoneAgentLoop(store: db).run(item.id, tools: [], model: { prompt, _ in
            XCTAssertFalse(prompt.contains("solhat"))
            return #"{"finish":"Det ved jeg ikke.","evidence":[]}"#
        }, execute: { _, _ in XCTFail(); throw PhoneAgentError.missing }, useMemory: false)
        XCTAssertEqual(result.state, .completed)
        XCTAssertTrue(result.memoryInputs?.isEmpty ?? true)
        XCTAssertEqual(try db.memories(owner: item.owner), [fact])
    }
}
