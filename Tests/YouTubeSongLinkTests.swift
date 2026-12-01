import XCTest
@testable import SweatCaster

final class YouTubeSongLinkTests: XCTestCase {
    func testVideoLinksNormalizeAndPlaylistsDoNotExpand() throws {
        for text in ["https://youtu.be/Ab_cD-12345?t=12", "https://www.youtube.com/watch?v=Ab_cD-12345&list=PLanything", "https://music.youtube.com/watch?v=Ab_cD-12345", "https://m.youtube.com/shorts/Ab_cD-12345"] {
            XCTAssertEqual(try YouTubeSongLink(text).url.absoluteString, "https://www.youtube.com/watch?v=Ab_cD-12345")
        }
    }
    func testRejectsHostConfusionCredentialsPlaylistsAndAmbiguousIDs() {
        for text in ["https://youtube.com.evil.test/watch?v=Ab_cD-12345", "https://evil.test@youtube.com/watch?v=Ab_cD-12345", "file:///tmp/song.mp3", "https://youtube.com/playlist?list=PLx", "https://youtube.com/watch?v=Ab_cD-12345&v=Ab_cD-54321", "https://youtu.be/short", "https://youtu.be/Ab_cD-12345/extra", "https://youtube.com:8443/watch?v=Ab_cD-12345"] {
            XCTAssertThrowsError(try YouTubeSongLink(text), text)
        }
    }
    func testMixBoundsRejectNonfiniteAndClippingGains() {
        var settings = SongMixSettings()
        XCTAssertTrue(settings.valid)
        settings.vocals = 0; XCTAssertTrue(settings.valid)
        settings.reverb = .nan; XCTAssertFalse(settings.valid)
        settings.reverb = 0; settings.bassDB = 7; XCTAssertFalse(settings.valid)
        settings.bassDB = 0; settings.drums = 2; XCTAssertFalse(settings.valid)
        settings.drums = 1; settings.tempoRate = .nan; XCTAssertFalse(settings.valid)
        settings.tempoRate = 1.5; XCTAssertFalse(settings.valid)
        settings.tempoRate = 1 + 1e-12; XCTAssertTrue(settings.valid)
        XCTAssertEqual(settings.effectiveTempo, 1, "100% bypasses time stretching")
    }
}
