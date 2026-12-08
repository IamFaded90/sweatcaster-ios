import Foundation
import XCTest
@testable import PhoneAgentCore

final class AgentMediaImportTests: XCTestCase {
    func testRepositoryDoesNotAcceptTruncatedEmptyOrLinkedCopies() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let output = root.appendingPathComponent("clip.mp4")
        let linked = root.appendingPathComponent("link.mp4")
        XCTAssertFalse(AgentMediaImportCheck.acceptsCopy(at: output, expectedBytes: 4))
        try Data([1, 2, 3, 4]).write(to: output)
        XCTAssertTrue(AgentMediaImportCheck.acceptsCopy(at: output, expectedBytes: 4))
        XCTAssertTrue(AgentMediaImportCheck.acceptsCopy(at: output, expectedBytes: nil))
        XCTAssertFalse(AgentMediaImportCheck.acceptsCopy(at: output, expectedBytes: 5))
        try fm.createSymbolicLink(at: linked, withDestinationURL: output)
        XCTAssertFalse(AgentMediaImportCheck.acceptsCopy(at: linked, expectedBytes: 4))
        try Data().write(to: output)
        XCTAssertFalse(AgentMediaImportCheck.acceptsCopy(at: output, expectedBytes: nil))
    }
}
