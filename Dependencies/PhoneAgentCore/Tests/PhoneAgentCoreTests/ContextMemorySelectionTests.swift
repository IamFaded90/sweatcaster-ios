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

    func testExplicitAgreementScopeAndRemoval() throws {
        let db = try AgentTaskStore()
        let item = try task(db)
        let note = try remember(db, item, "Aftalt: Vent med at sende.", at: 100)
        try remember(db, item, "Ikke aftalt: cykeltur fredag", at: 200)
        XCTAssertEqual(try db.contextMemories(owner: item.owner, query: "musik"), [note])
        XCTAssertTrue(try db.contextMemories(owner: UUID(), query: "musik").isEmpty)
        try db.forget(note.id)
        XCTAssertTrue(try db.contextMemories(owner: item.owner, query: "musik").isEmpty)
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

    func testLatestChoiceWinsOverOldExactMatchAndOnlyForThisOwner() throws {
        let db = try AgentTaskStore(), a = try task(db), b = try task(db, owner: a.owner)
        let old = try remember(db, a, "Jeg foretrækker priser i DKK", at: 20)
        let new = try remember(db, a, "Jeg foretrækker priser i EUR", at: 40)
        let local = try remember(db, b, "Jeg foretrækker priser i SEK", at: 10, scope: .task)
        XCTAssertEqual(try db.contextMemories(owner: a.owner, query: "Pris DKK", taskID: a.id), [new])
        XCTAssertEqual(try db.contextMemories(owner: a.owner, query: "Pris EUR", taskID: b.id), [local])
        XCTAssertEqual(try db.memories(owner: a.owner).count, 3)
        try db.forget(new.id)
        XCTAssertEqual(try db.contextMemories(owner: a.owner, query: "Pris", taskID: a.id), [old])
    }

    func testRelevanceAndSemanticOrderStayBoundedWhenNewestNotesAreUnrelated() throws {
        let db = try AgentTaskStore(), a = try task(db)
        let target = try remember(db, a, "Hvad sker der?", at: 1)
        let strong = try remember(db, a, "Esbjerg", at: 20)
        for i in 21...32 { try remember(db, a, "Andet \(i)", at: TimeInterval(i)) }
        let weak = try remember(db, a, "Randers", at: 40)
        let window = try db.localRankingCandidates(owner: a.owner, taskID: a.id)
        XCTAssertEqual(window.count, 12)
        XCTAssertEqual(window.first, target)
        let matches = try db.contextMemories(owner: a.owner, query: "havneby", taskID: a.id, semantic: [
            strong.id: .init(strong, similarity: 0.96), weak.id: .init(weak, similarity: 0.84)])
        XCTAssertEqual(matches, [strong, weak])
    }

    func testDecisionInMiddleOfLongTextSurvivesCompaction() {
        let long = String(repeating: "Foreløbige oplysninger. ", count: 20)
        let excerpt = AgentContextWindow.ends("Første aftale.\n" + long + "Aflever senest fredag. Send ikke endnu. " + long + "Nyeste svar.", limit: 150)
        XCTAssertLessThanOrEqual(excerpt.count, 150)
        XCTAssertTrue(excerpt.hasPrefix("Første aftale.") && excerpt.hasSuffix("Nyeste svar."))
        XCTAssertTrue(excerpt.contains("Aflever senest fredag."))
        XCTAssertTrue(excerpt.contains("Send ikke endnu."))
    }

    func testNewFailedInputSuppressesAnOldSequenceUntilFreshSuccesses() throws {
        let db = try AgentTaskStore(), owner = UUID()
        let tools: [AgentToolSpec] = [.init("task_recall","T"),.init("memory_search","M"),.init("open","O")]
        let current = AgentRecord(owner: owner, goal: "Læs de relevante avisartikler", model: "phone")
        func add(_ n: Int, valid: Bool) throws {
            var item = AgentRecord(owner: owner, goal: current.goal, model: "phone")
            let call = AgentCall(tool: "open", input: "private")
            var receipt = AgentReceipt(call: call, output: "private", verified: valid)
            receipt.invalidReadInput = !valid
            item.calls = [call]
            item.receipts = [receipt]
            item.state = valid ? .completed : .paused
            item.updated = Date(timeIntervalSince1970: TimeInterval(n))
            try db.save(item)
        }
        try add(1, valid: true)
        try add(2, valid: true)
        XCTAssertEqual(try db.practicedReads(for: current, tools: tools), ["open"])
        try add(3, valid: false)
        XCTAssertTrue(try db.practicedReads(for: current, tools: tools).isEmpty)
        try add(4, valid: true)
        XCTAssertTrue(try db.practicedReads(for: current, tools: tools).isEmpty)
        try add(5, valid: true)
        XCTAssertEqual(try db.practicedReads(for: current, tools: tools), ["open"])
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
