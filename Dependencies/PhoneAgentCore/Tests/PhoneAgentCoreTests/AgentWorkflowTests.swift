import Foundation
import XCTest
@testable import PhoneAgentCore

final class AgentWorkflowTests: XCTestCase {
    let tools: [AgentToolSpec] = [
        .init("find", "Find", textFields: ["query"]),
        .init("read", "Read", inputSources: ["find"]),
        .init("other", "Other"),
        .init("join", "Combine", inputSources: ["read", "other"]),
        .init("save", "Save", changesData: true, approval: true, inputSources: ["join"])
    ]

    private func record() throws -> AgentRecord {
        var t = AgentRecord(owner: UUID(), goal: "Sammenhold", model: "phone")
        t.workPlan = try XCTUnwrap(AgentWorkPlan.make(proposal: ["find","read","other","join","save"],
            first: "find", allowed: Dictionary(uniqueKeysWithValues: tools.map { ($0.name,$0) })))
        for name in ["find","read","other","join"] { add(name, to: &t) }
        return t
    }

    private func add(_ name: String, to t: inout AgentRecord, ok: Bool = true, input: String = "A") {
        let c = AgentCall(tool: name, input: input)
        t.calls.append(c)
        t.receipts.append(AgentReceipt(call: c, output: "data", verified: ok, changesData: name == "save"))
    }

    func testRefreshInvalidatesOnlyDependentReadsEvenAfterReopening() throws {
        var t = try record()
        XCTAssertEqual(t.unattemptedReads, ["save"])
        add("find", to: &t)
        t = try JSONDecoder().decode(AgentRecord.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(t.unattemptedReads, ["read","join","save"])
        XCTAssertEqual(AgentWorkPlan.frontier(t, tools: tools)?.name, "read")
        XCTAssertFalse(AgentWorkPlan.hasVerifiedInputs("join", in: t, tools: tools))
        XCTAssertEqual(t.stages.first { $0.name == "join" }?.phase, .unconfirmed)
        XCTAssertFalse(t.confirmedWork.contains { $0.tool == "join" })
        XCTAssertTrue(t.confirmedWork.contains { $0.tool == "other" })
        XCTAssertEqual(t.stages.first { $0.name == "other" }?.phase, .verified)
        add("read", to: &t)
        XCTAssertEqual(AgentWorkPlan.frontier(t, tools: tools)?.name, "join")
        add("join", to: &t)
        XCTAssertEqual(t.unattemptedReads, ["save"])
        XCTAssertEqual(t.receipts.count, 7)
    }

    func testFailureAndDeletionDoNotResurrectOldAnswer() throws {
        var t = try record()
        add("find", to: &t, ok: false)
        XCTAssertNil(AgentWorkPlan.frontier(t, tools: tools))
        XCTAssertFalse(AgentWorkPlan.hasVerifiedInputs("read", in: t, tools: tools))
        t.deletedResults.insert(try XCTUnwrap(t.receipts.last?.id))
        XCTAssertEqual(t.unattemptedReads, ["find","read","join","save"])
        add("read", to: &t)
        XCTAssertFalse(AgentWorkPlan.hasVerifiedInputs("join", in: t, tools: tools))
        XCTAssertEqual(AgentWorkPlan.frontier(t, tools: tools)?.name, "find")
    }

    func testWritesNeverReopenAndUnknownOutcomeBlocksRevision() throws {
        var t = try record()
        add("save", to: &t)
        add("other", to: &t)
        XCTAssertEqual(t.unattemptedReads, ["join"])
        XCTAssertNil(AgentWorkPlan.frontier(t, tools: tools))
        var unresolved = try record()
        unresolved.state = .needsHelp
        add("save", to: &unresolved, ok: false)
        XCTAssertThrowsError(try AgentContinuation.revised(unresolved, owner: unresolved.owner, message: "Ret beløbet"))
    }

    func testNoOldReceiptAuthorizesNextRevisionOrLegacyPlan() throws {
        var t = try record()
        t.workPlan = try JSONDecoder().decode(AgentWorkPlan.self, from: Data(#"{"tools":["find","read","other","join"],"checks":0}"#.utf8))
        add("find", to: &t)
        XCTAssertEqual(AgentWorkPlan.frontier(t, tools: tools)?.name, "read")
        t.state = .completed
        let changed = try AgentContinuation.revised(t, owner: t.owner, message: "Skift datakilden")
        XCTAssertTrue(changed.currentReceipts.isEmpty)
        XCTAssertFalse(AgentWorkPlan.hasVerifiedInputs("join", in: changed, tools: tools))
    }

    func testRepeatedConsumersNeedTwoDistinctNewInputsAfterParentRefresh() throws {
        var t = try record()
        t.workPlan = try XCTUnwrap(AgentWorkPlan.make(proposal: ["find","read","read","other","join","save"],
            first: "find", allowed: Dictionary(uniqueKeysWithValues: tools.map { ($0.name,$0) })))
        add("read", to: &t, input: "B")
        add("join", to: &t)
        XCTAssertEqual(t.unattemptedReads, ["save"])
        add("find", to: &t)
        add("read", to: &t, input: "B")
        add("read", to: &t, input: " B ")
        XCTAssertEqual(t.unattemptedReads, ["read","join","save"])
        XCTAssertFalse(AgentWorkPlan.hasVerifiedInputs("join", in: t, tools: tools))
        add("read", to: &t, input: "A")
        XCTAssertTrue(AgentWorkPlan.hasVerifiedInputs("join", in: t, tools: tools))
    }

    func testExplicitUserURLDoesNotInvalidateAnIndependentPage() throws {
        let catalog: [AgentToolSpec] = [
            .init("web_search", "Search"),
            .init("web_read", "Read", inputSources: ["web_search"])
        ]
        var t = AgentRecord(owner: UUID(), goal: "Læs https://a.example.test og søg efter alternativer", model: "phone")
        t.workPlan = try XCTUnwrap(AgentWorkPlan.make(proposal: ["web_read","web_search"],
            first: "web_read", allowed: Dictionary(uniqueKeysWithValues: catalog.map { ($0.name,$0) })))
        add("web_read", to: &t, input: "https://a.example.test")
        add("web_search", to: &t, input: "andet")
        XCTAssertTrue(t.unattemptedReads.isEmpty)
        XCTAssertNil(AgentWorkPlan.frontier(t, tools: catalog))
    }
}
