import Foundation
import XCTest
@testable import PhoneAgentCore

@MainActor final class AgentRelevantMemoryTests: XCTestCase {
    func testPriceMemoryIsRelevantAndCannotCrowdOutTaskOrCrossOwners() async throws {
        let store = try AgentTaskStore()
        let me = AgentRecord(owner: UUID(), goal: "Gem præferencer", model: "test")
        let someoneElse = AgentRecord(owner: UUID(), goal: "Gem præferencer", model: "test")
        try store.save(me); try store.save(someoneElse)
        let currency = AgentFact(id: UUID(), taskID: me.id, text: "Vis altid priser i DKK")
        try store.remember(currency)
        for irrelevant in ["Foretrækker sort kaffe", "Altid grøn baggrund", "Foretrækker skateboard"] {
            try store.remember(.init(id: UUID(), taskID: me.id, text: irrelevant))
        }
        try store.remember(.init(id: UUID(), taskID: someoneElse.id, text: "Vis altid priser i SEK"))
        let goal = "Hvor dyr er prisen på kortet?"
        XCTAssertEqual(try store.contextMemories(owner: me.owner, query: goal).map(\.id), [currency.id])
        XCTAssertTrue(try store.contextMemories(owner: me.owner, query: goal, corrections: ["Denne gang i EUR."]).isEmpty)
        XCTAssertTrue(try store.contextMemories(owner: me.owner, query: "Hvad betyder ordet vulkan?").isEmpty)
    }

    func testActualPlannerDoesNotSeeOldCurrencyAfterCorrection() async throws {
        let store = try AgentTaskStore()
        let history = AgentRecord(owner: UUID(), goal: "Gem valuta", model: "test")
        try store.save(history)
        try store.remember(.init(id: UUID(), taskID: history.id, text: "Vis altid priser i DKK"))
        var task = AgentRecord(owner: history.owner, goal: "Forklar priserne", model: "test")
        task.clarifications = ["Denne gang: vis det i EUR."]
        task.requiresEvidence = false
        try store.save(task)
        var plannerCalled = false
        _ = try await PhoneAgentLoop(store: store).run(task.id, tools: [], model: { prompt, _ in
            plannerCalled = true
            XCTAssertFalse(prompt.contains("Vis altid priser i DKK"))
            XCTAssertTrue(prompt.contains("Denne gang: vis det i EUR."))
            return #"{"finish":"Jeg bruger EUR i denne opgave.","evidence":[]}"#
        }, execute: { _, _ in
            XCTFail("No tools needed to confirm a wording change")
            throw PhoneAgentError.missing
        })
        XCTAssertTrue(plannerCalled)
    }
}
