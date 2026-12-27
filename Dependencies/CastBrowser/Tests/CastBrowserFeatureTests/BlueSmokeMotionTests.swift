import XCTest
@testable import CastBrowserFeature

final class BlueSmokeMotionTests: XCTestCase {
    private func state(enabled: Bool = true, visible: Bool = true, active: Bool = true,
                       reduceMotion: Bool = false, reduceTransparency: Bool = false,
                       lowPower: Bool = false, hot: Bool = false, calm: Bool = false) -> BlueSmokeMotion {
        BlueSmokeMotion(enabled: enabled, visible: visible, active: active, reduceMotion: reduceMotion,
                        reduceTransparency: reduceTransparency, lowPower: lowPower, hot: hot, calm: calm)
    }

    func testSwitchActuallyEnablesMotionAndCalmSlowsItWithoutStopping() {
        XCTAssertEqual(state(enabled: false), .off)
        XCTAssertFalse(state(enabled: false, calm: true).isAnimating)
        XCTAssertTrue(state().isAnimating)
        XCTAssertTrue(state(calm: true).isAnimating)
        XCTAssertGreaterThan(state(calm: true).speed, 0)
        XCTAssertLessThan(state(calm: true).speed, state().speed)
        XCTAssertGreaterThanOrEqual(state(calm: true).interval, state().interval)
    }

    func testSystemAndPowerPausesExplainWhyEvenWithBothSwitchesOn() {
        let cases: [(BlueSmokeMotion, BlueSmokeMotion)] = [
            (state(reduceMotion: true, calm: true), .reducedMotion),
            (state(reduceTransparency: true, calm: true), .reducedTransparency),
            (state(lowPower: true, calm: true), .lowPower),
            (state(hot: true, calm: true), .hot),
            (state(visible: false), .hidden), (state(active: false), .hidden)
        ]
        for (actual, expected) in cases {
            XCTAssertEqual(actual, expected)
            XCTAssertFalse(actual.isAnimating)
            XCTAssertEqual(actual.speed, 0)
            XCTAssertFalse(actual.description.isEmpty)
            XCTAssertNotEqual(actual.description, BlueSmokeMotion.moving.description)
        }
    }

    func testPauseAndResumeKeepTheFrameAndExcludeTimeSpentInTheBackground() {
        let start = Date(timeIntervalSince1970: 1_000)
        var clock = BlueSmokeClock()
        clock.update(.moving, at: start)
        XCTAssertEqual(clock.time(at: start.addingTimeInterval(5)), 5)
        clock.update(.hidden, at: start.addingTimeInterval(5))
        XCTAssertEqual(clock.time(at: start.addingTimeInterval(3_600)), 5)
        clock.update(.moving, at: start.addingTimeInterval(3_600))
        XCTAssertEqual(clock.time(at: start.addingTimeInterval(3_602)), 7)
    }

    func testSpeedChangesAreContinuousAndSwitchingOffKeepsTheLastFrame() {
        let start = Date(timeIntervalSince1970: 1_000)
        var clock = BlueSmokeClock()
        clock.update(.moving, at: start)
        clock.update(.calm, at: start.addingTimeInterval(10))
        XCTAssertEqual(clock.time(at: start.addingTimeInterval(10)), 10)
        XCTAssertEqual(clock.time(at: start.addingTimeInterval(20)), 13.5, accuracy: 0.0001)
        clock.update(.off, at: start.addingTimeInterval(20))
        XCTAssertEqual(clock.time(at: start.addingTimeInterval(100)), 13.5, accuracy: 0.0001)
        clock.update(.moving, at: start.addingTimeInterval(100))
        XCTAssertEqual(clock.time(at: start.addingTimeInterval(101)), 14.5, accuracy: 0.0001)
    }

    func testWallpaperChoicesAndPausePriority() {
        XCTAssertEqual(FadedSmokeStyle.key, "appearance.smokeStyle")
        XCTAssertEqual(FadedSmokeStyle.allCases.first, .ink)
        for style in FadedSmokeStyle.allCases {
            XCTAssertEqual(FadedSmokeStyle(rawValue: style.rawValue), style)
        }
        for calm in [false, true] {
            for pause in [state(visible: false, calm: calm), state(active: false, calm: calm),
                          state(reduceMotion: true, calm: calm), state(lowPower: true, calm: calm)] {
                XCTAssertFalse(pause.isAnimating)
                XCTAssertEqual(pause.speed, 0)
            }
        }
    }

    func testClockNeverRunsBackwardsOnAnEarlierTimelineFrame() {
        let start = Date(timeIntervalSince1970: 1_000)
        var clock = BlueSmokeClock()
        clock.update(.moving, at: start)
        XCTAssertEqual(clock.time(at: start.addingTimeInterval(-1)), 0)
    }
}
