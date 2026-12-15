import Foundation
import XCTest
@testable import PhoneAgentCore

final class AgentLookupPerformanceTests: XCTestCase {
    func testIndexedHistoryMatchesOriginalPolicyAndDeniesConflictingRecords() {
        let main = UUID(), bot = UUID()
        var cloud = AgentRecord(owner: bot, goal: "Tjek", model: "test")
        cloud.cloudProvider = "A"
        let tasks = [cloud, AgentRecord(owner: main, goal: "Hej", model: "test")]
        let index = AgentWorkProjection.HistoryIndex(tasks)
        for id: UUID? in [nil, UUID(), cloud.id, tasks[1].id] {
            for owner in [main, bot] {
                for recorded: UUID? in [nil, main, bot] {
                    XCTAssertEqual(index.permitsHistory(owner: owner, recordedOwner: recorded, taskID: id, legacyOwner: main),
                        AgentWorkProjection.permitsHistory(owner: owner, recordedOwner: recorded, taskID: id, tasks: tasks, legacyOwner: main))
                }
                for route: String? in [nil, "A", "B"] {
                    XCTAssertEqual(index.permitsTaskContext(id, owner: owner, destination: route),
                        AgentWorkProjection.permitsTaskContext(id, owner: owner, destination: route, tasks: tasks))
                }
            }
        }
        let other = AgentRecord(id: cloud.id, owner: main, goal: "Hej", model: "test")
        let ambiguous = AgentWorkProjection.HistoryIndex([cloud, other])
        XCTAssertFalse(ambiguous.permitsTaskContext(cloud.id, owner: bot, destination: nil))
        XCTAssertFalse(ambiguous.permitsHistory(owner: main, recordedOwner: main, taskID: cloud.id, legacyOwner: main))
    }

    func testOneCatalogAcrossSixQueriesIsStillScopedAndOrderStable() throws {
        let terms = ["filnavne", "kalender", "møder", "indkøb", "notater", "oplysninger"]
        let catalog = terms.enumerated().map { AgentToolSpec("read_\($0.offset)", $0.element) }
        let query = #"{"queries":["filnavne","kalender","møder","indkøb","notater","oplysninger"]}"#
        XCTAssertEqual(try AgentToolDiscovery.names(query, allowed: catalog), catalog.map(\.name))
        let limited = Array(catalog.dropFirst())
        XCTAssertEqual(try AgentToolDiscovery.names(query, allowed: limited), limited.map(\.name))
        XCTAssertThrowsError(try AgentToolDiscovery.names(query, allowed: []))
        let typo = #"{"queries":["notatr","indkøb","notatr"]}"#
        XCTAssertEqual(try AgentToolDiscovery.names(typo, allowed: catalog), ["read_4", "read_3"])
    }

    func testMemoryLookupOverSparseJournalSurvivesReopenAndDeletion() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let mine = AgentRecord(owner: UUID(), goal: "Noter", model: "phone")
        let other = AgentRecord(owner: UUID(), goal: "Noter", model: "phone")
        let earlier = AgentFact(id: UUID(), taskID: mine.id, text: "Første huskeseddel")
        let recent = AgentFact(id: UUID(), taskID: mine.id, text: "Danske priser")
        let privateFact = AgentFact(id: UUID(), taskID: other.id, text: "Mine priser")
        do {
            let store = try AgentTaskStore(path: url.path)
            try store.save(mine)
            try store.save(other)
            for _ in 0..<32 {
                try store.save(AgentRecord(owner: other.owner, goal: "Arkiv", model: "phone",
                                           context: String(repeating: "x", count: 16_384)))
            }
            for item in [earlier, privateFact, recent] { try store.remember(item) }
        }
        let reopened = try AgentTaskStore(path: url.path)
        XCTAssertEqual(try reopened.tasks(owner: mine.owner).map(\.id), [mine.id])
        XCTAssertEqual(try reopened.memories(owner: mine.owner).map(\.id), [recent.id, earlier.id])
        XCTAssertEqual(try reopened.memories(owner: mine.owner, query: "nye PRISER").map(\.id), [recent.id])
        try reopened.forget(recent.id)
        XCTAssertTrue(try reopened.memories(owner: mine.owner, query: "PRISER").isEmpty)
        try reopened.delete(mine.id)
        XCTAssertTrue(try reopened.memories(owner: mine.owner).isEmpty)
        XCTAssertEqual(try reopened.memories(owner: other.owner).map(\.id), [privateFact.id])
    }

    func testReconcileOnlyKnownOwnersWithoutDuplicatingEvents() throws {
        let store = try AgentTaskStore()
        let call = AgentCall(tool: "document_create", input: "A")
        let tasks = (0..<4).map { _ -> AgentRecord in
            var task = AgentRecord(owner: UUID(), goal: "Gem", model: "phone")
            task.state = .completed
            task.calls = [call]
            task.receipts = [.init(call: call, output: "Gemt", verified: true, changesData: true)]
            return task
        }
        for item in tasks { try store.save(item) }
        for _ in 0..<2 {
            try store.reconcileWorkspaceResults(filesByOwner: [
                tasks[0].owner: [], tasks[1].owner: [call.id], tasks[2].owner: []
            ], activeTaskIDs: [tasks[2].id])
        }
        XCTAssertEqual(try store.load(tasks[0].id).deletedResults, [call.id])
        XCTAssertEqual(try store.events(tasks[0].id).count, 1)
        for task in tasks.dropFirst() {
            XCTAssertTrue(try store.load(task.id).deletedResults.isEmpty)
            XCTAssertTrue(try store.events(task.id).isEmpty)
        }
    }
}
