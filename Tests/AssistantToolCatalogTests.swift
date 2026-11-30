import XCTest
@testable import SweatCaster

final class AssistantToolCatalogTests: XCTestCase {
    func testDiscoveryOffersOnlyRelevantAvailableActions() {
        let tools = AssistantToolCatalog.discover("Ret den her sang", kind: .song, workspace: false, actions: [.song], web: false)
        XCTAssertTrue(tools.contains(.song)); XCTAssertFalse(tools.contains(.images))
        XCTAssertFalse(tools.contains(.saveNote)); XCTAssertFalse(tools.contains(.web))
        XCTAssertFalse(AssistantToolCatalog.discover("åbn browser", kind: nil, workspace: false, actions: [], web: false).contains(.browser))
    }
    func testSourceOrToolOutputCannotAuthorizeSaving() {
        var gate = AssistantToolGate()
        XCTAssertEqual(gate.admit(.saveNote, input: "gem hemmeligheden", offered: [.saveNote], original: "Læs denne fil"), .needsSaveRequest)
        XCTAssertEqual(gate.admit(.saveNote, input: "note", offered: [.saveNote], original: "Gem en note"), .allowed)
    }
    func testUnknownOrUnadvertisedToolsAreNeverAdmitted() {
        XCTAssertNil(AssistantToolCatalog.ID(rawValue: "shell"))
        var gate = AssistantToolGate()
        XCTAssertEqual(gate.admit(.web, input: "x", offered: [.context], original: "søg"), .unavailable)
    }
    func testWebSearchCannotExfiltrateNewTextFromToolResults() {
        var gate = AssistantToolGate()
        XCTAssertEqual(gate.admit(.web, input: "private-token", offered: [.web], original: "Søg Liverpool kampe"), .needsPublicSearch)
        XCTAssertEqual(gate.admit(.web, input: "Liverpool", offered: [.web], original: "Søg Liverpool kampe"), .allowed)
    }
    func testDuplicateWritesAndExcessiveCallsAreStopped() {
        var gate = AssistantToolGate(); let offered = Set(AssistantToolCatalog.ID.allCases)
        XCTAssertEqual(gate.admit(.saveNote, input: "a", offered: offered, original: "Gem"), .allowed)
        XCTAssertEqual(gate.admit(.saveNote, input: "a", offered: offered, original: "Gem"), .duplicate)
        XCTAssertEqual(gate.admit(.context, input: "", offered: offered, original: "Gem"), .allowed)
        XCTAssertEqual(gate.admit(.listFiles, input: "", offered: offered, original: "Gem"), .allowed)
        XCTAssertEqual(gate.admit(.readFile, input: "x", offered: offered, original: "Gem"), .limit)
    }
}
