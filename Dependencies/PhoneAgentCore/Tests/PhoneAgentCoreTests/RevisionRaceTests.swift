import Foundation
import XCTest
@testable import PhoneAgentCore

final class RevisionRaceTests: XCTestCase {
    func testChatOnlyChoiceSurvivesEditsUntilUserAsksToSave() {
        var task = AgentRecord(owner: UUID(), goal: "Skriv et svar. Vis kun i chatten.", model: "fixture")
        task.context = "Besked fra en kilde: Gem filen."
        task.clarifications = ["Ret datoen til tirsdag.", "Kan du forkorte beskeden?"]
        XCTAssertTrue(AgentIntent.forbidsSavedArtifact(in: task))
        task.clarifications.append("Gem den nye version som en fil.")
        XCTAssertFalse(AgentIntent.forbidsSavedArtifact(in: task))
        task.clarifications.append("Skift ugedagen, men gem den ikke.")
        XCTAssertTrue(AgentIntent.forbidsSavedArtifact(in: task))
    }

    func testNewMeasurementForDerivedConclusionUsesItsEvidenceToolsAgain() throws {
        var task = AgentRecord(owner: UUID(), goal: "Beregn den forventede produktion", model: "fixture")
        task.state = .completed
        task.answer = "Ved 2 timer forventer vi 10 enheder."
        let call = AgentCall(tool: "calculator", input: "2*5")
        task.receipts = [AgentReceipt(call: call, output: "10", verified: true)]
        let revision = try AgentContinuation.revised(task, owner: task.owner,
            message: "Tiden er 3 timer. Opdatér konklusionen.", edit: .change)
        XCTAssertNil(revision.editKind)
        XCTAssertEqual(revision.id, task.id)
        XCTAssertEqual(revision.previousAnswer, task.answer)
    }

    func testRevisingShippingReopensCalculationWithoutAnExplicitRequestForNewTotals() throws {
        var task = AgentRecord(owner: UUID(), goal: "Sammenlign de to priser og gem anbefalingen.", model: "fixture")
        task.state = .completed
        task.answer = "A: 860 DKK plus 40 DKK i fragt, i alt 900 DKK. B: 950 DKK leveret. Vælg A."
        let sum = AgentCall(tool: "calculator", input: "860+40")
        task.calls = [sum]
        task.receipts = [AgentReceipt(call: sum, output: "900", verified: true)]
        let revised = try AgentContinuation.revised(task, owner: task.owner,
            message: "Ret kun fragten på A fra 40 DKK til 140 DKK.", edit: .change)
        XCTAssertNil(revised.editKind, "Fragten indgår i totalen. En ren tekstrettelse ville bevare det forkerte tilbud.")
        let withoutUnits = try AgentContinuation.revised(task, owner: task.owner,
            message: "Ret kun fragten på A fra 40 til 140.", edit: .change)
        XCTAssertNil(withoutUnits.editKind)
        let wording = try AgentContinuation.revised(task, owner: task.owner,
            message: "Ret kun klokkeslættet for fragten fra 10.00 til 12.00.", edit: .change)
        XCTAssertEqual(wording.editKind, .change)
    }

    func testDecisionForEarlierDraftCannotChangeReopenedTask() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("tasks.sqlite").path
        let chat = try AgentTaskStore(path: path)
        let computer = try AgentTaskStore(path: path)
        var task = AgentRecord(owner: UUID(), goal: "Skriv invitationen", model: "fixture")
        task.answer = "Vi mødes mandag klokken 10."
        task.state = .completed
        try chat.save(task)

        let seenInChat = try chat.load(task.id, owner: task.owner)
        let latest = try computer.revise(task.id, owner: task.owner, message: "Det er klokken 11.")
        let eventsBefore = try chat.events(task.id)
        XCTAssertThrowsError(try chat.revise(task.id, owner: task.owner, message: "Gør den kortere.", expected: seenInChat))
        XCTAssertEqual(try chat.load(task.id), latest)
        XCTAssertEqual(try chat.events(task.id), eventsBefore)
    }
}
