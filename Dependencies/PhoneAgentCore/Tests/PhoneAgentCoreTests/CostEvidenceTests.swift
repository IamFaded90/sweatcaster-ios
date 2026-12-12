import XCTest
@testable import PhoneAgentCore

final class CostEvidenceTests: XCTestCase {
    func testDocumentedRatesAndDeliveryCorrectionKeepAllOtherCharges() throws {
        var task = AgentRecord(owner: UUID(), goal: "Sammenlign de to priser med levering", model: "test")
        let foreign = "Vare 1: 60 EUR\nVare 2: 40 EUR\nVarerabat: 10 %\nGebyr: 2 EUR\nFragt: 5 EUR\nKurs: 7,46 DKK pr. EUR\nI alt: 97 EUR"
        let danish = "Varepris: 730 DKK\nRabat: 20 DKK\nMiljøgebyr: 12 DKK\nFragt: 8 kr."
        for (name, body) in [("Syd", foreign), ("Nord", danish)] {
            let id = UUID()
            let call = AgentCall(tool: "workspace_read", input: id.uuidString)
            task.calls.append(call)
            task.receipts.append(.init(call: call, output: "Fil \(id) · \(name).txt\n" + body, verified: true))
        }
        let cost = try XCTUnwrap(AgentCostEvidence.comparison(in: task))
        let report = try XCTUnwrap(cost.summary)
        XCTAssertTrue(report.contains("723,62 DKK") && report.contains("7,46 DKK pr. EUR"))
        XCTAssertNil(cost.feedback(for: report))
        XCTAssertNotNil(cost.feedback(for: report.replacingOccurrences(of: "7,46", with: "8")))
        XCTAssertEqual(AgentCostEvidence.breakdown(in: task).first(where: \.lowest)?.name, "Syd")
        task.clarifications.append("Ret kun fragten for Syd til 50 kr.")
        let rows = AgentCostEvidence.breakdown(in: task)
        XCTAssertEqual(rows.first(where: \.lowest)?.name, "Nord")
        XCTAssertEqual(rows.first(where: { $0.name == "Syd" })?.amount, "736,32 DKK")
        XCTAssertEqual(rows.first(where: { $0.name == "Syd" })?.previous, "723,62 DKK")
    }

    func testRejectsUnprovenRatesTotalsAndAmbiguousRows() {
        for invalid in ["Vare: 18 EUR\nFragt: 5 EUR",
                        "Vare: 18 EUR\nKurs: 8 DKK pr. USD\nFragt: 5 EUR",
                        "Vare: 18 EUR\nKurs: 8 DKK pr. EUR\nFragt: 5 DKK",
                        "Vare: 18 DKK\nFragt: 4 DKK\nI alt: 21 DKK",
                        "Vare: 18 DKK\nFragt: 4 DKK\nRabat: 20 %",
                        "Vare: 18 DKK\nPris: 18 DKK\nFragt: 4 DKK",
                        "Vare: 18 DKK\nTilvalg: 4 DKK",
                        "Vare: 18 DKK\nFragt: 4 DKK\nFragt: 2 DKK"] {
            XCTAssertNil(AgentQuoteDetails.parse(invalid), invalid)
        }
        XCTAssertEqual(AgentQuoteDetails.parse("Vare: 1.080,95 DKK\nVarerabat: 10 %\nFragt: 0 DKK")?.net,
                       Decimal(string: "972.85"))
        XCTAssertNil(AgentQuoteDetails.parse("Vare: 8 kr.\nGebyr: 3 kr.")?.delivery)
    }

    func testFreightSentenceWithExplicitlyNoOtherCharges() {
        var task = AgentRecord(owner: UUID(), goal: "Hvilket tilbud er billigst leveret?", model: "test")
        for (name, body) in [("Aster", "Højttaler: 830 DKK inkl. moms. Leveringstillæg oplyses efter adresse. Ingen andre tillæg."),
                             ("Birk", "Højttaler: 900 DKK inkl. moms og levering. Ingen andre tillæg.")] {
            let id = UUID()
            let call = AgentCall(tool: "workspace_read", input: id.uuidString)
            task.calls.append(call)
            task.receipts.append(.init(call: call, output: "Fil \(id) · \(name).txt\n" + body, verified: true))
        }
        XCTAssertEqual(AgentCostEvidence.breakdown(in: task).count, 2)
        XCTAssertNotNil(AgentCostEvidence.comparison(in: task)?.question)
    }

    func testReplyToPendingCostHasPriorityOverInspectionButGrantsNothing() throws {
        var task = quotes()
        task.state = .needsHelp
        task.message = try XCTUnwrap(AgentCostEvidence.comparison(in: task)?.question)
        for text in ["Syd har nu oplyst en fragt på 50 DKK.", "25 kr.", "Portoen er 62,50 kroner"] {
            XCTAssertEqual(AgentContinuation.explicitCostUpdate(text, previous: task, hasSharedMaterial: false)?.relation, .revise)
        }
        for text in ["Er fragten hos Syd 20 kr.?", "Syd 10 kr. eller Nord 11 kr.", "Måske 10 DKK", "Syd 10 kr. og køb", "Nord 12 DKK", "Hej", "Syd 8 EUR", "50 kr. i rabat"] {
            XCTAssertNil(AgentContinuation.explicitCostUpdate(text, previous: task, hasSharedMaterial: false), text)
        }
        XCTAssertNil(AgentContinuation.explicitCostUpdate("25 kr.", previous: task, hasSharedMaterial: true))
        task.clarifications.append("25 kr.")
        XCTAssertEqual(AgentCostEvidence.breakdown(in: task).first(where: \.lowest)?.amount, "746,5 DKK")
        task.state = .completed
        XCTAssertNil(AgentContinuation.explicitCostUpdate("80 kr.", previous: task, hasSharedMaterial: false))
        XCTAssertEqual(AgentContinuation.explicitCostUpdate("Ret kun fragten for Syd til 85 kr.", previous: task, hasSharedMaterial: false)?.relation, .revise)
    }

    func testMissingRateStopsDeliveryAndCanResumeWithoutInventingEvidence() throws {
        var task = AgentRecord(owner: UUID(), goal: "Sammenlign priserne på tilbuddene i DKK", model: "test")
        for (name, body) in [("Syd", "Vare 1: 100 EUR\nFragt: 5 EUR"),
                             ("Nord", "Varepris: 800 DKK\nFragt: 0 DKK")] {
            let id = UUID()
            let call = AgentCall(tool: "workspace_read", input: id.uuidString)
            task.calls.append(call)
            task.receipts.append(.init(call: call, output: "Fil \(id) · \(name).txt\n" + body, verified: true))
        }
        task.message = try XCTUnwrap(AgentCostEvidence.missingRate(in: task))
        task.state = .needsHelp
        XCTAssertNil(AgentCostEvidence.comparison(in: task))
        XCTAssertNil(AgentContinuation.explicitCostUpdate("7,46 DKK pr. USD", previous: task, hasSharedMaterial: false))
        XCTAssertNil(AgentContinuation.explicitCostUpdate("7,46 DKK pr. EUR og køb", previous: task, hasSharedMaterial: false))
        let reply = "Brug 7,46 DKK pr. EUR"
        XCTAssertEqual(AgentContinuation.explicitCostUpdate(reply, previous: task, hasSharedMaterial: false)?.relation, .revise)
        task.clarifications.append(reply)
        XCTAssertNil(AgentCostEvidence.missingRate(in: task))
        let winner = try XCTUnwrap(AgentCostEvidence.breakdown(in: task).first(where: \.lowest))
        XCTAssertEqual(winner.amount, "783,3 DKK")
        XCTAssertTrue(winner.calculation.contains("din oplyste kurs"))
        XCTAssertFalse(winner.source.contains("7,46"))
    }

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

    func testInspectorSeparatesQuoteFromUserCorrectionAndNeverRanksIncompletePrices() throws {
        var task = quotes()
        let incomplete = AgentCostEvidence.breakdown(in: task)
        XCTAssertEqual(incomplete.count, 2)
        XCTAssertFalse(incomplete.contains(where: \.lowest))
        task.clarifications.append("Hos Syd koster fragten 100,25 kr.")
        XCTAssertEqual(AgentCostEvidence.breakdown(in: task).first(where: \.lowest)?.name, "Nord")
        task.clarifications.append("Ret fragten for Syd til 12 kr.")
        let result = try XCTUnwrap(AgentCostEvidence.breakdown(in: task).first(where: \.lowest))
        XCTAssertEqual(result.file, "Syd.txt")
        XCTAssertEqual(result.previous, "821,75 DKK")
        XCTAssertEqual(result.amount, "733,5 DKK")
        XCTAssertEqual(result.correction, task.clarifications.last)
        XCTAssertTrue(result.source.contains("Porto oplyses"))
        XCTAssertFalse(result.source.contains("12 kr."))
        task.deletedResults.insert(task.receipts[0].id)
        XCTAssertTrue(AgentCostEvidence.breakdown(in: task).isEmpty)
    }

    @MainActor func testEarlyFinishCannotInventPricesAndRequiresScopeCheckBeforeSaving() async throws {
        for allow in [true, false] {
            let store = try AgentTaskStore()
            var task = quotes()
            task.clarifications = ["Hos Syd koster fragten 100,25 kr."]
            task.requiresArtifact = true
            let expected = try XCTUnwrap(AgentCostEvidence.comparison(in: task)?.summary)
            try store.save(task)
            var scopeCalls = 0
            let result = try await PhoneAgentLoop(store: store).run(task.id, tools: [
                .init("document_create", "Gem", changesData: true)
            ], model: { _, rules in
                if rules == AgentCostEvidence.scopeRules {
                    scopeCalls += 1
                    return allow ? #"{"complete":true,"missing":[]}"# : #"{"complete":false,"missing":["vilkår"]}"#
                }
                return #"{"finish":"Syd er billigst til 1 kr.","evidence":[]}"#
            }, execute: { call, _ in
                XCTAssertTrue(allow)
                XCTAssertEqual(try AgentDocumentInput.decode(call.input).text, expected)
                return .init(call: call, output: "Gemt og genlæst", verified: true, changesData: true)
            }, limit: 6)
            XCTAssertEqual(scopeCalls, 1)
            XCTAssertEqual(result.receipts.filter(\.changesData).count, allow ? 1 : 0)
            XCTAssertEqual(result.state == .completed, allow)
            if allow { XCTAssertTrue(result.answer.contains(expected)) }
        }
    }

    @MainActor func testDanishPriceFileCannotReplaceRequestedFormatEvenOnBadScopeVerdict() async throws {
        for extra in ["Skriv på engelsk.", "Lav et regneark.", "Medtag garantien.", "Kun tilbud under 850 kr."] {
            var task = quotes()
            task.clarifications = ["Hos Syd koster fragten 100,25 kr.", extra]
            let complete = try await AgentCostEvidence.coversRequest(task, report: "Beløb i DKK", model: { _, _ in
                #"{"complete":true,"missing":[]}"#
            })
            XCTAssertFalse(complete, extra)
        }
    }

    func testVerifiedFileTotalsAreRecomputedEvenWithoutExplicitCalculator() throws {
        var task = quotes()
        task.clarifications = ["Hos Syd koster fragten 100,25 kr."]
        task.answer = try XCTUnwrap(AgentCostEvidence.comparison(in: task)?.summary)
        task.state = .completed
        XCTAssertTrue(task.answer.contains("pris: Nord."))
        for request in ["Ret kun fragten hos Syd til 12 kr.", "Nu er portoen hos Syd 12 kr."] {
            let updated = try AgentContinuation.revised(task, owner: task.owner, message: request, edit: .shorten)
            XCTAssertNil(updated.editKind)
            XCTAssertEqual(task.id, updated.id)
            let summary = try XCTUnwrap(AgentCostEvidence.comparison(in: updated)?.summary)
            XCTAssertTrue(summary.contains("pris: Syd."))
            XCTAssertTrue(summary.contains("733,5"))
        }
        let wording = try AgentContinuation.revised(task, owner: task.owner, message: "Gør teksten kortere", edit: .shorten)
        XCTAssertEqual(wording.editKind, .shorten)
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
