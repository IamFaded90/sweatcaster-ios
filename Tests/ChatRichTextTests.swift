import FadedChatUI
import XCTest

final class ChatRichTextTests: XCTestCase {
    @MainActor func testPrivateMarkupKeepsReadableTextWithoutLinksOrRemoteImages() throws {
        let text = try ChatMarkupParser(privatePresentation: true).attributedString(for:
            "## Titel\n\n[Side](https://example.com) ![Foto](https://example.com/tracker.png)\n\n```swift\nlet n = 2\n```")
        XCTAssertTrue(String(text.characters).contains("Titel"))
        XCTAssertTrue(String(text.characters).contains("let n = 2"))
        XCTAssertTrue(text.runs.allSatisfy { $0.link == nil && $0.imageURL == nil })
        XCTAssertTrue(text.runs.contains { $0.presentationIntent != nil })
    }
    @MainActor func testOrdinaryChatKeepsWebLinksButDoesNotFetchImagesOrOpenCustomSchemes() throws {
        let text = try ChatMarkupParser(privatePresentation: false).attributedString(for:
            "[Web](https://example.com) [Action](fadedai://delete) ![Foto](https://example.com/pic.png)\n\n| Navn | Tal |\n| --- | --- |\n| A | 2 |")
        XCTAssertTrue(text.runs.contains { $0.link?.scheme == "https" })
        XCTAssertFalse(text.runs.contains { $0.link?.scheme == "fadedai" })
        XCTAssertTrue(text.runs.allSatisfy { $0.imageURL == nil })
        XCTAssertTrue(String(text.characters).contains("Navn"))
    }
}
