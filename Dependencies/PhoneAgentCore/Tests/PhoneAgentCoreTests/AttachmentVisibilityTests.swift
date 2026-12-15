import Foundation
import XCTest
import PhoneAgentCore

// Use the same public interface as PhoneServiceAccess, without @testable access.
final class AttachmentVisibilityTests: XCTestCase {
    func testAttachmentSignalSurvivesReopeningWithoutTheSharedFlag() throws {
        let text = "Levering koster 50 kr."
        var task = AgentRecord(owner: UUID(), goal: "Tjek levering", model: "test", context: text)
        XCTAssertFalse(task.hasIndexedFilePassages)
        task.indexSharedPassages([.init(id: UUID(), name: "Bilag.txt", text: text)], in: text)
        XCTAssertTrue(task.hasIndexedFilePassages)
        task.hasSharedFile = nil
        let encoded = try JSONEncoder().encode(task)
        let reopened = try JSONDecoder().decode(AgentRecord.self, from: encoded)
        XCTAssertTrue(reopened.hasIndexedFilePassages)
    }

    func testUnmatchedTextIsNotIndexed() {
        var task = AgentRecord(owner: UUID(), goal: "Læs mail", model: "test", context: "Kontekst")
        task.indexSharedPassages([.init(id: UUID(), name: "Bilag.txt", text: "Ukendt")], in: task.context)
        XCTAssertFalse(task.hasIndexedFilePassages)
    }
}
