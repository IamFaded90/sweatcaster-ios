import XCTest
@testable import PhoneAgentCore

final class SourceAccessTests: XCTestCase {
    func testWorkspaceIDIsNotAnAttachmentOrAnOffset() {
        let id = UUID()
        XCTAssertTrue(AgentSourceAccess.fileEntry(id: id, name: "Indkøb.txt").contains("workspace_read input=" + id.uuidString))
        XCTAssertThrowsError(try AgentSourceAccess.attachment("privat tekst", input: id.uuidString)) { error in
            XCTAssertTrue(error.localizedDescription.contains("workspace_read"))
        }
        XCTAssertThrowsError(try AgentSourceAccess.attachment("", input: "0"))
        XCTAssertThrowsError(try AgentSourceAccess.attachment("abc", input: "3"))
    }

    func testOffsetReadsOnlyOneSharedBuffer() throws {
        XCTAssertTrue(try AgentSourceAccess.attachment("abc def", input: "4").hasSuffix("\ndef"))
        XCTAssertThrowsError(try AgentSourceAccess.attachment("abc def", input: "0,2000"))
    }
}
