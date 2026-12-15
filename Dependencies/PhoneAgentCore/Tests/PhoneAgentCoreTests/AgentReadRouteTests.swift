import Foundation
import XCTest
@testable import PhoneAgentCore

final class AgentReadRouteTests: XCTestCase {
    private let tools: [AgentToolSpec] = [
        .init("lookup", "Find poster", textFields: ["query"]),
        .init("open", "Læs én post", inputSources: ["lookup"]),
        .init("other", "Hent uafhængigt grundlag"),
        .init("compare", "Sammenhold", inputSources: ["open", "other"]),
        .init("publish", "Gem", changesData: true, approval: true, inputSources: ["compare"])
    ]

    private var allowed: [String:AgentToolSpec] {
        Dictionary(uniqueKeysWithValues: tools.map { ($0.name, $0) })
    }

    private func record(_ steps: [String]) -> AgentRecord {
        var task = AgentRecord(owner: UUID(), goal: "Sammenhold kilderne", model: "phone")
        task.workPlan = AgentWorkPlan(tools: steps)
        return task
    }

    private func attempted(_ name: String, _ input: String, in task: inout AgentRecord, verified: Bool = true) {
        let call = AgentCall(tool: name, input: input)
        task.calls.append(call)
        task.receipts.append(AgentReceipt(call: call, output: "data", verified: verified))
    }

    func testFailedInputLeavesIndependentBranchAvailableButBlocksTheJoin() {
        var task = record(["compare", "publish"])
        attempted("lookup", "A", in: &task, verified: false)
        XCTAssertEqual(AgentWorkPlan.frontier(task, tools: tools)?.name, "other")
        XCTAssertEqual(AgentWorkPlan.prerequisiteGap("compare", in: task, tools: tools), ["other"])
        let ordered = AgentToolDiscovery.ordered(tools, task: task, required: [])
        XCTAssertEqual(ordered.first?.name, "other")
        XCTAssertEqual(Set(ordered.map(\.name)), Set(allowed.keys))
        attempted("other", "B", in: &task)
        XCTAssertNil(AgentWorkPlan.frontier(task, tools: tools))
        XCTAssertFalse(AgentWorkPlan.hasVerifiedInputs("compare", in: task, tools: tools))
        attempted("lookup", "C", in: &task)
        XCTAssertEqual(AgentWorkPlan.frontier(task, tools: tools)?.name, "open")
        attempted("open", "C", in: &task)
        XCTAssertEqual(AgentWorkPlan.frontier(task, tools: tools)?.name, "compare")
        XCTAssertTrue(AgentWorkPlan.hasVerifiedInputs("compare", in: task, tools: tools))
        task.rejectedCalls = [AgentCall(tool: "other", input: "D")]
        XCTAssertNil(AgentWorkPlan.frontier(task, tools: tools))
    }

    func testVerifiedIntermediateStopsEarlierTraversalAndSharedParentIsRequestedOnce() {
        let shared = tools + [AgentToolSpec("review", "Kontrollér", inputSources: ["lookup", "open"])]
        let links = AgentWorkPlan.sourceLinks(shared)
        XCTAssertEqual(AgentWorkPlan.missingInputs(["compare", "review"], links: links), ["lookup", "open", "other"])
        XCTAssertEqual(AgentWorkPlan.missingInputs(["compare"], links: links, verified: ["open"]), ["other"])
        XCTAssertTrue(AgentWorkPlan.missingInputs(["compare"], links: links, verified: ["compare"]).isEmpty)
    }

    func testHiddenCyclicAndApprovalInputsAreNotPresentedAsReady() {
        let all = tools + [
            AgentToolSpec("ask", "Indhent samtykke", approval: true),
            AgentToolSpec("a", "A", inputSources: ["b"]),
            AgentToolSpec("b", "B", inputSources: ["a"]),
            AgentToolSpec("loop", "Selv", inputSources: ["loop"]),
            AgentToolSpec("private", "Fortrolig", inputSources: ["lookup", "unavailable"]),
            AgentToolSpec("locked", "Kræver samtykke", inputSources: ["ask"]),
            AgentToolSpec("after", "Afhænger af en skrivning", inputSources: ["publish"])
        ]
        let links = AgentWorkPlan.sourceLinks(all)
        for name in ["a", "b", "loop", "private", "locked", "after"] {
            XCTAssertNil(links[name])
            XCTAssertNil(AgentWorkPlan.frontier(record([name, "publish"]), tools: all))
        }
    }

    func testDistinctReadInputsSurviveSerializationAndDeletedOrOldReceiptsDoNotCount() throws {
        let plan = try XCTUnwrap(AgentWorkPlan.parse(
            #"{"steps":["lookup","open","open","compare"],"check":"Begge kilder er vurderet"}"#,
            allowed: allowed))
        var task = record([])
        task.workPlan = plan
        attempted("lookup", "all", in: &task)
        attempted("open", "A", in: &task)
        attempted("open", " A ", in: &task)
        XCTAssertEqual(task.unattemptedReads, ["open", "compare"])
        XCTAssertEqual(AgentWorkPlan.frontier(task, tools: tools)?.name, "open")
        attempted("open", "B", in: &task)
        task = try JSONDecoder().decode(AgentRecord.self, from: JSONEncoder().encode(task))
        XCTAssertEqual(task.unattemptedReads, ["compare"])
        XCTAssertEqual(AgentWorkPlan.frontier(task, tools: tools)?.name, "other")
        task.deletedResults.insert(try XCTUnwrap(task.receipts.last?.id))
        XCTAssertEqual(task.unattemptedReads, ["open", "compare"])
        task.revisionReceiptStart = task.receipts.count
        XCTAssertEqual(task.unattemptedReads, plan.tools)
        XCTAssertEqual(AgentWorkPlan.frontier(task, tools: tools)?.name, "lookup")
    }

    func testCorrectionCannotDropRepeatedReadOrRequiredStep() {
        let links = AgentWorkPlan.sourceLinks(tools)
        let plan = AgentWorkPlan(tools: ["open", "open", "other", "publish"])
        func keeps(_ names: [String]) -> Bool {
            AgentWorkPlan.preservesSteps(of: plan, in: AgentWorkPlan(tools: names), links: links,
                                         allowed: allowed, required: ["other"])
        }
        XCTAssertFalse(keeps(["lookup", "open", "other", "publish"]))
        XCTAssertFalse(keeps(["lookup", "open", "open", "publish"]))
        XCTAssertTrue(keeps(["lookup", "open", "open", "other", "compare", "publish"]))
    }

    func testOneVerifiedAndOneFailedInputNeverMakeTheWholeSetReady() {
        var task = record(["lookup", "open", "open", "other", "compare"])
        attempted("lookup", "list", in: &task)
        attempted("other", "independent", in: &task)
        attempted("open", "A", in: &task)
        XCTAssertEqual(AgentWorkPlan.prerequisiteGap("compare", in: task, tools: tools), ["open"])
        XCTAssertFalse(AgentWorkPlan.hasVerifiedInputs("compare", in: task, tools: tools))
        attempted("open", "B", in: &task, verified: false)
        XCTAssertEqual(task.unattemptedReads, ["compare"])
        XCTAssertFalse(AgentWorkPlan.hasVerifiedInputs("compare", in: task, tools: tools))
        XCTAssertNil(AgentWorkPlan.frontier(task, tools: tools))
        attempted("open", "B", in: &task)
        XCTAssertTrue(AgentWorkPlan.hasVerifiedInputs("compare", in: task, tools: tools))
        XCTAssertEqual(AgentWorkPlan.frontier(task, tools: tools)?.name, "compare")
    }

    func testRepeatablePlanNamesNeverPermitRepeatedWritesOrApprovalOnlyCalls() throws {
        var catalog = allowed
        catalog["prompt"] = AgentToolSpec("prompt", "Spørg", approval: true, textFields: ["query"])
        catalog["once"] = AgentToolSpec("once", "Læs", replaySafe: false, inputSources: ["lookup"])
        for name in ["publish", "prompt", "once", "other", "unknown"] {
            XCTAssertNil(AgentWorkPlan.make(proposal: [name, name], first: name, allowed: catalog))
        }
        XCTAssertNil(AgentWorkPlan.parse(#"{"steps":["open","open"],"steps":["lookup","open"],"check":"ok"}"#, allowed: catalog))
        XCTAssertNil(AgentWorkPlan.make(proposal: Array(repeating: "open", count: 7), first: "open", allowed: catalog))
        var task = record([])
        task.readOnlyTurn = true
        let prompt = try AgentWorkPlan.request(task, tools: tools, required: ["publish"])
        XCTAssertFalse(prompt.contains("publish"))
        XCTAssertTrue(prompt.contains("repeatable"))
    }

    func testReplanPreservesFirstOfTwoReadsAndTheOriginalCheckAfterReopen() throws {
        var task = record(["lookup", "open", "open", "compare"])
        task.workPlan?.completionCheck = "Begge bilag og den fælles frist"
        attempted("lookup", "all", in: &task)
        attempted("open", "A", in: &task)
        attempted("open", " A ", in: &task)
        task = try JSONDecoder().decode(AgentRecord.self, from: JSONEncoder().encode(task))
        let replacement = try XCTUnwrap(AgentWorkPlan.revisedReads(["open", "other", "compare"],
            next: "open", task: task, allowed: allowed, required: ["other"]))
        XCTAssertEqual(replacement.tools, ["lookup", "open", "open", "other", "compare"])
        XCTAssertEqual(replacement.completionCheck, task.workPlan?.completionCheck)
        task.workPlan = replacement
        XCTAssertEqual(task.unattemptedReads, ["open", "other", "compare"])
        attempted("open", "B", in: &task)
        XCTAssertEqual(task.unattemptedReads, ["other", "compare"])
        XCTAssertFalse(AgentWorkPlan.hasVerifiedInputs("compare", in: task, tools: tools))
    }

    func testFailedBranchCannotDropAnIndependentOrPreviouslyOmittedRequirement() {
        var task = record(["lookup", "other"])
        attempted("lookup", "bad", in: &task, verified: false)
        task.needsFreshPlanning = true
        var catalog = allowed
        catalog["extra"] = .init("extra", "Ekstra")
        catalog["alternate"] = .init("alternate", "Andet opslag")
        func revise(_ names: [String], required: Set<String>) -> AgentWorkPlan? {
            AgentWorkPlan.revisedReads(names, next: "alternate", task: task, allowed: catalog, required: required)
        }
        XCTAssertNil(revise(["alternate", "extra"], required: []))
        XCTAssertNil(revise(["alternate", "other"], required: ["extra"]))
        XCTAssertNil(revise(["alternate", "other"], required: ["lookup"]))
        XCTAssertNotNil(revise(["alternate", "other", "extra"], required: ["extra"]))
    }

    func testRecoverMalformedArgumentsSeparatelyFromTransientFailures() throws {
        var task = record(["lookup", "open"])
        task.state = .paused
        attempted("lookup", "offline", in: &task, verified: false)
        XCTAssertNotNil(task.retryableRead(using: tools))
        attempted("lookup", "bad", in: &task, verified: false)
        task.receipts[1].invalidReadInput = true
        XCTAssertNil(task.retryableRead(using: tools))
        attempted("other", "ok", in: &task)
        task = try JSONDecoder().decode(AgentRecord.self, from: JSONEncoder().encode(task))
        XCTAssertEqual(AgentDelivery.unresolvedCalls(task, invalidOnly: true), ["lookup": ["bad"]])
        task.revisionReceiptStart = task.receipts.count
        XCTAssertTrue(AgentDelivery.unresolvedCalls(task, invalidOnly: true).isEmpty)
    }

    func testFocusedHelpKeepsNamespacedReadIntact() {
        let catalog = tools + [AgentToolSpec("vault.open-file", "Læs ét dokument fra arkivet")]
        let hint = AgentToolDiscovery.focusedContract("Brug vault.open-file. Brug derefter open.", candidates: catalog)
        XCTAssertTrue(hint.contains("vault.open-file · Læs ét dokument"))
        XCTAssertTrue(AgentToolDiscovery.focusedContract("Brug vault.open.", candidates: catalog).isEmpty)
    }
}
