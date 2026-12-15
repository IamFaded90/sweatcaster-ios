import XCTest
@testable import SweatCaster

final class ChatFollowStateTests: XCTestCase {
    func testPhotoAndEditingPromptsHaveDifferentRequirements() {
        XCTAssertNil(ChatComposerLimits.photoIssue("  ", requiresInstruction: false))
        XCTAssertNotNil(ChatComposerLimits.photoIssue("  \n", requiresInstruction: true))
        for editing in [false, true] {
            let full = String(repeating: "ø", count: editing ? 1_000 : 1_200)
            XCTAssertNil(ChatComposerLimits.photoIssue(" " + full, requiresInstruction: editing))
            XCTAssertNotNil(ChatComposerLimits.photoIssue(full + "!", requiresInstruction: editing))
        }
    }

    func testUnfinishedAgentDraftMayExceedSendLimitButNeverClipsPreview() {
        let over = String(repeating: "ø", count: 1_201)
        XCTAssertTrue(ChatComposerLimits.canSaveDraft(over, preview: false))
        XCTAssertFalse(ChatComposerLimits.canSaveDraft(over, preview: true))
        XCTAssertFalse(ChatComposerLimits.canSaveDraft(String(repeating: "ø", count: 32_769), preview: false))
        XCTAssertTrue(ChatComposerLimits.canSaveDraft("", preview: true))
    }

    func testAgentWebLimitOnlyAppliesToWebText() {
        XCTAssertEqual(ChatComposerLimits.agentLimit(web: true, hasPhoto: false), 500)
        XCTAssertEqual(ChatComposerLimits.agentLimit(web: false, hasPhoto: false), 1_200)
        XCTAssertEqual(ChatComposerLimits.agentLimit(web: true, hasPhoto: true), 1_200)
    }

    func testNewestScansOnlyTheRequiredSuffixInOriginalOrder() {
        var visits = 0
        let result = ChatHistoryBudget.newest(Array(1...1000), limit: 3) {
            visits += 1
            return $0.isMultiple(of: 2)
        }
        XCTAssertEqual(result, [996, 998, 1000])
        XCTAssertEqual(visits, 5)
        XCTAssertEqual(ChatHistoryBudget.newest([1], limit: 0) { _ in XCTFail(); return true }, [])
        XCTAssertEqual(ChatHistoryBudget.newest([1, 2], limit: 6) { $0 == 1 }, [1])
    }

    func testShelfSummaryScansEachTurnOnceEvenWithMissingAndUnorderedDates() {
        let marker = UUID()
        let today = DateInterval(start: Date(timeIntervalSince1970: 2_000_000), duration: 86400)
        let week = today.start.addingTimeInterval(-7 * 86400)
        let entries: [(UUID, Date?, Bool)] = [(UUID(), today.start, false), (marker, nil, true), (UUID(), week, false)]
        var visits = 0
        let summary = ChatShelfSummary.scan(entries, bookmark: marker) { visits += 1; return $0 }
        XCTAssertEqual(visits, entries.count)
        XCTAssertEqual(summary.bookmark, marker)
        XCTAssertEqual(summary.latest, today.start)
        XCTAssertEqual(summary.group(pinned: true, today: today, weekStart: week), .pinned)
        XCTAssertEqual(summary.group(pinned: false, today: today, weekStart: week), .favorite)
        let trimmed = ChatShelfSummary.scan([entries[0]], bookmark: marker) { $0 }
        XCTAssertNil(trimmed.bookmark)
        XCTAssertEqual(trimmed.group(pinned: false, today: today, weekStart: week), .today)
        XCTAssertEqual(ChatShelfSummary(latest: week).group(pinned: false, today: today, weekStart: week), .week)
        XCTAssertEqual(ChatShelfSummary().group(pinned: false, today: today, weekStart: week), .earlier)
    }

    @MainActor func testDeltasKeepLeadingAndFinalFrameWithoutDuplicatePublishes() async {
        let stream = ChatDeltaBuffer()
        let start = ContinuousClock.now
        var frames = 0
        for offset in 0..<100 {
            if stream.append("🌧", now: start.advanced(by: .milliseconds(offset))) { frames += 1 }
        }
        XCTAssertEqual(frames, 2)
        XCTAssertTrue(stream.pending)
        XCTAssertEqual(stream.finish(), String(repeating: "🌧", count: 100))
        XCTAssertFalse(stream.pending)
        XCTAssertFalse(stream.append("", now: start.advanced(by: .seconds(2))))
        XCTAssertTrue(ChatDeltaBuffer().text.isEmpty)
    }

    func testShelfPersistsByIdentityAndRemovesEmptyMetadata() throws {
        let first = UUID(), second = UUID(), turn = UUID()
        var marks = [UUID: ChatShelfMark]()
        ChatShelfMark.change(&marks, session: first) { $0.togglePin(); $0.toggleBookmark(turn) }
        ChatShelfMark.change(&marks, session: second) { $0.togglePin() }
        ChatShelfMark.change(&marks, session: first) { $0.toggleArchive(); $0.togglePin() }
        marks = try JSONDecoder().decode([UUID: ChatShelfMark].self, from: JSONEncoder().encode(marks))
        XCTAssertEqual(marks[first]?.archived, true)
        XCTAssertEqual(marks[first]?.pinned, false)
        XCTAssertEqual(marks[first]?.bookmark, turn)
        XCTAssertEqual(marks[second]?.pinned, true)
        ChatShelfMark.change(&marks, session: first) { $0.toggleArchive(); $0.toggleBookmark(turn) }
        XCTAssertNil(marks[first])
        XCTAssertEqual(marks.count, 1)
    }

    func testHistoryBudgetAndCompactionDoNotChangeTheArchive() {
        let source = [1, 2, 3, 4]
        XCTAssertEqual(ChatHistoryBudget.window(source, compact: true), [3, 4])
        XCTAssertEqual(ChatHistoryBudget.window(source, compact: false), [1, 2, 3, 4])
        XCTAssertEqual(ChatHistoryBudget.window([1], compact: true), [1])
        XCTAssertEqual(ChatHistoryBudget(message: 12, history: 3, capacity: 0).share, 0)
        XCTAssertEqual(ChatHistoryBudget(message: 30, history: 81, capacity: 100).share, 1)
        XCTAssertTrue(ChatHistoryBudget(message: 30, history: 60, capacity: 100).warning)
        XCTAssertFalse(ChatHistoryBudget(message: 30, history: 59, capacity: 100).warning)
    }
    func testFingerDownInterruptsEvenAPendingScrollAtTheBottom() {
        var state = ChatFollowState()
        state.interaction(true)
        XCTAssertFalse(state.permitsAutomaticScroll)
        state.interaction(false)
        XCTAssertTrue(state.permitsAutomaticScroll)
        state.interaction(true)
        state.measure(nearBottom: false)
        state.interaction(false)
        XCTAssertFalse(state.permitsAutomaticScroll)
    }

    func testProgrammaticSearchAnimationDoesNotClearReadingIntent() {
        var state = ChatFollowState()
        state.browseEarlier()
        state.measure(nearBottom: true)
        state.interaction(false)
        state.receivedContent()
        XCTAssertTrue(state.hasUnread)
        XCTAssertFalse(state.permitsAutomaticScroll)
        state.jumpToLatest()
        XCTAssertTrue(state.permitsAutomaticScroll)
        XCTAssertFalse(state.hasUnread)
    }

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
