import XCTest
@testable import SweatCaster

final class AssistantScriptTests: XCTestCase {
    func testRequestRequiresOneBoundedInputAndSafeResultName() throws {
        let valid = AssistantScriptRequest(name: "sum.json", code: "return JSON.parse(input).reduce((a,b)=>a+b,0)", fileID: nil, input: "[1,2]")
        XCTAssertEqual(try AssistantScriptRequest.decode(String(decoding: JSONEncoder().encode(valid), as: UTF8.self)), valid)
        for invalid in [
            AssistantScriptRequest(name: "../outside", code: "return input", fileID: nil, input: nil),
            AssistantScriptRequest(name: "sum", code: "return input", fileID: UUID(), input: "secret"),
            AssistantScriptRequest(name: "sum", code: String(repeating: "a", count: 8001), fileID: nil, input: nil)
        ] {
            XCTAssertThrowsError(try AssistantScriptRequest.decode(String(decoding: JSONEncoder().encode(invalid), as: UTF8.self)))
        }
    }
    func testDiscoveryDoesNotEnableScriptsOnUnrelatedRead() {
        XCTAssertFalse(AssistantToolCatalog.discover("Læs mit dokument", kind: .document, workspace: true, actions: [], web: false).contains(.script))
        XCTAssertTrue(AssistantToolCatalog.discover("Beregn summen i min fil", kind: .document, workspace: true, actions: [], web: false).contains(.script))
        XCTAssertFalse(AssistantToolCatalog.discover("Beregn summen", kind: nil, workspace: false, actions: [], web: false).contains(.script))
    }
}
