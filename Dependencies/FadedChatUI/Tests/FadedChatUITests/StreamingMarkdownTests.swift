import XCTest
@testable import FadedChatUI

final class StreamingMarkdownTests: XCTestCase {
    func testEveryUnicodeScalarPreservesAllBytesAndSettledBlocks() {
        let value = "## Ændring 👩🏽‍💻\r\n\r\nCafe\u{301} og [link](https://example.test/ø).\n\nSvaret er 42."
        var buffer = StreamingMarkdown()
        var partial = ""
        for scalar in value.unicodeScalars {
            let settled = buffer.settled
            partial.unicodeScalars.append(scalar)
            buffer.update(partial)
            XCTAssertEqual(Array(buffer.settled.prefix(settled.count)), settled)
            XCTAssertEqual(Array(buffer.blocks.map(\.text).joined().utf8), Array(partial.utf8))
            XCTAssertEqual(Set(buffer.blocks.map(\.id)).count, buffer.blocks.count)
        }
        XCTAssertEqual(buffer.blocks.count, 3)
        XCTAssertEqual(buffer.blocks.last?.text, "Svaret er 42.")
    }

    func testLongerAndShorterCorrectionsClearPreviousSelections() {
        var buffer = StreamingMarkdown()
        buffer.update("Privat indhold\n\nFørste sætning.")
        buffer.update("Andet svar på en anden opgave.\n\nFortsæt herfra.")
        XCTAssertEqual(buffer.blocks.map(\.text), ["Andet svar på en anden opgave.\n\n", "Fortsæt herfra."])
        buffer.update("Ny")
        XCTAssertEqual(buffer.blocks.map(\.text), ["Ny"])
        buffer.update("")
        XCTAssertTrue(buffer.blocks.isEmpty)
    }

    func testSplitFencesAndBlankLinesStayInsideCode() {
        let tick = String(repeating: "\u{60}", count: 4)
        for fence in [tick, "~~~~"] {
            var buffer = StreamingMarkdown()
            var input = "Introduktion\n\n"
            for chunk in [String(fence.prefix(2)), String(fence.suffix(2)), "swift\nlet x = 1\n\n",
                          String(fence.dropLast()), "\n\nlet y = 2\n", fence, "\n"] {
                input += chunk
                buffer.update(input)
                XCTAssertEqual(buffer.settled.count, 1)
            }
            buffer.update(input + "\nEfter koden")
            XCTAssertEqual(buffer.blocks.count, 3)
            XCTAssertTrue(buffer.blocks[1].text.contains("let y = 2"))
            XCTAssertEqual(buffer.blocks.last?.text, "Efter koden")
        }
    }

    func testListsTablesQuotesAndReferenceLinksAreNotSplitMidBlock() {
        for compound in ["1. Første\n\n2. Næste", "- Første\n\n  fortsat", "> citat\n\n> fortsat",
                         "Tekst med [link][kilde]\n\n[kilde]: https://example.test",
                         "| Navn | Antal |\n| --- | --- |\n| Blå | 3 |"] {
            var buffer = StreamingMarkdown()
            buffer.update("Start\n\n" + compound)
            XCTAssertEqual(buffer.blocks.map(\.text), ["Start\n\n", compound])
        }
    }

    func testOnlyTailChangesWhileTheReplyGrows() {
        var buffer = StreamingMarkdown()
        let prefix = (0..<80).map { "Afsnit \($0)\n\n" }.joined()
        buffer.update(prefix + "Slut")
        let previous = buffer.blocks
        buffer.update(prefix + "Slutning")
        let current = buffer.blocks
        XCTAssertEqual(previous.count, 81)
        XCTAssertEqual(previous.map(\.id), current.map(\.id))
        XCTAssertEqual(previous.dropLast(), current.dropLast())
        XCTAssertEqual(current.last?.text, "Slutning")
    }
}
