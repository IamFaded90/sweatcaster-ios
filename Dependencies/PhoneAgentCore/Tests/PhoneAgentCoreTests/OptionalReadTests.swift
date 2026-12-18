import XCTest
@testable import PhoneAgentCore

final class OptionalReadTests: XCTestCase {
    private func request(_ goal: String) -> AgentRecord {
        var task = AgentRecord(owner: UUID(), goal: goal, model: "synthetic")
        task.requiresEvidence = AgentIntent.needsEvidence(goal)
        return task
    }

    func testAmbiguousQuestionOffersLocalToolsWithoutRequiringOne() {
        let task = request("Hvad betyder 15 % af 840 kr?")
        XCTAssertTrue(AgentOptionalRead.eligible(task))
        XCTAssertFalse(task.requiresEvidence)
        XCTAssertTrue(AgentOptionalRead.allows(.calculator, for: task))
        XCTAssertTrue(AgentOptionalRead.allows(.init("date", ""), for: task))
        for name in ["web_search", "web_read", "tool_help", "mail_find", "memory_search", "contacts_find",
                     "calendar_list", "task_recall", "connected_read", "source_read", "document_create"] {
            XCTAssertFalse(AgentOptionalRead.allows(.init(name, ""), for: task), name)
        }
        XCTAssertFalse(AgentOptionalRead.allows(.init("date", "", changesData: true), for: task))
        XCTAssertFalse(AgentOptionalRead.allows(.init("date", "", approval: true), for: task))
        XCTAssertFalse(AgentOptionalRead.allows(.init("date", "", replaySafe: false), for: task))
    }

    func testPublicSourcesOnlyFromTheCurrentTurn() {
        let tool = AgentToolSpec("web_search", "")
        var task = request("Hvad betyder den nye danske ferielov ifølge offentlige kilder?")
        XCTAssertTrue(AgentOptionalRead.allows(tool, for: task))
        var ordinary = request("Hvad betyder ferieloven?")
        ordinary.context = task.goal
        XCTAssertFalse(AgentOptionalRead.allows(tool, for: ordinary))
        task.cloudProvider = "cloud"
        XCTAssertFalse(AgentOptionalRead.eligible(task))
        task.cloudProvider = nil
        task.hasSharedFile = true
        XCTAssertFalse(AgentOptionalRead.eligible(task))
        task.hasSharedFile = false
        task.revision = 1
        XCTAssertFalse(AgentOptionalRead.eligible(task))
    }

    func testConversationAndPrivateMaterialStayOut() {
        for goal in ["Hej med dig!", "Tak for hjælpen", "Hvorfor regner det i dag?", "Skriv et kort digt.",
                     "Oversæt “send min mail” til engelsk.", "Hvordan kan jeg selv dele en fil?",
                     "Hvad betyder min lægejournal ifølge offentlige kilder?", "Hvad betyder abc@example.com?",
                     "Hvad betyder dette uden opslag?", "Hvad betyder det i min kalender?"] {
            XCTAssertFalse(AgentOptionalRead.candidate(goal), goal)
        }
    }
}
