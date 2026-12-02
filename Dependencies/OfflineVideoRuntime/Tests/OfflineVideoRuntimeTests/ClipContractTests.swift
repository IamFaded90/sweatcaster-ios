import Foundation
import XCTest
@testable import OfflineVideoRuntime

final class ClipContractTests: XCTestCase {
    func testReferenceProbeAcceptsOnlyCompleteStartAndOptionalEndFrames() {
        let bytes = Data(repeating: 3, count: 128 * 128 * 3)
        XCTAssertTrue(WanReferenceVideoProbe.canRender(start: bytes, end: nil, prompt: "A ball rolls."))
        XCTAssertTrue(WanReferenceVideoProbe.canRender(start: bytes, end: bytes, prompt: "A ball rolls."))
        XCTAssertFalse(WanReferenceVideoProbe.canRender(start: bytes, end: Data(), prompt: "A ball rolls."))
        XCTAssertFalse(WanReferenceVideoProbe.canRender(start: Data(), end: bytes, prompt: "A ball rolls."))
        XCTAssertFalse(WanReferenceVideoProbe.canRender(start: bytes, end: nil, prompt: "Before\0after"))
    }

    func testReferenceVideoLengthMatchesOnlyItsOwnFramesAndDuration() {
        let frame = Data(repeating: 3, count: 128 * 128 * 3)
        let quick = WanReferenceVideoProbe.Length.quick
        let longer = WanReferenceVideoProbe.Length.twoSeconds
        let quickFrames = Array(repeating: frame, count: 5)
        let longFrames = Array(repeating: frame, count: 33)

        XCTAssertTrue(quick.matches(PhoneVideoClip(width: 128, height: 128, fps: 16, frames: quickFrames)))
        XCTAssertFalse(longer.matches(PhoneVideoClip(width: 128, height: 128, fps: 16, frames: quickFrames)))
        XCTAssertTrue(longer.matches(PhoneVideoClip(width: 128, height: 128, fps: 16, frames: longFrames)))
        XCTAssertFalse(quick.matches(PhoneVideoClip(width: 128, height: 128, fps: 16, frames: longFrames)))
        XCTAssertFalse(longer.matches(PhoneVideoClip(width: 128, height: 128, fps: 24, frames: longFrames)))
        XCTAssertFalse(longer.matches(PhoneVideoClip(width: 128, height: 128, fps: 16,
                                                    frames: Array(longFrames.dropLast()) + [Data()])))

        XCTAssertTrue(quick.acceptsDuration(5.0 / 16))
        XCTAssertTrue(longer.acceptsDuration(33.0 / 16))
        XCTAssertFalse(longer.acceptsDuration(5.0 / 16))
        XCTAssertFalse(quick.acceptsDuration(33.0 / 16))
        XCTAssertFalse(longer.acceptsDuration(.infinity))
    }

    func testNativeResolutionCanReachExporterAndRejectsLegacyDimensions() {
        let frame = Data(repeating: 0, count: 848 * 480 * 3)
        for count in [33, 49] {
            let frames = Array(repeating: frame, count: count)
            XCTAssertTrue(PhoneVideoClip(width: 848, height: 480, fps: 16, frames: frames).isComplete(expectedFrames: count))
            XCTAssertFalse(PhoneVideoClip(width: 512, height: 320, fps: 16, frames: frames).isComplete(expectedFrames: count))
        }
    }

    func testTruncatedSequenceOrFrameCannotBecomeSuccessfulVideo() {
        let frame = Data(repeating: 0, count: 848 * 480 * 3)
        var frames = Array(repeating: frame, count: 33)
        XCTAssertFalse(PhoneVideoClip(width: 848, height: 480, fps: 24, frames: frames).isComplete(expectedFrames: 33))
        XCTAssertFalse(PhoneVideoClip(width: 848, height: 480, fps: 16, frames: frames).isComplete(expectedFrames: 49))
        frames[5].removeLast()
        XCTAssertFalse(PhoneVideoClip(width: 848, height: 480, fps: 16, frames: frames).isComplete(expectedFrames: 33))
    }
}
