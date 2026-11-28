import XCTest
@testable import SweatCaster

final class VillagePresenceMotionTests: XCTestCase {
    func testPresenceRemainsBoundedForEveryState() {
        for state in [VillagePresence.idle, .listening, .thinking, .speaking, .resting] {
            for frame in 0..<360 {
                let pose = VillagePresenceMotion.sample(state, time: Double(frame) / 24, mouth: 1)
                XCTAssertTrue((0.96...1.03).contains(pose.scaleY))
                XCTAssertLessThanOrEqual(abs(pose.rotation), 3)
                XCTAssertLessThanOrEqual(abs(pose.lift), 0.006)
            }
            XCTAssertEqual(VillagePresenceMotion.sample(state, time: 10, mouth: 1, moving: false), .init())
        }
    }
    func testQuietAndInvalidInputCannotMoveFigure() {
        XCTAssertEqual(VillagePresenceMotion.sample(.speaking, time: .nan), .init())
        XCTAssertEqual(VillagePresenceMotion.sample(.speaking, time: 3, mouth: .infinity),
                       VillagePresenceMotion.sample(.speaking, time: 3, mouth: 0))
        XCTAssertNotEqual(VillagePresenceMotion.sample(.listening, time: 2),
                          VillagePresenceMotion.sample(.thinking, time: 2))
    }
}
