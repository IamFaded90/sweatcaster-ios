import XCTest
@testable import SweatCaster

final class AgentVoiceSilenceTests: XCTestCase {
    func testDoesNotSubmitSilenceOrAnIsolatedNoise() {
        var detector = AgentVoiceSilence(pause: 2)
        XCTAssertFalse(detector.ended(at: 0, level: -70)); XCTAssertFalse(detector.ended(at: 1, level: -15)); XCTAssertFalse(detector.ended(at: 5, level: -70))
        for time in [6.0, 6.12, 6.24] { XCTAssertFalse(detector.ended(at: time, level: -28)) }
        XCTAssertFalse(detector.ended(at: 8, level: -70)); XCTAssertTrue(detector.ended(at: 8.25, level: -70))
    }
    func testInvalidMeterAndClockResetCannotTriggerAFalseTurn() {
        var detector = AgentVoiceSilence(pause: 2)
        for time in [10.0,10.12,10.24] { _ = detector.ended(at: time, level: -20) }
        XCTAssertFalse(detector.ended(at: .infinity, level: -80)); XCTAssertFalse(detector.ended(at: 20, level: .nan))
        XCTAssertFalse(detector.ended(at: 1, level: -80)); XCTAssertFalse(detector.ended(at: 30, level: -80))
    }
    func testPauseSettingsStayBounded() { XCTAssertEqual(AgentVoiceSilence(pause: 0).pause, 1.4); XCTAssertEqual(AgentVoiceSilence(pause: 100).pause, 4); XCTAssertEqual(AgentVoiceSilence(pause: .nan).pause, 2.5) }

    func testDanishAndEnglishContinuationsAddTimeWithoutShorteningThePreferredPause() {
        let gate = AgentVoiceSilence(pause: 2)
        XCTAssertEqual(gate.delay(after: "Vil du kigge efter…"), 2.8)
        XCTAssertEqual(gate.delay(after: "Tuesday is good but"), 2.8)
        XCTAssertEqual(gate.delay(after: "Tirsdag er bedst."), 2)
        XCTAssertEqual(AgentVoiceSilence(pause: 4).delay(after: "vent og"), 4)
    }

    func testQuietRoomAndHeadsetHaveDifferentTriggerLevels() {
        var local = AgentVoiceSilence(pause: 1.4)
        var headset = AgentVoiceSilence(pause: 1.4, duringPlayback: true)
        for test in 0..<12 {
            let time = Double(test) * 0.12
            let level: Float = test < 6 ? -72 : -45
            XCTAssertFalse(local.ended(at: time, level: level))
            XCTAssertFalse(headset.ended(at: time, level: level))
        }
        XCTAssertTrue(local.heardSpeech)
        XCTAssertFalse(headset.heardSpeech)
        for t in [1.5, 1.62, 1.74] { XCTAssertFalse(headset.ended(at: t, level: -20)) }
        XCTAssertFalse(headset.heardSpeech)
        XCTAssertFalse(headset.ended(at: 1.86, level: -20))
        XCTAssertTrue(headset.heardSpeech)
        XCTAssertFalse(headset.ended(at: 2.5, level: -70))
        XCTAssertTrue(headset.ended(at: 3.3, level: -70))
    }

    func testMeterDoesNotJoinIsolatedSamplesSeparatedByLongGaps() {
        var gate = AgentVoiceSilence(pause: 2)
        for t in [0.0, 0.9, 3.5] { XCTAssertFalse(gate.ended(at: t, level: -20)) }
        XCTAssertFalse(gate.ended(at: 9, level: -80))
        XCTAssertFalse(gate.heardSpeech)
    }
}
