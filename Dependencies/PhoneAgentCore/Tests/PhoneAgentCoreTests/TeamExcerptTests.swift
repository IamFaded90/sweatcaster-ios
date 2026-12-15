import Foundation
import XCTest
@testable import PhoneAgentCore

final class TeamExcerptTests: XCTestCase {
    typealias Target = AgentTaskStore.ReviewTarget
    let first = UUID(), second = UUID(), third = UUID()
    let left = "Første mulighed er grøn 🍀."
    let right = "Anden mulighed er blå."

    private func prepare(_ store: AgentTaskStore) throws -> AgentRecord {
        var source = AgentRecord(owner: UUID(), goal: "Vælg en farve", model: "phone", context: "Privat kilde")
        source.state = .completed
        source.revision = 3
        source.answer = left + " DEL IKKE DETTE. " + right
        try store.save(source)
        return source
    }

    private func team() -> [Target] {
        [Target(owner: first, model: "phone", assignment: .extract, excerpt: left),
         Target(owner: second, model: "phone", assignment: .alternative, excerpt: right)]
    }

    private func models(_ source: AgentRecord) -> [UUID:String] {
        [source.owner: "phone", first: "phone", second: "phone", third: "phone"]
    }

    private func fork(_ store: AgentTaskStore, source: AgentRecord, targets: [Target], shared: String = "") throws -> [AgentRecord] {
        try store.forkReviews(from: source, excerpt: shared, mode: .team, recipients: targets,
                              permittedOwners: Set(models(source).keys), summaryModel: "phone")
    }

    func testSeparateApprovedSelectionsAndProgressAcrossReopen() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try AgentTaskStore(path: url.path)
        let source = try prepare(store)
        let allowed = models(source), owners = Set(allowed.keys)
        let targets = team() + [Target(owner: third, model: "phone", assignment: .challenge)]
        var children = try fork(store, source: source, targets: targets, shared: left)
        XCTAssertEqual(children.map(\.context), [left, right, left])
        XCTAssertEqual(children.first?.goal, AgentTaskStore.ReviewMode.extract.prompt)
        for child in children {
            XCTAssertNil(child.parentTaskID)
            XCTAssertTrue(child.contextOnlyTurn == true && child.readOnlyTurn == true)
            XCTAssertFalse(child.context.contains("DEL IKKE"))
        }
        let links = try store.reviewReceipts(for: source.id, owner: source.owner)
        let link = try XCTUnwrap(links.first)
        let batch = try XCTUnwrap(link.batchID)
        XCTAssertEqual(Set(links.compactMap(\.batchID)), [batch])
        func progress() -> (ready: Int, total: Int)? {
            link.teamProgress(in: children, from: source, links: links, permittedOwners: owners)
        }
        XCTAssertEqual(progress()?.ready, 0)
        XCTAssertEqual(progress()?.total, 3)
        XCTAssertNil(link.teamProgress(in: children, from: source, links: Array(links.dropLast()), permittedOwners: owners))
        XCTAssertNil(link.teamProgress(in: children, from: source, links: links, permittedOwners: owners.subtracting([first])))
        var changed = source
        changed.revision = 4
        XCTAssertNil(link.teamProgress(in: children, from: changed, links: links, permittedOwners: owners))
        for index in children.indices {
            XCTAssertNil(try store.finishTeam(ticket: link.id, permittedModels: allowed))
            children[index].state = .completed
            children[index].answer = "Bidrag \(index)"
            try store.save(children[index])
            XCTAssertEqual(progress()?.ready, index + 1)
        }
        let reopened = try AgentTaskStore(path: url.path)
        let repeated = try fork(reopened, source: source, targets: targets, shared: left)
        XCTAssertEqual(repeated.map(\.id), children.map(\.id))
        let result = try XCTUnwrap(reopened.finishTeam(ticket: link.id, permittedModels: allowed))
        XCTAssertEqual(result.id, batch)
        XCTAssertEqual(result.parentRevision, 3)
        XCTAssertEqual(result.context.components(separatedBy: left).count, 2)
        XCTAssertTrue(result.context.contains("uddrag 1\nBidrag 0"))
        XCTAssertTrue(result.context.contains("uddrag 2\nBidrag 1"))
        XCTAssertTrue(result.context.contains("uddrag 1\nBidrag 2"))
        XCTAssertFalse(result.context.contains("DEL IKKE"))
        XCTAssertFalse(result.context.contains("Privat kilde"))
        let done = try reopened.reviewReceipts(for: source.id, owner: source.owner)
        XCTAssertTrue(done.allSatisfy { $0.batchID == batch && !$0.awaitingTeam })
        XCTAssertNil(done.first?.teamProgress(in: children, from: source, links: done, permittedOwners: owners))
        XCTAssertNil(try store.finishTeam(ticket: children[1].id, permittedModels: allowed))
        XCTAssertEqual(try store.tasks().count, 5)
    }

    func testDifferentSelectionCannotReuseTicketEvenIfItMatchesTheOriginal() throws {
        let store = try AgentTaskStore()
        let source = try prepare(store)
        var targets = team()
        var children = try fork(store, source: source, targets: targets)
        targets[0] = Target(ticket: targets[0].ticket, owner: first, model: "phone", assignment: .extract, excerpt: right)
        XCTAssertThrowsError(try fork(store, source: source, targets: targets))
        children[0].context = right
        for var child in children {
            child.state = .completed
            child.answer = "Færdig"
            try store.save(child)
        }
        XCTAssertThrowsError(try fork(store, source: source, targets: targets))
        XCTAssertNil(try store.finishTeam(ticket: children[1].id, permittedModels: models(source)))
        XCTAssertEqual(try store.tasks().count, 3)
    }

    func testInvalidSelectionNeverSharesWithTheOtherMembers() throws {
        let store = try AgentTaskStore()
        var source = try prepare(store)
        for text in ["", "  ", "Ukendt tekst", "Første mulighed er blå."] {
            let targets = [team()[0], Target(owner: second, model: "phone", assignment: .alternative, excerpt: text)]
            XCTAssertThrowsError(try fork(store, source: source, targets: targets, shared: left))
        }
        let long = String(repeating: "a", count: 3199)
        source.answer = long + " " + right
        try store.save(source)
        let targets = [Target(owner: first, model: "phone", assignment: .extract, excerpt: long), team()[1]]
        XCTAssertThrowsError(try fork(store, source: source, targets: targets))
        XCTAssertEqual(try store.tasks().count, 1)
        XCTAssertTrue(try store.reviewReceipts(for: source.id, owner: source.owner).isEmpty)
    }

    func testRevocationCancelsOneTeamWithoutLosingAnIndependentTeamOrPrivateCopies() throws {
        let store = try AgentTaskStore()
        let source = try prepare(store)
        let a = try fork(store, source: source, targets: team())
        let b = try fork(store, source: source, targets: team())
        let allowed = models(source)
        for var child in a + b {
            child.state = .completed
            child.answer = "Færdigt bidrag"
            try store.save(child)
        }
        var wrongModel = allowed
        wrongModel[second] = "changed"
        XCTAssertNil(try store.finishTeam(ticket: a[0].id, permittedModels: wrongModel))
        try store.forgetReviewReceipt(a[0].id, for: source.id, owner: source.owner)
        let links = try store.reviewReceipts(for: source.id, owner: source.owner)
        XCTAssertNil(links.first(where: { $0.id == a[1].id })?.batchID)
        XCTAssertNil(try store.finishTeam(ticket: a[1].id, permittedModels: allowed))
        XCTAssertEqual(try store.load(a[0].id, owner: first).context, left)
        XCTAssertNotNil(try store.finishTeam(ticket: b[1].id, permittedModels: allowed))
    }
}
