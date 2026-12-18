import Foundation
import XCTest
import PhoneAgentCore

final class HomeWorkTests: XCTestCase {
    let owner = UUID()
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func item(_ state: AgentRecord.State, seconds: TimeInterval = 0, owner: UUID? = nil) -> AgentRecord {
        var value = AgentRecord(owner: owner ?? self.owner, goal: "Samme titel", model: "fixture")
        value.updated = now.addingTimeInterval(seconds)
        value.state = state
        return value
    }

    func testMainOwnerOnlyAndNoDuplicatePin() {
        let other = item(.awaitingApproval, owner: UUID())
        var excerpt = item(.awaitingApproval)
        excerpt.isSharedExcerpt = true
        let pin = item(.running)
        let mine = item(.paused)
        let hidden = [other, excerpt, pin]
        XCTAssertNil(HomeWork.focus(hidden, owner: owner, pin: pin.id, now: now))
        XCTAssertEqual(HomeWork.focus(hidden + [mine], owner: owner, pin: pin.id, now: now)?.id, mine.id)
    }

    func testCurrentActionAndFreshnessOverOldPausedTask() {
        let approval = item(.awaitingApproval, seconds: -100)
        let active = item(.running, seconds: -50)
        let paused = item(.paused, seconds: -60)
        let result = item(.completed)
        var waiting = item(.paused, seconds: -25)
        waiting.followUp = now.addingTimeInterval(10)
        let previous = [paused, result, waiting]
        XCTAssertEqual(HomeWork.focus(previous, owner: owner, pin: nil, now: now)?.id, result.id)
        XCTAssertEqual(HomeWork.focus(previous, owner: owner, pin: nil, now: now.addingTimeInterval(10))?.id, waiting.id)
        XCTAssertEqual(HomeWork.focus(previous + [active, approval], owner: owner, pin: nil, now: now)?.id, approval.id)
        XCTAssertEqual(HomeWork.focus(previous + [active], owner: owner, pin: nil, now: now)?.id, active.id)
    }

    func testDraftCollisionAndReplay() {
        XCTAssertEqual(HomeDraftMerge.merge(existing: "", incoming: " Hej ", append: false), "Hej")
        XCTAssertEqual(HomeDraftMerge.merge(existing: "Hej", incoming: "Hej", append: true), "Hej")
        XCTAssertEqual(HomeDraftMerge.merge(existing: "Hej", incoming: "\n", append: false), "Hej")
        XCTAssertNil(HomeDraftMerge.merge(existing: "Hej", incoming: "Tjek min mail", append: false))
        XCTAssertEqual(HomeDraftMerge.merge(existing: "Hej", incoming: "Tjek min mail", append: true), "Hej\n\nTjek min mail")
    }
}
