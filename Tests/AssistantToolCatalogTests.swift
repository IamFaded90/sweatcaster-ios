import XCTest
@testable import SweatCaster

final class AssistantToolCatalogTests: XCTestCase {
    func testPublicSearchNormalizesThousandsButRejectsUnrequestedYears() {
        let question = "Find brugte biler i Nordjylland til 60.000–70.000 kr., hvor de tager min Polo i bytte."
        var gate = AssistantToolGate()
        XCTAssertEqual(gate.admit(.web, input: "brugte biler Nordjylland bytte Polo 60000-70000 kr",
                                  offered: [.web], original: question), .allowed)
        XCTAssertEqual(gate.admit(.web, input: "brugte biler Nordjylland Polo 60000 2024",
                                  offered: [.web], original: question), .needsPublicSearch)
        XCTAssertEqual(gate.admit(.web, input: "åbningstider bibliotek 2024", offered: [.web],
                                  original: "åbningstider bibliotek 2.024"), .needsPublicSearch)
        XCTAssertEqual(gate.admit(.web, input: "brugte biler 75.000", offered: [.web],
                                  original: question), .needsPublicSearch)
    }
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

extension AssistantToolCatalogTests {
    func testOnDeviceWorkspaceIsDiscoverableWithoutKeywords() {
        let prompt = "Hvad var det egentlig, vi fandt frem til i går?"
        let tools = AssistantToolCatalog.discover(prompt, kind: nil, workspace: true,
            actions: [], web: false, automaticWorkspaceReads: true)
        XCTAssertTrue(tools.contains(.listFiles))
        XCTAssertTrue(tools.contains(.readFiles))
        XCTAssertFalse(tools.contains(.saveNote))
        XCTAssertFalse(tools.contains(.web))
        XCTAssertFalse(AssistantToolCatalog.discover(prompt, kind: nil, workspace: false,
            actions: [], web: false, automaticWorkspaceReads: true).contains(.readFiles))
        XCTAssertFalse(AssistantToolCatalog.discover(prompt, kind: nil, workspace: true,
            actions: [], web: false).contains(.readFiles))
    }

    func testNoteWriteRequiresNonNegatedOriginalRequest() {
        for prompt in ["Opsummér, men gem ikke noget.", "Vis det uden at gemme.", "Do not save a note.", "Opret en påmindelse"] {
            var gate = AssistantToolGate()
            XCTAssertEqual(gate.admit(.saveNote, input: "gem nu", offered: [.saveNote], original: prompt), .needsSaveRequest)
        }
        let prompt = "Saml det vigtigste fra i går og gem et kort notat."
        let tools = AssistantToolCatalog.discover(prompt, kind: nil, workspace: true,
            actions: [], web: false, automaticWorkspaceReads: true)
        XCTAssertTrue(tools.contains(.saveNote))
        var gate = AssistantToolGate()
        XCTAssertEqual(gate.admit(.saveNote, input: "Min note", offered: Set(tools), original: prompt), .allowed)
    }

    func testBatchOnlyAcceptsUpToThreeDistinctUUIDs() throws {
        let ids = (0..<3).map { _ in UUID() }
        func encode(_ values: [String]) throws -> String {
            String(decoding: try JSONEncoder().encode(values), as: UTF8.self)
        }
        XCTAssertEqual(AssistantWorkspaceToolInput.sourceIDs(try encode(ids.map(\.uuidString))), ids)
        XCTAssertNil(AssistantWorkspaceToolInput.sourceIDs(try encode([ids[0].uuidString, ids[0].uuidString])))
        XCTAssertNil(AssistantWorkspaceToolInput.sourceIDs(try encode(ids.map(\.uuidString) + [UUID().uuidString])))
        XCTAssertNil(AssistantWorkspaceToolInput.sourceIDs(try encode(["../outside.md"])))
        XCTAssertNil(AssistantWorkspaceToolInput.sourceIDs("[]"))
    }
}

extension AssistantToolCatalogTests {
    func testExtraWorkspaceBudgetDoesNotIncreaseNetworkOrScriptAuthority() {
        let prompt = "Søg priser og gem et notat"
        let offered = Set(AssistantToolCatalog.ID.allCases)
        var gate = AssistantToolGate(budget: .localWorkspace)
        XCTAssertEqual(gate.admit(.listFiles, input: "", offered: offered, original: prompt), .allowed)
        XCTAssertEqual(gate.admit(.readFile, input: "one", offered: offered, original: prompt), .allowed)
        XCTAssertEqual(gate.admit(.readFile, input: "two", offered: offered, original: prompt), .allowed)
        XCTAssertEqual(gate.admit(.web, input: "priser", offered: offered, original: prompt), .limit)
        XCTAssertEqual(gate.admit(.script, input: "code", offered: offered, original: prompt), .limit)
        XCTAssertEqual(gate.admit(.readFile, input: "three", offered: offered, original: prompt), .allowed)
        XCTAssertEqual(gate.admit(.saveNote, input: "note", offered: offered, original: prompt), .allowed)
        XCTAssertEqual(gate.admit(.readFile, input: "four", offered: offered, original: prompt), .limit)
    }
}
