import XCTest
@testable import PhoneAgentCore

final class CostEvidenceTests: XCTestCase {
    private func quotes() -> AgentRecord {
        var task = AgentRecord(owner: UUID(), goal: "Sammenhold tilbuddene. Hvad bliver billigst leveret?", model: "test")
        for (name, body) in [("Syd", "Samme vare, 721,50 DKK. Porto oplyses efter adresse."),
                             ("Nord", "Samme vare, 800 DKK inkl. levering.")] {
            let id = UUID()
            let call = AgentCall(tool: "workspace_read", input: id.uuidString)
            task.calls.append(call)
            task.receipts.append(.init(call: call, output: "Fil \(id) · \(name).txt\n" + body, verified: true))
        }
        return task
    }

    func testMissingDeliveryUsesKnownBaseAndOnlyAsksForShipping() throws {
        var task = quotes()
        let open = try XCTUnwrap(AgentCostEvidence.comparison(in: task))
        XCTAssertTrue(try XCTUnwrap(open.question).contains("Syd"))
        XCTAssertTrue(try XCTUnwrap(open.question).contains("721,50") || open.question!.contains("721,5"))
        XCTAssertNil(open.summary)
        task.clarifications.append("Hos Syd koster fragten 100,25 kr.")
        let known = try XCTUnwrap(AgentCostEvidence.comparison(in: task))
        XCTAssertNil(known.question)
        XCTAssertTrue(try XCTUnwrap(known.summary).contains("821,75"))
        XCTAssertTrue(try XCTUnwrap(known.summary).contains("Nord: 800 DKK inklusive levering"))
        XCTAssertNil(known.feedback(for: try XCTUnwrap(known.summary)))
        XCTAssertNil(known.feedback(for: "Nord er billigst.\nSyd:\n- Vare: 721,50 DKK\n- Samlet pris: 821,75 DKK\nNord:\n- Samlet pris: 800 DKK"))
        XCTAssertNotNil(known.feedback(for: "Nord koster 800 DKK. Syd koster 821,75 DKK. Syd er billigst."))
        XCTAssertNotNil(known.feedback(for: "Nord er billigst til 799 DKK. Syd koster 821,75 DKK."))
        XCTAssertNotNil(known.feedback(for: "Nord: 800 DKK + 30 DKK = 830 DKK. Syd koster 821,75 DKK. Nord er billigst."))
        XCTAssertNotNil(known.feedback(for: "Nord: 800 DKK + 0 kr. fragt = 800 DKK. Syd koster 821,75 DKK. Nord er billigst."))
        task.clarifications.append("Ret leveringen for Syd til 12 kr.")
        let revised = try XCTUnwrap(AgentCostEvidence.comparison(in: task))
        XCTAssertTrue(try XCTUnwrap(revised.summary).contains("Laveste leverede pris: Syd."))
        task.clarifications += ["Nord har opdateret fragt til 40 kr.", "Den nye totalpris for Nord er 700 kr."]
        let bundled = try XCTUnwrap(AgentCostEvidence.comparison(in: task))
        XCTAssertNil(bundled.question)
        XCTAssertTrue(try XCTUnwrap(bundled.summary).contains("Nord: 700 DKK inklusive levering."))
    }

    func testAmbiguityAndDeletedSourcesDoNotSupportAConclusion() throws {
        var task = quotes()
        task.clarifications.append("Fragt er 40 kr., ved ikke hvilket tilbud.")
        XCTAssertTrue(try XCTUnwrap(AgentCostEvidence.comparison(in: task)?.question).contains("Hvilket tilbud"))
        task.clarifications.removeAll()
        task.deletedResults.insert(task.receipts[0].id)
        XCTAssertNil(AgentCostEvidence.comparison(in: task))
    }

    @MainActor func testRefusedScopeCannotSaveAnIncompleteTableOrSpendMoreChecksAfterReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("cost-test.sqlite").path
        let store = try AgentTaskStore(path: path)
        var task = quotes()
        task.clarifications = ["Hos Syd koster fragten 100,25 kr.", "Medtag også garantien for hver leverandør."]
        task.requiresArtifact = true
        try store.save(task)
        var scopeCalls = 0
        let tool = AgentToolSpec("document_create", "Gem fil", changesData: true)
        let model: PhoneAgentLoop.Model = { prompt, rules in
            if rules == AgentCostEvidence.scopeRules {
                scopeCalls += 1
                XCTAssertTrue(prompt.contains("garantien"))
                return #"{"complete":false,"missing":["garantien for hver leverandør"]}"#
            }
            return #"{"tool":"document_create","input":{"title":"Tilbud","text":"Syd er billigst til 1 kr."}}"#
        }
        for _ in 0..<2 {
            let reopened = try AgentTaskStore(path: path)
            let result = try await PhoneAgentLoop(store: reopened).run(task.id, tools: [tool], model: model, execute: { _, _ in
                XCTFail("No incomplete or ungrounded document should be saved"); throw PhoneAgentError.missing
            }, useMemory: false)
            XCTAssertEqual(result.state, .paused)
            XCTAssertTrue(result.message.contains("821,75"))
            XCTAssertNil(result.deliveredDocumentID)
        }
        XCTAssertEqual(scopeCalls, 1)
    }
}
