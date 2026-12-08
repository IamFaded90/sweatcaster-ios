import XCTest
@testable import SweatCaster

final class LocalCodeTests: XCTestCase {
    func testTerminalPreviewHidesControlMetadataWithoutHidingVisibleOutput() {
        let esc = "\u{1B}"
        let bel = "\u{07}"
        XCTAssertEqual(AgentComputerScreen.visibleText("\(esc)[31mRød\(esc)[0m\r\næble"), "Rød\næble")
        XCTAssertEqual(AgentComputerScreen.visibleText("før\(esc)]0;terminal title\(bel)日本語"), "før日本語")
        XCTAssertEqual(AgentComputerScreen.visibleText("\(esc)]8;;https://example.invalid\(esc)\\Link\(esc)]8;;\(esc)\\"), "Link")
        XCTAssertEqual(AgentComputerScreen.visibleText("før\(esc)]0;" + String(repeating: "x", count: 8_000)), "før")
        XCTAssertEqual(AgentComputerScreen.visibleText("a\(esc)]0;x\(esc)\\b\(esc)]0;y\(bel)c"), "abc")
        XCTAssertEqual(AgentComputerScreen.visibleText("a\n\tb"), "a\n\tb")
        XCTAssertEqual(AgentComputerScreen.visibleText(String(repeating: "a", count: 16_002)), String(repeating: "a", count: 16_000))
    }

    func testFailuresNeverBecomeCompletedOutput() throws {
        XCTAssertThrowsError(try LocalCode.output(#"{"ok":false,"error":"timeout"}"#))
        XCTAssertThrowsError(try LocalCode.output(#"{"ok":true}"#))
        XCTAssertThrowsError(try LocalCode.output(#"{"ok":true,"text":""}"#))
        XCTAssertEqual(try LocalCode.output(#"{"ok":true,"text":"6"}"#), "6")
    }
    func testRecipeBudgetAndCommandRouting() throws {
        XCTAssertThrowsError(try LocalCode.Recipe.decode("return 1"))
        let data = try JSONEncoder().encode(LocalCode.Recipe(name: "Stor", code: String(repeating: "x", count: 8_001)))
        XCTAssertThrowsError(try LocalCode.Recipe.decode(String(decoding: data, as: UTF8.self)))
        XCTAssertEqual(LocalCode.command("Lav et lokalt værktøj: læg beløb sammen"), "læg beløb sammen")
        XCTAssertNil(LocalCode.command("Forklar kode"))
        XCTAssertEqual(LocalCode.linuxCommand("Åbn terminalen"), "")
        XCTAssertEqual(LocalCode.linuxCommand(" KØR LINUX: Sortér æbler "), "Sortér æbler")
        XCTAssertNil(LocalCode.linuxCommand("Hvad er Linux?"))
        XCTAssertTrue(LocalCode.page.contains("connect-src 'none'")); XCTAssertTrue(LocalCode.page.contains("worker.terminate()"))
    }
}
