import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import SweatCaster
#endif

final class GamingClipTimelineTests: XCTestCase {
    func testManualSelectionUsesTheSameLimitsAndRetainsOtherEdits() throws {
        var plan = GamingEditPlan.initial(duration: 16)
        plan.slowLast = 2
        plan.gameVolume = 0.3
        plan.useMusic = true
        let adjusted = try GamingClipTimeline.trim(plan, from: 4, to: 11, duration: 16)
        XCTAssertEqual(adjusted.slowLast, 2)
        XCTAssertEqual(adjusted.gameVolume, 0.3)
        XCTAssertTrue(adjusted.useMusic)
        XCTAssertEqual(try adjusted.segments(duration: 16).map(\.renderedLength), [5, 4])
        XCTAssertThrowsError(try GamingClipTimeline.trim(plan, from: 10, to: 11, duration: 16))
        XCTAssertThrowsError(try GamingClipTimeline.trim(plan, from: -.infinity, to: 11, duration: 16))
        XCTAssertThrowsError(try GamingClipTimeline.trim(nil, from: 10, to: 17, duration: 16))
    }

    func testPreviewComparisonMapsSlowMotionAndNonzeroTrackStart() throws {
        var plan = try GamingClipTimeline.trim(nil, from: 4, to: 11, duration: 16)
        plan.slowLast = 2
        for (original, edited) in [(5.0, 0.0), (7.5, 2.5), (10, 5), (11, 7)] {
            XCTAssertEqual(GamingClipTimeline.switchTime(for: plan, current: original, sourceStart: 1,
                                                        duration: 16, showingSource: true), edited)
            XCTAssertEqual(GamingClipTimeline.switchTime(for: plan, current: edited, sourceStart: 1,
                                                        duration: 16, showingSource: false), original)
        }
        XCTAssertEqual(GamingClipTimeline.switchTime(for: plan, current: 16, sourceStart: 1,
                                                    duration: 16, showingSource: true), 0)
        XCTAssertNil(GamingClipTimeline.switchTime(for: plan, current: .nan, sourceStart: 1,
                                                  duration: 16, showingSource: true))
    }
}
