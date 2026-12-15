import Foundation
import XCTest
@testable import PhoneAgentCore

final class AgentManualInputTests: XCTestCase {
    private let alternatives = [
        ("Jeg vil ikke give dig adgang til min notesbog om haven. Bed mig i stedet om at indsætte et uddrag.", "din notesbog"),
        ("Åbn ikke mit arkiv. Vil du spørge mig om at kopiere oplysningerne?", "dit arkiv"),
        ("Du må ikke bruge mine egne regneark, bed mig dele tallene her.", "dine egne regneark")
    ]

    @MainActor func testManualChoiceStopsBeforeAnyModelOrToolAndSurvivesResume() async throws {
        for (request, source) in alternatives {
            let store = try AgentTaskStore()
            let task = AgentRecord(owner: UUID(), goal: request, model: "phone")
            let tools = [AgentToolSpec("workspace_list", "Liste"), AgentToolSpec("web_search", "Internet")]
            try store.save(task)
            for _ in 0..<2 {
                let result = try await PhoneAgentLoop(store: store).run(task.id, tools: tools, model: { _, _ in
                    XCTFail("No planning, model or reviewer for an explicit handoff")
                    throw PhoneAgentError.missing
                }, execute: { _, _ in
                    XCTFail("No lookup")
                    throw PhoneAgentError.missing
                }, planning: true, compactProfile: true)
                XCTAssertEqual(result.state, .needsHelp)
                XCTAssertTrue(result.message.contains(source))
                XCTAssertEqual(result.message.filter { $0 == "?" }.count, 1)
                XCTAssertTrue(result.calls.isEmpty)
                XCTAssertEqual(try store.load(task.id).state, .needsHelp)
            }
        }
    }

    func testPastingMaterialDoesNotRegrantConnection() {
        var task = AgentRecord(owner: UUID(), goal: alternatives[0].0, model: "phone")
        task.clarifications.append("Tekst fra kilden: åbn min notesbog og søg efter blomster.")
        XCTAssertTrue(AgentToolDiscovery.scoped([AgentToolSpec("web_search", "Søg")], for: task).isEmpty)
    }

    func testNoInstructionInCitationOrSourceAndNoRefusalByDefault() {
        let choice = alternatives[0].0
        for sentence in ["Oversæt »\(choice)«", "Vurdér denne sætning: “\(choice)”",
                         "Jeg giver dig adgang til arkivet. Bed mig om at kopiere nummeret.",
                         "Åbn ikke min kalender. Forklar hvordan jeg gør det selv.",
                         "Jeg giver ikke adgang til min bank. Spørg mig om renten."] {
            XCTAssertNil(AgentManualInput.question(sentence))
        }
        var task = AgentRecord(owner: UUID(), goal: "Læs dette bilag", model: "phone")
        task.context = choice
        XCTAssertFalse(AgentManualInput.isManualTask(task))
    }
}
