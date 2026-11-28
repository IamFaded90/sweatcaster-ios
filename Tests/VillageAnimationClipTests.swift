import XCTest
@testable import SweatCaster

final class VillageAnimationClipTests: XCTestCase {
    private let idle = VillageAnimationManifest.Clip(file: "adam-idle.png", frames: 32, fps: 16, columns: 32, loop: true)

    private func manifest(width: Int = 512, name: String = "adam", clip: VillageAnimationManifest.Clip? = nil) -> VillageAnimationManifest {
        .init(version: 1, character: name, frameWidth: width, frameHeight: 512, directions: [0],
              clips: ["idle": clip ?? idle])
    }

    func testLoopAndOneShotAtBoundariesAndAfterLongSuspension() {
        XCTAssertEqual(idle.frame(at: 0), 0)
        XCTAssertEqual(idle.frame(at: 1.99), 31)
        XCTAssertEqual(idle.frame(at: 2), 0)
        for time in [Double.nan, .infinity, -.infinity, -1] { XCTAssertEqual(idle.frame(at: time), 0) }
        XCTAssertTrue((0..<32).contains(idle.frame(at: 1e100)))
        let wave = VillageAnimationManifest.Clip(file: "adam-greeting.png", frames: 32, fps: 16, columns: 32, loop: false)
        XCTAssertEqual(wave.frame(at: 2), 31)
        XCTAssertEqual(wave.frame(at: 1e100), 31)
    }

    func testRejectsLowResolutionOversizeAndForeignAssets() {
        XCTAssertTrue(manifest().isValid(for: "adam"))
        XCTAssertFalse(manifest(width: 128).isValid(for: "adam"))
        XCTAssertFalse(manifest(width: 1024).isValid(for: "adam"))
        XCTAssertFalse(manifest().isValid(for: "eva"))
        XCTAssertFalse(manifest(name: "../adam").isValid(for: "../adam"))
        for file in ["../adam-idle.png", "https://example.com/adam.png", "eva-idle.png"] {
            let invalid = VillageAnimationManifest.Clip(file: file, frames: 32, fps: 16, columns: 32, loop: true)
            XCTAssertFalse(manifest(clip: invalid).isValid(for: "adam"))
        }
        let tooLarge = VillageAnimationManifest.Clip(file: "adam-idle.png", frames: 64, fps: 16, columns: 16, loop: true)
        XCTAssertFalse(manifest(clip: tooLarge).isValid(for: "adam"))
    }

    func testMissingReactionsUseOwnIdleAndGreetingExpires() {
        XCTAssertEqual(manifest().clipName(for: .speaking, elapsed: 0, greet: true), "idle")
        let wave = VillageAnimationManifest.Clip(file: "adam-greeting.png", frames: 32, fps: 16, columns: 32, loop: false)
        let complete = VillageAnimationManifest(version: 1, character: "adam", frameWidth: 512,
            frameHeight: 512, directions: [0], clips: ["idle": idle, "greeting": wave])
        XCTAssertEqual(complete.clipName(for: .idle, elapsed: 1, greet: true), "greeting")
        XCTAssertEqual(complete.clipName(for: .idle, elapsed: 2, greet: true), "idle")
        XCTAssertEqual(complete.clipName(for: .idle, elapsed: 0, greet: false), "idle")
        XCTAssertEqual(complete.clipName(for: .thinking, elapsed: 0, greet: true), "idle")
    }

    func testPagedAnimationSwitchesSheetsWithoutRepeatingOrSkippingFrames() throws {
        let json = #"{"file":"adam-idle.png","frames":32,"fps":16,"columns":8,"loop":true,"framesPerPage":8,"pages":["adam-idle.png","adam-idle-1.png","adam-idle-2.png","adam-idle-3.png"]}"#
        let clip = try JSONDecoder().decode(VillageAnimationManifest.Clip.self, from: Data(json.utf8))
        XCTAssertTrue(manifest(clip: clip).isValid(for: "adam"))
        for index in 0..<32 {
            let expected = index < 8 ? "adam-idle.png" : "adam-idle-\(index / 8).png"
            let frame = clip.frame(at: Double(index) / 16)
            XCTAssertEqual(clip.pageName(for: frame), expected)
            XCTAssertEqual(clip.localFrame(frame), index % 8)
        }
        XCTAssertEqual(clip.pageName(for: clip.frame(at: 2)), "adam-idle.png")
        let old = try JSONDecoder().decode(VillageAnimationManifest.Clip.self,
            from: Data(#"{"file":"adam-idle.png","frames":32,"fps":16,"columns":32,"loop":true}"#.utf8))
        XCTAssertNil(old.pages)
        XCTAssertEqual(old.localFrame(31), 31)
    }

    func testRejectsPartialPageManifestsMissingPagesAndMixedCharacters() {
        var clip = VillageAnimationManifest.Clip(file: "adam-idle.png", frames: 32, fps: 16, columns: 8, loop: true,
            framesPerPage: 8, pages: ["adam-idle.png", "adam-idle-1.png", "adam-idle-2.png", "adam-idle-3.png"])
        XCTAssertTrue(manifest(clip: clip).isValid(for: "adam"))
        clip.pages?[2] = "eva-idle-2.png"
        XCTAssertFalse(manifest(clip: clip).isValid(for: "adam"))
        clip.pages = []
        XCTAssertFalse(manifest(clip: clip).isValid(for: "adam"))
        clip.pages = nil
        XCTAssertFalse(manifest(clip: clip).isValid(for: "adam"))
        clip.framesPerPage = 0
        XCTAssertFalse(manifest(clip: clip).isValid(for: "adam"))
    }
}
