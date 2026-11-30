import XCTest
@testable import SweatCaster

final class ChatFollowStateTests: XCTestCase {
    func testStreamingGrowthDoesNotTurnOffFollowing() {
        var state = ChatFollowState()
        state.measure(nearBottom: false)
        state.receivedContent()
        XCTAssertTrue(state.followsLatest)
        XCTAssertFalse(state.hasUnread)
    }
    func testReadingOlderMessagesKeepsPositionDuringNewReplies() {
        var state = ChatFollowState()
        state.interaction(true)
        state.measure(nearBottom: false)
        state.interaction(false)
        state.receivedContent()
        XCTAssertFalse(state.followsLatest)
        XCTAssertTrue(state.hasUnread)
    }
    func testScrollingBackDownResumesFollowingAndClearsUnread() {
        var state = ChatFollowState()
        state.browseEarlier(); state.receivedContent()
        state.interaction(true); state.measure(nearBottom: true); state.interaction(false)
        XCTAssertTrue(state.followsLatest)
        XCTAssertFalse(state.hasUnread)
    }
    func testJumpToSearchHitDoesNotImmediatelySnapBack() {
        var state = ChatFollowState()
        state.browseEarlier(); state.interaction(false); state.receivedContent()
        XCTAssertFalse(state.followsLatest)
        state.jumpToLatest()
        XCTAssertTrue(state.followsLatest)
        XCTAssertFalse(state.hasUnread)
    }
    func testLatestButtonOverridesAnUnfinishedScrollGesture() {
        var state = ChatFollowState()
        state.interaction(true); state.measure(nearBottom: false)
        state.jumpToLatest()
        state.measure(nearBottom: false) // Layout catches up before the animated jump.
        XCTAssertTrue(state.followsLatest)
        state.interaction(true); state.measure(nearBottom: false)
        XCTAssertFalse(state.followsLatest) // A new deliberate gesture still wins.
    }
}
