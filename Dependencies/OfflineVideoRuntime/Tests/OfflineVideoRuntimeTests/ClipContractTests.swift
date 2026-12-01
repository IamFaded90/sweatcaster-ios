import Foundation
import XCTest
@testable import OfflineVideoRuntime

final class ClipContractTests: XCTestCase {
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
