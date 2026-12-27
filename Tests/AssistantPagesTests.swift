import Foundation
import XCTest
import PhoneAgentCore
#if !SWIFT_PACKAGE
@testable import SweatCaster
#endif

@MainActor
final class AssistantPagesTests: XCTestCase {
    func testParcelFollowRequiresLiveStatusForThisTaskAndAccount() throws {
        var task = AgentRecord(owner: UUID(), goal: "Følg min pakke.", model: "fixture")
        let other = AgentRecord(owner: UUID(), goal: task.goal, model: "fixture")
        let call = AgentCall(tool: "parcel_status", input: "{}")
        task.calls.append(call)
        task.receipts.append(AgentReceipt(call: call, output: #"{"accountID":"shop","trackingID":"123"}"#,
                                          verified: true))
        var fields = ["receiptID": call.id.uuidString, "accountID": "shop", "trackingID": "123"]
        XCTAssertNoThrow(try PhoneAgentTools.parcelReceipt(fields, task: task))
        XCTAssertThrowsError(try PhoneAgentTools.parcelReceipt(fields, task: other))
        task.revisionReceiptStart = task.receipts.count
        XCTAssertThrowsError(try PhoneAgentTools.parcelReceipt(fields, task: task))
        task.revisionReceiptStart = nil
        fields["accountID"] = "work"
        XCTAssertThrowsError(try PhoneAgentTools.parcelReceipt(fields, task: task))
        fields["accountID"] = "shop"
        task.deletedResults.insert(call.id)
        XCTAssertThrowsError(try PhoneAgentTools.parcelReceipt(fields, task: task))
        task.deletedResults.remove(call.id)
        task.receipts = [AgentReceipt(call: call, output: "{}", verified: true)]
        XCTAssertThrowsError(try PhoneAgentTools.parcelReceipt(["receiptID": call.id.uuidString], task: task))
    }

    func testLocalClockSkipsWeekendsAndDoesNotRunTwiceOnClockChange() throws {
        let dates = ISO8601DateFormatter()
        func date(_ string: String) throws -> Date { try XCTUnwrap(dates.date(from: string)) }
        let weekdays = AssistantPage.Schedule.Clock(hour: 9, minute: 0, weekdaysOnly: true, timeZoneID: "Europe/Copenhagen")
        XCTAssertEqual(weekdays.next(after: try date("2026-03-27T14:00:00Z")), try date("2026-03-30T07:00:00Z"))
        let daily = AssistantPage.Schedule.Clock(hour: 2, minute: 30, weekdaysOnly: false, timeZoneID: "Europe/Copenhagen")
        XCTAssertEqual(daily.next(after: try date("2026-03-28T07:00:00Z")), try date("2026-03-30T00:30:00Z"))
        XCTAssertEqual(daily.next(after: try date("2026-10-25T00:35:00Z")), try date("2026-10-26T01:30:00Z"))
    }

    func testPoloOfferUsesOneExactListingAndNeverGeneralDealerTerms() async throws {
        typealias Page = AssistantPage
        let file = testFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let owner = UUID(), other = UUID(), now = Date(timeIntervalSince1970: 1_800_000_000)
        let store = AssistantPageStore(file: file)
        func content(_ price: String = "67.450,50 kr.", duplicate: Bool = false) -> Page.Content {
            let first = ["Kia Rio", price, "Aalborg", "Forhandleren omtaler indbytning · Polo ubekræftet", "https://example.com/kia?a=1"]
            let second = ["Kia Rio", price, "Aalborg", "Ikke bekræftet", "https://example.com/kia?a=2"]
            return .init(summary: "To biler", tables: [.init(title: "Mine biler",
                columns: ["Bil", "Pris", "Sted", "Indbytning", "Kilde"], rows: [first, duplicate ? first : second])])
        }
        let created = try await store.create(id: Page.mineBilfundID, owner: owner, title: "Fund", content: content(), now: now)
        _ = try await store.create(id: created.id, owner: other, title: "Fund", content: content(), now: now)
        XCTAssertTrue(Page.CarListing.entries(in: content(duplicate: true)).isEmpty)
        XCTAssertTrue(Page.CarListing.entries(in: content("ca. 67.000–68.000")).isEmpty)
        let car = try XCTUnwrap(created.carListings.first)
        XCTAssertNil(created.activeOffer(for: car))
        XCTAssertEqual(created.carCheck?.state(for: car, now: now), .new)
        let offer = Page.PoloOffer(listing: car, reference: "Fiktiv mail 42", offeredAt: now,
                                  amountOere: 2_500_025, extraFeeOere: nil)
        XCTAssertEqual(offer.differenceOere, 4_245_025)
        XCTAssertNil(offer.totalOere)
        let saved = try await store.setPoloOffer(owner: owner, expectedVersion: 1, expectedInstanceID: created.instanceID,
                                                 previous: nil, offer: offer, now: now)
        XCTAssertEqual(saved.version, created.version)
        XCTAssertEqual(saved.activeOffer(for: car), offer)
        XCTAssertNil(saved.activeOffer(for: saved.carListings[1]))
        XCTAssertEqual(saved.content, created.content)
        let otherPage = try await store.get(id: created.id, owner: other)
        XCTAssertNil(otherPage.poloOffers)
        let reopened = AssistantPageStore(file: file)
        let loaded = try await reopened.get(id: created.id, owner: owner)
        XCTAssertEqual(loaded.activeOffer(for: car), offer)
        let revised = Page.PoloOffer(listing: car, reference: "Fiktivt tillæg", offeredAt: now,
                                    amountOere: 2_500_025, extraFeeOere: 99_500)
        let edited = try await reopened.setPoloOffer(owner: owner, expectedVersion: 1, expectedInstanceID: created.instanceID,
                                                     previous: offer, offer: revised, now: now)
        XCTAssertEqual(edited.activeOffer(for: car)?.totalOere, 4_344_525)
        do {
            _ = try await reopened.setPoloOffer(owner: owner, expectedVersion: 1, expectedInstanceID: created.instanceID,
                                                previous: offer, offer: nil)
            XCTFail("An old sheet cannot remove a revised offer")
        } catch AssistantPageStore.Failure.stale {}
        let checked = try await reopened.update(id: created.id, owner: owner, expectedVersion: 1,
                                                content: content("67450,50"), now: now.addingTimeInterval(60))
        XCTAssertEqual(checked.carCheck?.state(for: car, now: now.addingTimeInterval(180)), .checkedAgain)
        XCTAssertEqual(checked.carCheck?.state(for: car, now: now.addingTimeInterval(8 * 86_400)), .old)
        XCTAssertEqual(checked.activeOffer(for: car), revised)
        let changed = try await reopened.update(id: created.id, owner: owner, expectedVersion: 2,
                                                content: content("69.000 kr."), now: now.addingTimeInterval(120))
        XCTAssertNil(changed.activeOffer(for: changed.carListings[0]))
        let returned = try await reopened.update(id: created.id, owner: owner, expectedVersion: 3,
                                                 content: content(), now: now.addingTimeInterval(180))
        XCTAssertNil(returned.activeOffer(for: car))
        let old = try XCTUnwrap(returned.poloOffers?.first)
        XCTAssertTrue(old.requiresReconfirmation)
        let deleted = try await reopened.setPoloOffer(owner: owner, expectedVersion: 4, expectedInstanceID: created.instanceID,
                                                      previous: old, offer: nil)
        XCTAssertNil(deleted.poloOffers)
        XCTAssertEqual(deleted.content, returned.content)
    }

    func testPoloOfferRejectsWrongPageInvalidInputsAndFutureDateWithoutRefreshing() async throws {
        typealias Page = AssistantPage
        let file = testFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let owner = UUID(), other = UUID(), now = Date(timeIntervalSince1970: 1_800_000_000)
        let store = AssistantPageStore(file: file)
        let row = ["Testbil", "DKK 65000", "Aalborg", "Ikke bekræftet", "https://example.com/1"]
        let content = Page.Content(summary: "Test", tables: [.init(title: "Biler",
            columns: ["Bil", "Pris", "Sted", "Indbytning", "Kilde"], rows: [row])])
        let page = try await store.create(id: Page.mineBilfundID, owner: owner, title: "Fund", content: content,
                                          refreshPrompt: "Opdatér priser", now: now)
        let car = try XCTUnwrap(page.carListings.first)
        let wrong = Page.CarListing(source: car.source, title: "En anden bil", priceOere: car.priceOere)
        let offers = [
            Page.PoloOffer(listing: car, reference: "x", offeredAt: now.addingTimeInterval(10), amountOere: 1, extraFeeOere: 0),
            .init(listing: car, reference: " ", offeredAt: now, amountOere: 1, extraFeeOere: 0),
            .init(listing: car, reference: "x", offeredAt: now, amountOere: 1, extraFeeOere: -1),
            .init(listing: wrong, reference: "x", offeredAt: now, amountOere: 1, extraFeeOere: 0)
        ]
        for offer in offers {
            do {
                _ = try await store.setPoloOffer(owner: owner, expectedVersion: 1, expectedInstanceID: page.instanceID,
                                                 previous: nil, offer: offer, now: now)
                XCTFail("Missing, invalid or mismatched offer")
            } catch AssistantPageStore.Failure.invalid {}
        }
        let offer = Page.PoloOffer(listing: car, reference: "Fiktiv forhandler", offeredAt: now, amountOere: 1_000_000, extraFeeOere: 0)
        do {
            _ = try await store.setPoloOffer(owner: other, expectedVersion: 1, expectedInstanceID: page.instanceID,
                                             previous: nil, offer: offer, now: now)
            XCTFail("Owner mismatch")
        } catch AssistantPageStore.Failure.missing {}
        let unchanged = try await store.get(id: page.id, owner: owner)
        XCTAssertEqual(unchanged, page)
        XCTAssertEqual(offer.totalOere, 5_500_000)
        let annotated = try await store.setPoloOffer(owner: owner, expectedVersion: 1, expectedInstanceID: page.instanceID,
                                                     previous: nil, offer: offer, now: now)
        let started = try await store.claim(id: page.id, owner: owner, scheduled: false, now: now.addingTimeInterval(60))
        let claim = try XCTUnwrap(started)
        let failed = try await store.finish(claim, content: nil, message: "Ingen forbindelse", now: now.addingTimeInterval(80))
        XCTAssertEqual(failed.version, annotated.version)
        XCTAssertEqual(failed.carCheck, annotated.carCheck)
        XCTAssertEqual(failed.activeOffer(for: car), offer)
        _ = try await store.setSchedule(id: page.id, owner: owner, expectedVersion: 1,
                                        schedule: .init(intervalMinutes: 60, updatePrompt: "Opdatér priser"),
                                        now: now.addingTimeInterval(90))
        let scheduled = try await store.get(id: page.id, owner: owner)
        XCTAssertEqual(scheduled.carCheck, annotated.carCheck)
        do {
            _ = try await store.setPoloOffer(owner: owner, expectedVersion: 1, expectedInstanceID: page.instanceID,
                                             previous: offer, offer: nil)
            XCTFail("Stale page version")
        } catch AssistantPageStore.Failure.stale {}
    }

    func testTableSortKeepsFilteredIndicesAndUnknownPricesLast() {
        let table = AssistantPage.Table(title: "Fund", columns: ["Bil", "Pris"], rows: [
            ["D", "9.000 kr."], ["A", "ukendt"], ["B", "64.500,00 kr."], ["C", "DKK 12000"]])
        let order = AssistantPage.Table.Sort(column: 1, heading: "Pris")
        XCTAssertEqual(table.ordered([0, 1, 2, 3], by: order), [0, 3, 2, 1])
        XCTAssertEqual(table.ordered([0, 1, 2], by: .init(column: 1, heading: "Pris", descending: true)), [2, 0, 1])
        XCTAssertEqual(table.ordered([0, 1, 2], by: .init(column: 0, heading: "Bil")), [1, 2, 0])
        XCTAssertEqual(table.ordered([0, 1, 2], by: nil), [0, 1, 2])
        XCTAssertEqual(table.ordered([0, 1, 2], by: .init(column: 0, heading: "Tidligere kolonne")), [0, 1, 2])
    }

    func testContentComparisonUsesLinksAndNeverTreatsFailedRunsAsData() async throws {
        let file = testFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let owner = UUID(), other = UUID()
        let store = AssistantPageStore(file: file)
        func cars(_ rows: [[String]], price: String) -> AssistantPage.Content {
            .init(summary: "Prøve", kpis: [.init(label: "Laveste pris", value: price)],
                  tables: [.init(title: "Fund", columns: ["Bil", "Pris", "Kilde"], rows: rows)])
        }
        let old = cars([["A", "63.000 kr.", "https://example.com/a"],
                        ["B", "64.000 kr.", "https://example.com/b"],
                        ["C", "65.000 kr.", "https://example.com/c"]], price: "63.000 kr.")
        let new = cars([["C", "65000", "https://example.com/c"],
                        ["A", "62.500 kr.", "https://example.com/a"],
                        ["D", "69.000 kr.", "https://example.com/d"]], price: "62.500 kr.")
        let page = try await store.create(id: "bilfund", owner: owner, title: "Fund", content: old, refreshPrompt: "Opdatér priser")
        _ = try await store.create(id: "bilfund", owner: other, title: "Fund", content: old)
        let value = try await store.update(id: page.id, owner: owner, expectedVersion: 1, content: new)
        let diff = try XCTUnwrap(value.comparison)
        XCTAssertEqual(diff.beforeVersion, 1)
        XCTAssertEqual(diff.afterVersion, 2)
        XCTAssertEqual(diff.metrics.first?.before, "63.000 kr.")
        XCTAssertEqual(diff.metrics.first?.after, "62.500 kr.")
        XCTAssertEqual(diff.rows.map(\.kind), [.changed, .absent, .added])
        XCTAssertEqual(diff.rows.first?.changes, diff.metrics.map {
            AssistantPage.Comparison.Value(label: "Pris", before: $0.before, after: $0.after)
        })
        XCTAssertFalse(diff.partial)
        let plan = try await store.setSchedule(id: page.id, owner: owner, expectedVersion: 2,
                                               schedule: .init(intervalMinutes: 45, updatePrompt: "Opdatér priser"))
        XCTAssertEqual(plan.comparison, diff)
        let pending = try await store.claim(id: page.id, owner: owner, scheduled: false)
        let claim = try XCTUnwrap(pending)
        let failed = try await store.finish(claim, content: nil, message: "Ingen forbindelse")
        XCTAssertEqual(failed.comparison, diff)
        let reopened = AssistantPageStore(file: file)
        let retained = try await reopened.get(id: page.id, owner: owner)
        let separate = try await reopened.get(id: page.id, owner: other)
        XCTAssertEqual(retained.comparison, diff)
        XCTAssertNil(separate.comparison)
        do {
            try await reopened.clearComparison(id: page.id, owner: owner, expectedVersion: retained.version,
                                               expectedInstanceID: separate.instanceID)
            XCTFail("Another instance cannot clear the comparison")
        } catch AssistantPageStore.Failure.stale {}
        let cleared = try await reopened.clearComparison(id: page.id, owner: owner, expectedVersion: retained.version,
                                                         expectedInstanceID: retained.instanceID)
        XCTAssertNil(cleared.comparison)
        XCTAssertEqual(cleared.history, retained.history)
        XCTAssertEqual(cleared.content, retained.content)
        XCTAssertEqual(cleared.version, retained.version)
        try await reopened.delete(id: page.id, owner: owner, expectedVersion: retained.version)
        let fresh = try await reopened.create(id: "bilfund", owner: owner, title: "Fund", content: old)
        XCTAssertNil(fresh.comparison)
    }

    func testComparisonSkipsAmbiguousSourcesAndLimitsStoredDetails() {
        func sample(_ rows: [[String]]) -> AssistantPage.Content {
            .init(summary: "Test", tables: [.init(title: "Links", columns: ["Titel", "Link"], rows: rows)])
        }
        let row = ["Aktuel", "https://example.com/a"]
        let diff = AssistantPage.Comparison.compare(sample([row]), sample([row, row, ["Hemmelig", ""]]), version: 3)
        XCTAssertTrue(diff.partial)
        XCTAssertTrue(diff.rows.isEmpty)
        let many = (1...80).map { ["Bil \($0)", "https://example.com/\($0)"] }
        let limited = AssistantPage.Comparison.compare(sample([]), sample(many), version: 1)
        XCTAssertTrue(limited.partial)
        XCTAssertEqual(limited.rows.count, 40)
    }

    private func testFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("pages.json")
    }

    func testVerifiedPageActionStaysBoundToTaskOwnerAndInstanceAcrossReopen() async throws {
        let file = testFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let pages = AssistantPageStore(file: file)
        let recipe = AgentSkillLibrary.Recipe.filePage
        let goal = recipe.introduction + "\nUgens forbrug"
        var task = AgentRecord(owner: UUID(), goal: goal, model: "fixture", context: "I alt 349 kr.")
        task.requiresArtifact = AgentIntent.needsSavedArtifact(goal)
        XCTAssertTrue(task.requiresArtifact == true && AgentIntent.requestsPage(goal))
        let write = AgentCall(tool: "create_page", input: #"{"id":"uge","title":"Ugens forbrug","content":{"summary":"I alt 349 kr."}}"#)
        let list = AgentCall(tool: "list_pages", input: "")
        let read = AgentCall(tool: "source_read", input: "0")
        task.calls = [list, read]
        task.receipts = [try await AssistantPageTools.execute(list, task: task, pageStore: pages)]
        XCTAssertThrowsError(try AssistantPageTools.validate(write, task: task))
        task.receipts.append(.init(call: read, output: task.context, verified: true))
        let saved = try await AssistantPageTools.execute(write, task: task, pageStore: pages)
        task.receipts.append(saved)
        XCTAssertNil(AssistantPageTools.result(in: task, owner: task.owner))
        task.calls.append(write)
        let store = try AgentTaskStore(path: file.deletingLastPathComponent().appendingPathComponent("journal.sqlite").path)
        try store.save(task)
        let reloaded = try store.load(task.id, owner: task.owner)
        let link = try XCTUnwrap(AssistantPageTools.result(in: reloaded, owner: task.owner))
        XCTAssertNil(AssistantPageTools.result(in: reloaded, owner: UUID()))
        let current = try await pages.get(id: link.id, owner: task.owner)
        XCTAssertTrue(link.matches(current))
        let updated = try await pages.update(id: current.id, owner: task.owner, expectedVersion: current.version,
                                             content: .init(summary: "Ret beløb"))
        XCTAssertTrue(link.matches(updated))
        task.revisionReceiptStart = task.receipts.count
        XCTAssertNil(AssistantPageTools.result(in: task, owner: task.owner))
        task.revisionReceiptStart = nil
        task.deletedResults.insert(write.id)
        XCTAssertNil(AssistantPageTools.result(in: task, owner: task.owner))
        try await pages.delete(id: current.id, owner: task.owner, expectedVersion: updated.version)
        let replacement = try await pages.create(id: current.id, owner: task.owner, title: current.title, content: current.content)
        XCTAssertFalse(link.matches(replacement))
        do {
            _ = try await pages.claim(id: link.id, owner: link.owner, scheduled: false, expectedInstanceID: link.instanceID)
            XCTFail("An old result must not trigger a refresh on a replacement")
        } catch AssistantPageStore.Failure.stale {}
        let favorite = AssistantPage.Favorite(url: try XCTUnwrap(URL(string: "https://example.com/foer")), title: "Test")
        do {
            _ = try await pages.setFavorite(id: link.id, owner: link.owner, favorite: favorite, selected: true, expectedInstanceID: link.instanceID)
            XCTFail("An old result must not add favorites to a replacement")
        } catch AssistantPageStore.Failure.stale {}
    }

    func testCollectrPageViaLocalApprovalAndReopen() async throws {
        let file = testFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let pages = AssistantPageStore(file: file)
        let goal = "Lav et 4-bit bibliotek af min Collectr-fil"
        XCTAssertTrue(AgentIntent.requestsPage(goal))
        var task = AgentRecord(owner: UUID(), goal: goal, model: "fixture", context: "")
        task.requiresArtifact = AgentIntent.needsSavedArtifact(goal)
        let path = file.deletingLastPathComponent().appendingPathComponent("journal.sqlite").path
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let store = try AgentTaskStore(path: path)
        try store.save(task)
        let tools = AssistantPageTools.specs.filter { $0.name != "set_page_schedule" }
        let taskID = task.id
        var calls: [String] = []
        let execute: PhoneAgentLoop.Execute = { request, record in
            try await PhoneAgentMCP.call(request, task: record, specs: tools) { call, current in
                calls.append(call.tool)
                return try await AssistantPageTools.execute(call, task: current, pageStore: pages)
            }
        }
        let model: PhoneAgentLoop.Model = { _, _ in
            switch calls.count {
            case 0: return #"{"tool":"list_pages","input":""}"#
            case 1: return #"{"tool":"create_page","input":{"id":"samling","title":"Kortbibliotek","content":{"summary":"Vælg din CSV","collection":{"style":"pixel","scope":"all"}}}}"#
            default:
                let receipt = try XCTUnwrap(store.load(taskID).receipts.last)
                return "{\"finish\":\"Åbn Kortbibliotek\",\"evidence\":[\"\(receipt.id)\"]}"
            }
        }
        let waiting = try await PhoneAgentLoop(store: store).run(task.id, tools: tools, model: model,
            execute: execute, validate: AssistantPageTools.validate, useMemory: false)
        XCTAssertEqual(waiting.state, .awaitingApproval)
        XCTAssertEqual(calls, ["list_pages"])
        let before = try await pages.list(owner: task.owner)
        XCTAssertTrue(before.isEmpty)
        let reopened = try AgentTaskStore(path: path)
        let next = PhoneAgentLoop(store: reopened)
        try next.approve(task.id, callID: XCTUnwrap(waiting.pending).id)
        let result = try await next.run(task.id, tools: tools, model: model, execute: execute,
            validate: AssistantPageTools.validate, useMemory: false)
        XCTAssertEqual(result.state, .completed)
        XCTAssertEqual(calls, ["list_pages", "create_page"])
        let link = try XCTUnwrap(AssistantPageTools.result(in: result, owner: task.owner))
        let page = try await pages.get(id: link.id, owner: task.owner)
        XCTAssertTrue(link.matches(page))
        XCTAssertEqual(page.content.collection?.style, .pixel)
        XCTAssertTrue(result.receipts.contains { $0.tool == "create_page" && $0.verified })
        let sample = Data(#"""
        Category,Product Name,Set,Quantity,Watchlist,Market Price,Extra
        Pokémon,"Test, A",Nord,2,false,,ukendt
        Pokémon,Test B,Syd,1,false,10,anden
        Pokémon,Ønske,Nord,1,true,44,anden
        """#.utf8)
        let parsed = try PageCSV(sample, pokemon: true)
        XCTAssertEqual(parsed.total, 3)
        XCTAssertEqual(parsed.skipped, 1)
        XCTAssertEqual(parsed.entries.first?.price, "")
        XCTAssertEqual(parsed.entries.first?.fields.last, "ukendt")
        let reopenedPage = try await AssistantPageStore(file: file).get(id: link.id, owner: task.owner)
        XCTAssertEqual(page.instanceID, reopenedPage.instanceID)
        XCTAssertNil(page.schedule)
        XCTAssertTrue(try reopened.events(taskID).contains { $0.type == "STATE_SNAPSHOT" && $0.snapshot?.state == .completed })
    }

    func testMethodUsesMCPAndLedgerAcrossApprovalReopen() async throws {
        let file = testFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let pages = AssistantPageStore(file: file)
        let recipe = AgentSkillLibrary.Recipe.filePage
        let goal = recipe.introduction + "\nSe bilaget"
        var task = AgentRecord(owner: UUID(), goal: goal, model: "fixture", context: "Bilag til test. Beløb 379 kr.")
        task.requiresArtifact = AgentIntent.needsSavedArtifact(goal)
        let path = file.deletingLastPathComponent().appendingPathComponent("journal.sqlite").path
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let store = try AgentTaskStore(path: path)
        try store.save(task)
        let tools = (AssistantPageTools.specs + [AgentSourceAccess.sourceSpec]).filter { recipe.permittedTools.contains($0.name) }
        let taskID = task.id
        var calls: [String] = []
        let execute: PhoneAgentLoop.Execute = { request, record in
            try await PhoneAgentMCP.call(request, task: record, specs: tools) { call, current in
                calls.append(call.tool)
                if call.tool == "source_read" {
                    let result = try AgentSourceAccess.attachment(current.context, input: call.input)
                    return .init(call: call, output: result, verified: true)
                }
                return try await AssistantPageTools.execute(call, task: current, pageStore: pages)
            }
        }
        let model: PhoneAgentLoop.Model = { _, _ in
            switch calls.count {
            case 0: return #"{"tool":"source_read","input":"0"}"#
            case 1: return #"{"tool":"list_pages","input":""}"#
            case 2: return #"{"tool":"create_page","input":{"id":"uge","title":"Ugens bilag","content":{"summary":"Beløb 379 kr."}}}"#
            default:
                let receipt = try XCTUnwrap(store.load(taskID).receipts.last)
                return "{\"finish\":\"Åbn Ugens bilag\",\"evidence\":[\"\(receipt.id)\"]}"
            }
        }
        let waiting = try await PhoneAgentLoop(store: store).run(task.id, tools: tools, model: model,
            execute: execute, validate: AssistantPageTools.validate, useMemory: false, requiredReads: recipe.requiredReads)
        XCTAssertEqual(waiting.state, .awaitingApproval)
        XCTAssertEqual(calls, ["source_read", "list_pages"])
        let before = try await pages.list(owner: task.owner)
        XCTAssertTrue(before.isEmpty)
        let reopened = try AgentTaskStore(path: path)
        let next = PhoneAgentLoop(store: reopened)
        try next.approve(task.id, callID: XCTUnwrap(waiting.pending).id)
        let result = try await next.run(task.id, tools: tools, model: model, execute: execute,
            validate: AssistantPageTools.validate, useMemory: false, requiredReads: recipe.requiredReads)
        XCTAssertEqual(result.state, .completed)
        XCTAssertEqual(calls, ["source_read", "list_pages", "create_page"])
        let link = try XCTUnwrap(AssistantPageTools.result(in: result, owner: task.owner))
        let page = try await pages.get(id: link.id, owner: task.owner)
        XCTAssertTrue(link.matches(page))
        XCTAssertEqual(page.content.summary, "Beløb 379 kr.")
        XCTAssertNil(page.schedule)
        XCTAssertTrue(try reopened.events(taskID).contains { $0.type == "STATE_SNAPSHOT" && $0.snapshot?.state == .completed })
    }

    func testPublicPageMethodNeedsReadSourceAndNoImplicitRefreshInstruction() throws {
        let recipe = AgentSkillLibrary.Recipe.publicPage
        var task = AgentRecord(owner: UUID(), goal: recipe.introduction + "\nSe https://example.com/foer og https://example.com/efter", model: "fixture")
        task.receipts = [
            .init(call: .init(tool: "list_pages", input: ""), output: "[]", verified: true),
            .init(call: .init(tool: "web_read", input: "https://example.com/foer"),
                  output: #"{"url":"https://example.com/foer","text":"Beløb 379 kr."}"#, verified: true)
        ]
        func write(_ source: String, extra: String = "") -> AgentCall {
            .init(tool: "create_page", input: """
                {"id":"uge","title":"Resultat","content":{"summary":"Pris 379 kr. \(source)"}\(extra)}
                """)
        }
        XCTAssertThrowsError(try AssistantPageTools.validate(write(""), task: task))
        XCTAssertThrowsError(try AssistantPageTools.validate(write("https://example.com/efter"), task: task))
        XCTAssertThrowsError(try AssistantPageTools.validate(write("https://example.com/foer", extra: #","refresh_prompt":"Søg igen""#), task: task))
        XCTAssertNoThrow(try AssistantPageTools.validate(write("https://example.com/foer"), task: task))
    }

    func testRealMCPPageLifecyclePreservesOwnersAndVersions() async throws {
        let file = testFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = AssistantPageStore(file: file)
        var task = AgentRecord(owner: UUID(), goal: "Opret en Page til 2 tilbud. Ret den til 3 og giv den en opdateringsplan.", model: "fixture")
        let outsider = AgentRecord(owner: UUID(), goal: "Læs mine Pages.", model: "fixture")
        func invoke(_ call: AgentCall, for record: AgentRecord) async throws -> AgentReceipt {
            try await PhoneAgentMCP.call(call, task: record, specs: AssistantPageTools.specs) { actual, context in
                try await AssistantPageTools.execute(actual, task: context, pageStore: store)
            }
        }

        let create = AgentCall(tool: "create_page", input: """
            {"id":"tilbud","title":"Mine tilbud","content":{"summary":"To tilbud","kpis":[{"label":"Antal","value":"2"}]}}
            """)
        let created = try await invoke(create, for: task)
        XCTAssertEqual(created.id, create.id)
        XCTAssertTrue(created.verified)
        XCTAssertTrue(created.changesData)
        let first = try await store.get(id: "tilbud", owner: task.owner)
        XCTAssertEqual(first.version, 1)
        let replayed = try await invoke(create, for: task)
        XCTAssertEqual(replayed, created)

        let read = AgentCall(tool: "get_page", input: "tilbud")
        let outsiderList = try await invoke(.init(tool: "list_pages", input: ""), for: outsider)
        XCTAssertEqual(outsiderList.output, "[]")
        do {
            _ = try await invoke(read, for: outsider)
            XCTFail("A different owner read this Page")
        } catch {
            XCTAssertEqual(error.localizedDescription, AssistantPageStore.Failure.missing.localizedDescription)
        }
        var cloud = task
        cloud.cloudProvider = "fixture-cloud"
        do {
            _ = try await invoke(read, for: cloud)
            XCTFail("A cloud context read a local Page")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("lokal model"))
        }

        let update = AgentCall(tool: "update_page", input: """
            {"id":"tilbud","expected_version":1,"content":{"summary":"Tre tilbud","kpis":[{"label":"Antal","value":"3"}]}}
            """)
        do {
            _ = try await invoke(update, for: task)
            XCTFail("An update without its current read receipt succeeded")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("get_page"))
        }
        let current = try await invoke(read, for: task)
        XCTAssertTrue(current.verified)
        XCTAssertFalse(current.changesData)
        XCTAssertEqual(current.output, try AssistantPageTools.pageState(first))
        task.receipts.append(current)
        let revised = try await invoke(update, for: task)
        XCTAssertTrue(revised.verified)
        XCTAssertTrue(revised.changesData)

        let staleSchedule = AgentCall(tool: "set_page_schedule", input: """
            {"id":"tilbud","expected_version":1,"enabled":true,"interval_minutes":60,"update_prompt":"Kontrollér de offentlige tilbud."}
            """)
        do {
            _ = try await invoke(staleSchedule, for: task)
            XCTFail("A stale version scheduled this Page")
        } catch {
            XCTAssertEqual(error.localizedDescription, AssistantPageStore.Failure.stale.localizedDescription)
        }
        let newRead = try await invoke(.init(tool: "get_page", input: "tilbud"), for: task)
        task.receipts.append(newRead)
        let schedule = AgentCall(tool: "set_page_schedule", input: """
            {"id":"tilbud","expected_version":2,"enabled":true,"interval_minutes":60,"update_prompt":"Kontrollér de offentlige tilbud."}
            """)
        let scheduled = try await invoke(schedule, for: task)
        XCTAssertEqual(scheduled.id, schedule.id)
        XCTAssertTrue(scheduled.verified)
        XCTAssertTrue(scheduled.changesData)
        let persisted = try await AssistantPageStore(file: file).get(id: "tilbud", owner: task.owner)
        XCTAssertEqual(persisted.version, 3)
        XCTAssertEqual(persisted.history.map(\.version), [1, 2])
        XCTAssertEqual(persisted.content.kpis.first?.value, "3")
        XCTAssertEqual(persisted.schedule?.intervalMinutes, 60)
        XCTAssertEqual(persisted.schedule?.enabled, true)
    }


    func testOwnedVersionHistoryReopenAndDeleteDoesNotReplayCreate() async throws {
        let file = testFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let owner = UUID(), other = UUID(), createID = UUID(), updateID = UUID()
        let store = AssistantPageStore(file: file)
        let page = try await store.create(id: "weekly", owner: owner, title: "Ugeside",
            content: .init(summary: "Første indhold", kpis: [.init(label: "Opslag", value: "1")]), operationID: createID)
        _ = try await store.create(id: "weekly", owner: other, title: "Ugeside", content: .init(summary: "Anden AI"))
        do {
            _ = try await store.create(id: "another-slug", owner: owner, title: "Ugeside", content: page.content)
            XCTFail("The same owner cannot create another page with that title")
        } catch AssistantPageStore.Failure.duplicate {}
        let favorite = AssistantPage.Favorite(url: try XCTUnwrap(URL(string: "https://example.com/fund")), title: "Fund")
        _ = try await store.setFavorite(id: page.id, owner: owner, favorite: favorite, selected: true)
        let draft = AssistantPage.Content(summary: "Anden version")
        let updated = try await store.update(id: page.id, owner: owner, expectedVersion: page.version, content: draft, operationID: updateID)
        XCTAssertEqual(updated.version, 2)
        XCTAssertEqual(updated.history, [page.snapshot])
        XCTAssertEqual(updated.favorites, [favorite])
        let recovered = AssistantPageStore(file: file)
        let replayed = try await recovered.update(id: page.id, owner: owner, expectedVersion: page.version, content: draft, operationID: updateID)
        XCTAssertEqual(replayed, updated)
        let otherPage = try await recovered.get(id: page.id, owner: other)
        XCTAssertEqual(otherPage.content.summary, "Anden AI")
        XCTAssertTrue(otherPage.history.isEmpty)
        try await recovered.delete(id: page.id, owner: owner, expectedVersion: 2)
        do {
            _ = try await recovered.create(id: "weekly", owner: owner, title: "Ugeside", content: page.content, operationID: createID)
            XCTFail("A replay cannot restore a deliberately deleted page")
        } catch AssistantPageStore.Failure.missing {}
        let owned = try await recovered.list(owner: owner)
        XCTAssertTrue(owned.isEmpty)
        let remaining = try await recovered.list(owner: other)
        XCTAssertEqual(remaining, [otherPage])
    }

    func testScheduleClaimsOnceAndFailedUpdateRetainsLastGoodVersion() async throws {
        let file = testFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let owner = UUID(), store = AssistantPageStore(file: file)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let page = try await store.create(id: "weather", owner: owner, title: "Vejr", content: .init(summary: "Seneste kilder"), now: now)
        let scheduled = try await store.setSchedule(id: page.id, owner: owner, expectedVersion: page.version,
            schedule: .init(intervalMinutes: 60, updatePrompt: "Læs de offentlige vejrudsigter"), now: now)
        XCTAssertEqual(scheduled.nextRunAt, now.addingTimeInterval(3_600))
        let first = try await store.claim(id: page.id, owner: owner, scheduled: true, now: now)
        XCTAssertNil(first)
        let runAt = now.addingTimeInterval(3_600)
        let claimed = try await store.claim(id: page.id, owner: owner, scheduled: true, now: runAt)
        let claim = try XCTUnwrap(claimed)
        let second = try await store.claim(id: page.id, owner: owner, scheduled: true, now: runAt)
        XCTAssertNil(second)
        let broken = AssistantPage.Content(summary: "Fejlet datakilde", tables: [.init(title: "Detaljer", columns: ["A", "B"], rows: [["A"]])])
        let failed = try await store.finish(claim, content: broken, message: "Modellen gav et forkert format.", now: runAt)
        XCTAssertEqual(failed.content, scheduled.content)
        XCTAssertEqual(failed.version, scheduled.version)
        XCTAssertEqual(failed.runs.last?.state, .failed)
        let manualClaim = try await store.claim(id: page.id, owner: owner, scheduled: false, now: runAt)
        let interrupted = try XCTUnwrap(manualClaim)
        XCTAssertEqual(interrupted.page.content, scheduled.content)
        let restored = try await AssistantPageStore(file: file).get(id: page.id, owner: owner)
        XCTAssertEqual(restored.runs.last?.state, .interrupted)
        XCTAssertEqual(restored.lastRefreshProblem?.id, interrupted.runID)
        XCTAssertNil(restored.lastSuccessfulRunAt)
        XCTAssertEqual(restored.content, scheduled.content)
    }

    func testSchedulePreviewSeparatesFailedAttemptFromLastSuccessAndManualInstructions() async throws {
        let file = testFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let owner = UUID(), store = AssistantPageStore(file: file)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let page = try await store.create(id: "check", owner: owner, title: "Budget", content: .init(summary: "Bilag"), now: start)
        XCTAssertFalse(page.canRefresh)
        var plan = AssistantPage.Schedule(enabled: false, intervalMinutes: 60, updatePrompt: "Kontrollér totalen")
        let paused = try await store.setSchedule(id: page.id, owner: owner, expectedVersion: page.version, schedule: plan, now: start)
        XCTAssertTrue(paused.canRefresh)
        XCTAssertNil(paused.nextRunAt)
        let manual = try await store.claim(id: page.id, owner: owner, scheduled: false, now: start)
        let successAt = start.addingTimeInterval(30)
        let done = try await store.finish(XCTUnwrap(manual), content: .init(summary: "Gennemgået"), message: "OK", now: successAt)
        let edited = start.addingTimeInterval(60)
        plan.enabled = true
        plan.lastRunAt = done.schedule?.lastRunAt
        let saved = try await store.setSchedule(id: page.id, owner: owner, expectedVersion: done.version, schedule: plan, now: edited)
        XCTAssertEqual(saved.nextRunAt, plan.nextRunAt(since: edited))
        XCTAssertEqual(saved.lastSuccessfulRunAt, successAt)
        let due = start.addingTimeInterval(3_600)
        let scheduled = try await store.claim(id: page.id, owner: owner, scheduled: true, now: due)
        let failed = try await store.finish(XCTUnwrap(scheduled), content: nil, message: "Ingen forbindelse", now: due)
        XCTAssertEqual(failed.lastRefreshProblem?.message, "Ingen forbindelse")
        XCTAssertEqual(failed.lastSuccessfulRunAt, successAt)
        XCTAssertEqual(failed.nextRunAt, due.addingTimeInterval(3_600))
        XCTAssertEqual(failed.content, done.content)
        let retry = try await store.claim(id: page.id, owner: owner, scheduled: false, now: due)
        XCTAssertNil(retry?.page.lastRefreshProblem)
        let fixed = try await store.finish(XCTUnwrap(retry), content: done.content, message: "OK", now: due.addingTimeInterval(15))
        XCTAssertNil(fixed.lastRefreshProblem)
        XCTAssertEqual(fixed.lastSuccessfulRunAt, due.addingTimeInterval(15))
        let demo = try await store.seedMineBilfund(owner: owner)
        XCTAssertFalse(demo.canRefresh)
    }

    func testRemovingAppStorageDoesNotResurrectCachedPage() async throws {
        let file = testFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let owner = UUID(), store = AssistantPageStore(file: file)
        let page = try await store.create(id: "weekly", owner: owner, title: "Ugeside", content: .init(summary: "Slettes ved nulstilling"))
        let claimed = try await store.claim(id: page.id, owner: owner, scheduled: false)
        let claim = try XCTUnwrap(claimed)
        try FileManager.default.removeItem(at: file)
        do {
            _ = try await store.finish(claim, content: .init(summary: "Forældet opdatering"), message: "Færdig")
            XCTFail("An in-flight update cannot recover cleared app storage")
        } catch AssistantPageStore.Failure.missing {}
        let pages = try await store.list(owner: owner)
        XCTAssertTrue(pages.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testDemoIsSeparateAndCannotBeUpdatedAsRealData() async throws {
        let file = testFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = AssistantPageStore(file: file), owner = UUID()
        let demo = try await store.seedMineBilfund(owner: owner)
        let same = try await store.seedMineBilfund(owner: owner)
        let actual = try await store.createMineBilfund(owner: owner)
        XCTAssertEqual(demo, same)
        XCTAssertTrue(demo.isDemo)
        XCTAssertFalse(actual.isDemo)
        XCTAssertNotEqual(actual.id, demo.id)
        XCTAssertEqual(demo.history.map(\.version), [1, 2])
        XCTAssertEqual(demo.content.charts.map(\.type), [.bar, .line, .pie, .progress])
        XCTAssertTrue(actual.content.tables.isEmpty)
        do {
            _ = try await store.claim(id: demo.id, owner: owner, scheduled: false)
            XCTFail("The demo must stay clearly marked as fiction")
        } catch AssistantPageStore.Failure.readOnly {}
    }

    func testOversizedAgentContentLeavesPreviousPageReadable() async throws {
        let file = testFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let owner = UUID(), store = AssistantPageStore(file: file)
        let page = try await store.create(id: "weekly", owner: owner, title: "Ugeside", content: .init(summary: "Sidste resultat"))
        let oversized = AssistantPage.Content(
            summary: "For stor til agentens værktøj",
            tables: [.init(title: "En lang tabel", columns: ["A"], rows: Array(repeating: [String(repeating: "a", count: 1_500)], count: 8))]
        )
        do {
            _ = try await store.update(id: page.id, owner: owner, expectedVersion: page.version, content: oversized)
            XCTFail("An accepted Page must fit into its agent read receipt")
        } catch AssistantPageStore.Failure.tooLarge {}
        let previous = try await store.get(id: page.id, owner: owner)
        XCTAssertEqual(previous, page)
        XCTAssertNoThrow(try AssistantPageTools.pageState(previous))
    }

    func testReadPriceNormalizesGroupingAndDoesNotConfirmSearchSnippetYear() throws {
        let listing = "https://example.com/nordjylland/venga"
        var task = AgentRecord(owner: UUID(), goal: "Find brugte biler i Nordjylland.", model: "fixture")
        task.receipts = [.init(call: .init(tool: "web_search", input: "Kia Venga Nordjylland"),
                               output: "Kia Venga, årgang 2024, 60.000 kr. \(listing)", verified: true)]
        let content = AssistantPage.Content(
            summary: "Prisen fremgår af annoncen.",
            kpis: [.init(label: "Kontantpris i DKK", value: "60000")],
            tables: [.init(title: "Fund", columns: ["Bil", "Pris", "Kilde"], rows: [["Kia Venga", "60.000 DKK", listing]])]
        )
        XCTAssertThrowsError(try AssistantPageTools.checkEvidence(content, task: task))
        let read = AgentReceipt(call: .init(tool: "web_read", input: listing),
                                output: "Kia Venga, kontantpris 60.000 kr. \(listing)", verified: true)
        task.receipts.append(read)
        XCTAssertNoThrow(try AssistantPageTools.checkEvidence(content, task: task))

        var fabricated = content
        fabricated.tables[0].rows[0][0] = "Kia Venga årgang 2024"
        XCTAssertThrowsError(try AssistantPageTools.checkEvidence(fabricated, task: task))
        task.deletedResults.insert(read.id)
        XCTAssertThrowsError(try AssistantPageTools.checkEvidence(content, task: task))
    }

    func testPreparedUpdateRequiresFreshDataAndSamePageInstance() async throws {
        let file = testFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let owner = UUID(), store = AssistantPageStore(file: file)
        let page = try await store.create(id: "car-listings", owner: owner, title: "Test med brugte biler",
            content: .init(summary: "Sidste fund", kpis: [.init(label: "Kontantpris", value: "60.000")]))
        let listing = "https://example.com/nordjylland/venga"
        let staged = AgentCall(tool: "update_page", input: """
            {
              "id": "\(page.id)",
              "expected_version": \(page.version),
              "content": {
                "summary": "Fund fra den aktive annonce.",
                "kpis": [{"label": "Kontantpris i DKK", "value": "60000", "trend": "neutral"}],
                "tables": [{"title":"Fund","columns":["Kilde"],"rows":[["\(listing)"]]}]
              }
            }
            """)
        var task = AgentRecord(owner: owner, goal: "Kontrollér, om prisen stadig er 60.000.", model: "fixture")
        task.receipts = [
            .init(call: .init(tool: "get_page", input: page.id), output: try AssistantPageTools.pageState(page), verified: true),
            .init(call: .init(tool: "web_search", input: "Kia Venga"), output: "Kia Venga, 60.000 kr. \(listing)", verified: true)
        ]
        XCTAssertThrowsError(try AssistantPageTools.preparedUpdate(staged, task: task, page: page))

        task.receipts.append(.init(call: .init(tool: "web_read", input: listing), output: "Kia Venga \(listing)", verified: true))
        XCTAssertThrowsError(try AssistantPageTools.preparedUpdate(staged, task: task, page: page))
        task.receipts.append(.init(call: .init(tool: "web_read", input: listing),
                                   output: "Kia Venga, kontantpris 60.000 kr. \(listing)", verified: true))
        let prepared = try AssistantPageTools.preparedUpdate(staged, task: task, page: page)
        XCTAssertEqual(prepared.content.kpis.first?.value, "60000")
        XCTAssertEqual(prepared.expectedVersion, page.version)

        try await store.delete(id: page.id, owner: owner, expectedVersion: page.version, expectedInstanceID: page.instanceID)
        let recreated = try await store.create(id: page.id, owner: owner, title: page.title, content: page.content)
        XCTAssertEqual(recreated.version, page.version)
        XCTAssertNotEqual(recreated.instanceID, page.instanceID)
        XCTAssertThrowsError(try AssistantPageTools.preparedUpdate(staged, task: task, page: recreated))
        do {
            try await store.delete(id: recreated.id, owner: owner, expectedVersion: page.version, expectedInstanceID: page.instanceID)
            XCTFail("A pending delete cannot target a recreated page")
        } catch AssistantPageStore.Failure.stale {}
    }


    func testMineBilfundRejectsPriceAndYearFromDifferentListing() async throws {
        let file = testFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let owner = UUID(), store = AssistantPageStore(file: file)
        let page = try await store.createMineBilfund(owner: owner)
        let kia = "https://example.com/nordjylland/venga"
        let ford = "https://example.com/nordjylland/c-max"
        var task = AgentRecord(owner: owner, goal: "Tjek mine bilfund.", model: "fixture")
        func listingReceipt(url: String, description: String) throws -> AgentReceipt {
            let encoded = try JSONEncoder().encode(["url": url, "text": description])
            return .init(call: .init(tool: "web_read", input: url), output: String(decoding: encoded, as: UTF8.self), verified: true)
        }
        task.receipts = [
            .init(call: .init(tool: "get_page", input: page.id), output: try AssistantPageTools.pageState(page), verified: true),
            try listingReceipt(url: kia, description: "Kia Venga 2020, 60.000 kr., 65.000 km, Aalborg. Finansiering 1.500 kr./md. Spørg om generel indbytning."),
            try listingReceipt(url: ford, description: "Ford C-Max 2024, 65.000 kr., Hjørring.")
        ]
        func request(name: String, price: String) -> AgentCall {
            .init(tool: "update_page", input: """
                {
                  "id": "\(page.id)",
                  "expected_version": \(page.version),
                  "content": {
                    "summary": "Fund fra annoncesiden.",
                    "tables": [{
                      "title": "Bilfund",
                      "columns": ["Bil","Pris","Sted","Indbytning","Kilde"],
                      "rows": [["\(name)","\(price)","Aalborg","Forhandleren omtaler indbytning · Polo ubekræftet","\(kia)"]]
                    }]
                  }
                }
                """)
        }
        let verified = request(name: "Kia Venga 2020", price: "60000 DKK")
        XCTAssertNoThrow(try AssistantPageTools.preparedUpdate(verified, task: task, page: page))
        let wrongPrice = request(name: "Kia Venga 2020", price: "65000 DKK")
        XCTAssertThrowsError(try AssistantPageTools.preparedUpdate(wrongPrice, task: task, page: page))
        let monthlyPrice = request(name: "Kia Venga 2020", price: "1500 DKK")
        XCTAssertThrowsError(try AssistantPageTools.preparedUpdate(monthlyPrice, task: task, page: page))
        let wrongYear = request(name: "Kia Venga 2024", price: "60000 DKK")
        XCTAssertThrowsError(try AssistantPageTools.preparedUpdate(wrongYear, task: task, page: page))
    }

}
