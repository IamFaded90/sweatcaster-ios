import Foundation
import XCTest
@testable import PhoneAgentCore

final class AgentNextMessageTests: XCTestCase {
    @MainActor func testGroupedReadsOverlapAndPublishInRequestOrder() async throws {
        let store = try AgentTaskStore()
        let task = AgentRecord(owner: UUID(), goal: "Læs filerne", model: "test")
        let ids = [UUID(), UUID(), UUID()]
        let files = ids.map { AgentSourceAccess.fileEntry(id: $0, name: "Dagsorden") }.joined(separator: "\n")
        try store.save(task)
        var active = 0, peak = 0
        let result = try await PhoneAgentLoop(store: store).run(task.id,
            tools: [AgentSourceAccess.listSpec, AgentSourceAccess.readSpec], model: { _, _ in
                peak == 0 ? #"{"tool":"workspace_list","input":""}"# :
                    #"{"tool":"workspace_read","input":"\#(ids[0]), \#(ids[1]), \#(ids[2])"}"#
            }, execute: { call, record in
                if call.tool == "workspace_list" {
                    peak = 1
                    return .init(call: call, output: files, verified: true)
                }
                XCTAssertEqual(record.pending, call)
                active += 1
                defer { active -= 1 }
                peak = max(active, peak)
                try await Task.sleep(nanoseconds: call.input == ids[0].uuidString ? 50_000_000 : 20_000_000)
                return .init(call: call, output: call.input, verified: true)
            }, limit: 4)
        let reads = result.receipts.filter { $0.tool == "workspace_read" }
        XCTAssertEqual(reads.map(\.output), ids.map(\.uuidString))
        XCTAssertEqual(peak, 3)
        XCTAssertEqual(Set(reads.compactMap(\.batchID)).count, 1)
        XCTAssertTrue(reads.allSatisfy { $0.durationMs != nil && $0.startedAtMilliseconds != nil && $0.batchID != nil })
    }

    func testRetryMetadataCannotAuthorizeWritesOrBypassConsent() {
        XCTAssertTrue(AgentToolFailure(.timeout, spec: AgentSourceAccess.readSpec).retryable)
        XCTAssertFalse(AgentToolFailure(.denied, spec: AgentSourceAccess.readSpec).retryable)
        for spec in [AgentToolSpec("write", "write", changesData: true),
                     AgentToolSpec("private", "private", approval: true),
                     AgentToolSpec("once", "once", replaySafe: false)] {
            XCTAssertEqual(AgentToolFailure(.timeout, spec: spec).retryScope, "none")
        }
    }

    @MainActor func testGroupedReadResumesAtSecondFileWithNewAuthorization() async throws {
        let store = try AgentTaskStore()
        let task = AgentRecord(owner: UUID(), goal: "Læs filerne", model: "test")
        let ids = [UUID(), UUID()]
        let files = ids.map { AgentSourceAccess.fileEntry(id: $0, name: "Dagsorden") }.joined(separator: "\n")
        try store.save(task)
        let loop = PhoneAgentLoop(store: store)
        var calls: [String] = []
        let specs = [AgentSourceAccess.listSpec, AgentSourceAccess.readSpec]
        let stopped = try await loop.run(task.id, tools: specs, model: { _, _ in
            calls.isEmpty ? #"{"tool":"workspace_list","input":""}"# :
                #"{"tool":"workspace_read","input":"\#(ids[0]), \#(ids[1])"}"#
        }, execute: { call, record in
            XCTAssertEqual(record.owner, task.owner)
            calls.append(call.input)
            return .init(call: call, output: call.tool == "workspace_list" ? files : "Dagsorden", verified: true)
        }, limit: 2)
        XCTAssertEqual(stopped.remainingWorkspaceFiles, [ids[1]])
        XCTAssertEqual(calls, ["", ids[0].uuidString])
        let resumed = try await PhoneAgentLoop(store: store).run(task.id, tools: specs, model: { _, _ in
            XCTFail("No new plan before finishing the pending read"); return "{}"
        }, execute: { call, record in
            XCTAssertEqual(record.owner, task.owner)
            calls.append(call.input)
            return .init(call: call, output: "Dagsorden", verified: true)
        }, limit: 1)
        XCTAssertNil(resumed.remainingWorkspaceFiles)
        XCTAssertEqual(calls, ["", ids[0].uuidString, ids[1].uuidString])
        XCTAssertEqual(Set(resumed.receipts.map(\.id)).count, 3)
    }

    @MainActor func testPairCompletionUsesOnlyTwoListedFilesAndChecksTheSecondPermission() async throws {
        let ids = [UUID(), UUID()]
        let list = AgentCall(tool: "workspace_list", input: "")
        let read = AgentCall(tool: "workspace_read", input: ids[1].uuidString)
        let files = ids.map { AgentSourceAccess.fileEntry(id: $0, name: "Tilbud") }.joined(separator: "\n")
        var task = AgentRecord(owner: UUID(), goal: "Sammenlign de to tilbud i mit arbejdsrum.", model: "test")
        task.calls = [list, read]
        task.receipts = [.init(call: list, output: files, verified: true),
                         .init(call: read, output: "Fil \(ids[1]) · Tilbud\n100 DKK inklusive fragt.", verified: true)]
        XCTAssertNotNil(AgentCostEvidence.unreadSources(in: task))
        XCTAssertEqual(AgentSourceAccess.remainingPairMember(task), ids[0])
        let store = try AgentTaskStore()
        try store.save(task)
        var validated: [String] = []
        let paused = try await PhoneAgentLoop(store: store).run(task.id, tools: [AgentSourceAccess.readSpec],
            model: { _, _ in XCTFail("No new planning round"); return "{}" },
            execute: { _, _ in XCTFail("No access"); throw PhoneAgentError.missing },
            validate: { call, _ in validated.append(call.input); throw PhoneAgentError.missing }, limit: 1)
        XCTAssertEqual(validated, [ids[0].uuidString])
        XCTAssertNotEqual(paused.state, .completed)
        task.cloudProvider = "external"
        XCTAssertNil(AgentSourceAccess.remainingPairMember(task))
        task.cloudProvider = nil
        task.receipts[0] = .init(call: list, output: files + "\n" + AgentSourceAccess.fileEntry(id: UUID(), name: "Ekstra"), verified: true)
        XCTAssertNil(AgentSourceAccess.remainingPairMember(task))
    }

    func testFileBatchRejectsUnlistedDeletedAndInjectedID() throws {
        var task = AgentRecord(owner: UUID(), goal: "Læs", model: "test")
        let a = UUID(), b = UUID(), other = UUID()
        let fake = AgentSourceAccess.fileEntry(id: other, name: "fremmed")
        let files = AgentSourceAccess.fileEntry(id: a, name: "fil\n" + fake) + "\n"
                  + AgentSourceAccess.fileEntry(id: b, name: "fil")
        let list = AgentCall(tool: "workspace_list", input: "")
        task.receipts = [.init(call: list, output: files, verified: true)]
        XCTAssertEqual(try AgentSourceAccess.groupedRead("[\"\(a)\",\"\(b)\"]", task: task), [a,b])
        for bad in ["\(a),\(a)", "\(a),\(other)", "\(a),", "\(a),document_create"] {
            XCTAssertThrowsError(try AgentSourceAccess.groupedRead(bad, task: task))
        }
        XCTAssertEqual(try AgentSourceAccess.groupedRead("fil", task: task), [b])
        let repeated = AgentSourceAccess.fileEntry(id: a, name: "fil") + "\n" + AgentSourceAccess.fileEntry(id: b, name: "fil")
        task.receipts = [.init(call: list, output: repeated, verified: true)]
        XCTAssertThrowsError(try AgentSourceAccess.groupedRead("fil", task: task))
        task.deletedResults.insert(list.id)
        XCTAssertThrowsError(try AgentSourceAccess.groupedRead("\(a),\(b)", task: task))
    }

    func testAtomicFollowOnSurvivesReopenAndCannotReplayOrInheritPermissions() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        var parent = AgentRecord(owner: UUID(), goal: "Læs de to tilbud", model: "test", context: "privat mail")
        parent.state = .running
        parent.approved = UUID()
        let item: AgentNextMessage
        do {
            let store = try AgentTaskStore(path: path.path)
            try store.save(parent)
            item = try store.enqueue(parent, kind: .after, text: "Skriv et kort udkast")
            XCTAssertThrowsError(try store.enqueue(parent, kind: .after, text: "igen"))
            parent.message = "Kilden er læst"
            try store.save(parent)
            XCTAssertThrowsError(try store.applyNext(item))
        }
        let store = try AgentTaskStore(path: path.path)
        try store.recover()
        XCTAssertEqual(try store.nextMessages(), [item])
        XCTAssertThrowsError(try store.applyNext(item))
        parent.state = .completed
        parent.answer = "Tilbud B er billigst"
        try store.save(parent)
        let child = try store.applyNext(item)
        XCTAssertEqual(child.id, item.id)
        XCTAssertEqual(child.parentTaskID, parent.id)
        XCTAssertEqual(child.owner, parent.owner)
        XCTAssertNil(child.approved)
        XCTAssertFalse(child.context.contains("privat mail"))
        XCTAssertTrue(child.context.contains(parent.answer))
        XCTAssertThrowsError(try store.applyNext(item))
        XCTAssertTrue(try store.nextMessages().isEmpty)
        XCTAssertEqual(try store.events(child.id).count, 1)
        XCTAssertEqual(try store.tasks().count, 2)
        XCTAssertThrowsError(try store.load(child.id, owner: UUID()))
    }

    func testChainRebasesCorrectionAndAdvancesOneVerifiedStepOnly() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let db = try AgentTaskStore(path: path.path)
        var task = AgentRecord(owner: UUID(), goal: "Sammenlign", model: "phone")
        try db.save(task)
        let first = try db.enqueue(task, kind: .correction, text: "Medtag fragt")
        let pair = try db.extend(first, then: "Lav kladde")
        let triple = try db.extend(pair, then: "Gør kladden kort")
        XCTAssertThrowsError(try db.extend(pair, then: "Forældet"))
        XCTAssertThrowsError(try db.applyNext(first))
        task.state = .paused
        try db.save(task)
        var edited = try db.applyNext(triple)
        let reopened = try AgentTaskStore(path: path.path)
        let wait = try XCTUnwrap(reopened.nextMessages().first)
        XCTAssertEqual(wait.kind, .after)
        XCTAssertEqual(wait.revision, 1)
        XCTAssertThrowsError(try reopened.applyNext(wait))
        edited.state = .needsHelp
        try reopened.save(edited)
        var clarified = try reopened.revise(edited.id, owner: edited.owner, message: "Fragt 10 kr.")
        clarified.state = .completed
        clarified.answer = "Total 310 DKK"
        try reopened.save(clarified)
        XCTAssertThrowsError(try reopened.applyNext(wait))
        var draft = try db.applyNext(XCTUnwrap(db.nextMessages().first))
        XCTAssertEqual(draft.goal, "Lav kladde")
        XCTAssertTrue(draft.context.contains("310 DKK"))
        let last = try XCTUnwrap(db.nextMessages().first)
        XCTAssertEqual(last.taskID, draft.id)
        draft.state = .awaitingApproval
        try db.save(draft)
        XCTAssertThrowsError(try db.applyNext(last))
        draft.state = .completed
        draft.answer = "Min kladde"
        draft.cloudProvider = "other"
        try db.save(draft)
        XCTAssertThrowsError(try db.applyNext(last))
        draft.cloudProvider = nil
        try db.save(draft)
        let short = try reopened.applyNext(last)
        XCTAssertTrue(short.context.contains("Min kladde"))
        XCTAssertFalse(short.context.contains("310 DKK"))
        XCTAssertThrowsError(try db.applyNext(last))
        XCTAssertTrue(try db.nextMessages().isEmpty)
    }

    func testEditingWaitingStepsKeepsIDsAndRequiresTheCurrentQueueAfterRestart() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let store = try AgentTaskStore(path: path.path)
        var parent = AgentRecord(owner: UUID(), goal: "Læs", model: "phone")
        try store.save(parent)
        let first = try store.enqueue(parent, kind: .after, text: "Fast start")
        let withA = try store.extend(first, then: "A")
        let withB = try store.extend(withA, then: "B")
        let original = try store.extend(withB, then: "C")
        let saved = try XCTUnwrap(original.following)

        XCTAssertThrowsError(try store.editFollowing(original, change: .remove(original.id)))
        let moved = try store.editFollowing(original, change: .move(saved[0].id, to: saved[2].id))
        XCTAssertEqual(moved.id, first.id)
        XCTAssertEqual(moved.following, [saved[1], saved[2], saved[0]])
        XCTAssertThrowsError(try store.editFollowing(original, change: .remove(saved[1].id)))

        let reopened = try AgentTaskStore(path: path.path)
        try reopened.recover()
        XCTAssertEqual(try reopened.nextMessages(), [moved])
        var foreign = AgentNextMessage(id: moved.id, taskID: moved.taskID, owner: UUID(),
                                       revision: moved.revision, kind: moved.kind, text: moved.text)
        foreign.following = moved.following
        XCTAssertThrowsError(try reopened.editFollowing(foreign, change: .remove(saved[2].id)))
        let edited = try reopened.editFollowing(moved, change: .remove(saved[2].id))
        XCTAssertEqual(edited.following, [saved[1], saved[0]])

        parent.state = .completed
        parent.answer = "Første svar"
        try reopened.save(parent)
        var created = try reopened.applyNext(edited)
        XCTAssertThrowsError(try reopened.editFollowing(edited, change: .remove(saved[0].id)))
        XCTAssertEqual(created.id, first.id)
        let next = try XCTUnwrap(reopened.nextMessages().first)
        XCTAssertEqual(next.taskID, created.id)
        XCTAssertEqual(next.id, saved[1].id)
        XCTAssertEqual(next.following, [saved[0]])
        XCTAssertThrowsError(try reopened.applyNext(next))
        created.state = .completed
        created.answer = "Svar fra fast start"
        try reopened.save(created)
        let second = try reopened.applyNext(next)
        XCTAssertEqual(second.id, saved[1].id)
        XCTAssertTrue(second.context.contains(created.answer))
        XCTAssertThrowsError(try reopened.applyNext(next))
        XCTAssertFalse(try reopened.tasks().contains { $0.id == saved[2].id })
    }

    func testActivityProjectsDurableWorkByOwnerAndIgnoresCompletedTasks() {
        let owner = UUID(), other = UUID(), excluded = UUID()
        var working = AgentRecord(owner: owner, goal: "Opgave", model: "phone")
        working.state = .running
        var waiting = AgentRecord(owner: owner, goal: "Opgave", model: "phone")
        waiting.state = .awaitingApproval
        var paused = AgentRecord(owner: other, goal: "Opgave", model: "phone")
        paused.state = .paused
        var done = AgentRecord(owner: other, goal: "Opgave", model: "phone")
        done.state = .completed
        var privateTask = AgentRecord(owner: excluded, goal: "Opgave", model: "phone")
        privateTask.state = .needsHelp

        let activity = AgentWorkProjection.activity(owners: [owner, other],
            tasks: [waiting, working, privateTask, paused, done, working])
        XCTAssertEqual(activity.map(\.owner), [owner, other])
        XCTAssertEqual(activity[0].taskID, working.id)
        XCTAssertEqual(activity[0].running, 1)
        XCTAssertEqual(activity[0].waitingForInput, 1)
        XCTAssertEqual(activity[1].taskID, paused.id)
        XCTAssertEqual(activity[1].paused, 1)
        XCTAssertEqual(activity[1].queued, 0)
        var later = working
        later.state = .completed
        later.updated = working.updated.addingTimeInterval(1)
        let updated = AgentWorkProjection.activity(owners: [owner], tasks: [later, working])
        XCTAssertTrue(updated.isEmpty)
    }

    func testForegroundRecoveryRejectsChangedOrUncertainWorkAndKeepsSafeReads() {
        var task = AgentRecord(owner: UUID(), goal: "Læs", model: "phone")
        task.state = .running
        let ticket = AgentTaskStore.ForegroundResume(task)
        XCTAssertNotEqual(ticket, AgentTaskStore.ForegroundResume(task))
        let specs = [AgentToolSpec("read", "Læs"),
                     AgentToolSpec("send", "Send", changesData: true, approval: true, replaySafe: false),
                     AgentToolSpec("verifyOnly", "Læs kun manuelt", replaySafe: false)]
        XCTAssertFalse(ticket.canResume(task, tools: specs))
        task.state = .paused
        XCTAssertTrue(ticket.canResume(task, tools: specs))
        task.pending = .init(tool: "read", input: "kilde")
        task.executing = true
        XCTAssertTrue(ticket.canResume(task, tools: specs))
        XCTAssertFalse(ticket.canResume(task, tools: []))
        task.pending = .init(tool: "verifyOnly", input: "kilde")
        XCTAssertFalse(ticket.canResume(task, tools: specs))
        task.pending = .init(tool: "send", input: "kladde")
        XCTAssertFalse(ticket.canResume(task, tools: specs))
        task.executing = false
        XCTAssertFalse(ticket.canResume(task, tools: specs))
        task.pending = nil
        task.revision = 1
        XCTAssertFalse(ticket.canResume(task, tools: specs))
        task.revision = nil
        task.model = "another"
        XCTAssertFalse(ticket.canResume(task, tools: specs))
        task.model = "phone"
        task.cloudProvider = "other"
        XCTAssertFalse(ticket.canResume(task, tools: specs))
        task.cloudProvider = nil
        task.receipts = [.init(call: .init(tool: "send", input: "kladde"), output: "Ukendt",
                              verified: false, changesData: true)]
        XCTAssertFalse(ticket.canResume(task, tools: specs))
    }

    func testColdRecoveryKeepsUnverifiedActionAndAsksForAResultCheck() throws {
        let store = try AgentTaskStore()
        var task = AgentRecord(owner: UUID(), goal: "Opret en påmindelse", model: "phone")
        task.state = .running
        task.pending = .init(tool: "reminder_create", input: "{}")
        task.approved = task.pending?.id
        task.executing = true
        try store.save(task)

        try store.recover()
        let paused = try store.load(task.id, owner: task.owner)
        XCTAssertEqual(paused.state, .paused)
        XCTAssertEqual(paused.pending, task.pending)
        XCTAssertEqual(paused.approved, task.approved)
        XCTAssertTrue(paused.hasUncertainChange)
        XCTAssertTrue(paused.message.contains("kontrollér sidste handling"))
        XCTAssertFalse(AgentTaskStore.ForegroundResume(task).canResume(paused, tools: [
            .init("reminder_create", "Gem", changesData: true, approval: true)
        ]))
    }

    func testDeletingDependentStepDoesNotSpliceUnrelatedInput() throws {
        let db = try AgentTaskStore()
        let task = AgentRecord(owner: UUID(), goal: "Læs", model: "phone")
        try db.save(task)
        let head = try db.enqueue(task, kind: .after, text: "Behold")
        var chain = head
        for index in 2...8 { chain = try db.extend(chain, then: String(index)) }
        XCTAssertThrowsError(try db.extend(chain, then: "9"))
        try db.trim(chain, startingAt: XCTUnwrap(chain.following?.first?.id))
        XCTAssertEqual(try db.nextMessages(), [head])
        try db.discard(head)
        XCTAssertTrue(try db.nextMessages().isEmpty)
    }

    func testCorrectionInvalidatesApprovalAndKeepsReceipt() throws {
        let store = try AgentTaskStore()
        var parent = AgentRecord(owner: UUID(), goal: "Behold de to tilbud", model: "test")
        try store.save(parent)
        let edit = try store.enqueue(parent, kind: .correction, text: "Ret kun fragt til 40 kr.")
        parent.state = .awaitingApproval
        parent.receipts = [.init(call: .init(tool: "calculator", input: "20+20"), output: "40", verified: true)]
        parent.pending = .init(tool: "save", input: "gammel")
        parent.approved = parent.pending?.id
        try store.save(parent)
        XCTAssertThrowsError(try store.revise(parent.id, owner: parent.owner, message: "anden"))
        let revised = try store.applyNext(edit)
        XCTAssertEqual(revised.id, parent.id)
        XCTAssertEqual(revised.clarifications, [edit.text])
        XCTAssertEqual(revised.receipts, parent.receipts)
        XCTAssertNil(revised.approved)
        XCTAssertNil(revised.pending)
        XCTAssertEqual(revised.revision, 1)
        XCTAssertThrowsError(try store.applyNext(edit))
    }

    func testUnconfirmedWriteNeverRetriedByCorrectionAndDiscardIsScoped() throws {
        let store = try AgentTaskStore()
        var task = AgentRecord(owner: UUID(), goal: "Gem", model: "test")
        try store.save(task)
        let a = try store.enqueue(task, kind: .correction, text: "Gem kun uddraget")
        try store.discard(a)
        let b = try store.enqueue(task, kind: .correction, text: "Gem andet")
        XCTAssertThrowsError(try store.discard(a))
        task.state = .paused
        task.receipts = [.init(call: .init(tool: "save", input: "dok"), output: "ukendt", verified: false, changesData: true)]
        try store.save(task)
        XCTAssertThrowsError(try store.applyNext(b))
        XCTAssertEqual(try store.nextMessages(), [b])
        try store.delete(task.id)
        XCTAssertTrue(try store.nextMessages().isEmpty)
    }

    @MainActor func testPanelRunsOnSelectedTextWithoutInheritingAccess() async throws {
        let store = try AgentTaskStore()
        let other = UUID()
        var parent = AgentRecord(owner: UUID(), goal: "privat mål", model: "remote", context: "privat mail", instructions: "privat regel")
        parent.state = .completed
        parent.cloudProvider = "cloud"
        let quote = String(repeating: "abc ", count: 250) + "pris 200 kr."
        parent.answer = quote + " hemmelighed"
        parent.approved = UUID()
        parent.receipts = [.init(call: .init(tool: "mail", input: ""), output: "privat mail", verified: true)]
        try store.save(parent)
        let targets = [AgentTaskStore.ReviewTarget(owner: other, model: "local"), .init(owner: parent.owner, model: "local")]
        let children = try store.forkReviews(from: parent, excerpt: quote, mode: .challenge, recipients: targets, permittedOwners: [other, parent.owner])
        XCTAssertNil(children[0].parentTaskID)
        XCTAssertEqual(children[1].parentTaskID, parent.id)
        XCTAssertThrowsError(try store.load(parent.id, owner: other))
        XCTAssertNil(children[0].cloudProvider)
        XCTAssertNil(children[0].approved)
        XCTAssertEqual(children[0].receipts, [])
        XCTAssertEqual(children[0].context, quote)
        let loop = PhoneAgentLoop(store: store)
        let result = try await loop.run(children[0].id, tools: [.init("save", "Save", changesData: true)], model: { prompt, rules in
            XCTAssertFalse((prompt + rules).contains("privat mail"))
            XCTAssertFalse((prompt + rules).contains("hemmelighed"))
            XCTAssertFalse((prompt + rules).contains("privat regel"))
            XCTAssertTrue(prompt.contains("pris 200 kr."))
            return #"{"finish":"Prisen mangler en kilde.","evidence":[]}"#
        }, execute: { _, _ in XCTFail("No tools during review"); throw PhoneAgentError.missing })
        XCTAssertEqual(result.state, .completed)
        XCTAssertEqual(result.answer, "Prisen mangler en kilde.")
        XCTAssertEqual(try store.load(parent.id), parent)
        let reused = try store.forkReviews(from: parent, excerpt: quote, mode: .challenge,
                                           recipients: targets, permittedOwners: [other, parent.owner])
        XCTAssertEqual(reused.map(\.id), children.map(\.id))
        XCTAssertEqual(reused.first?.answer, result.answer)
        XCTAssertThrowsError(try store.reviewReceipts(for: parent.id, owner: other))
        XCTAssertTrue(try store.reviewReceipts(for: children[0].id, owner: other).isEmpty)
        parent.revision = 1
        try store.save(parent)
        let log = try store.reviewReceipts(for: parent.id, owner: parent.owner)
        XCTAssertEqual(log.count, 2)
        XCTAssertTrue(log.allSatisfy { $0.revision == 0 })
        XCTAssertThrowsError(try store.forgetReviewReceipt(children[1].id, for: parent.id, owner: other))
        try store.forgetReviewReceipt(children[1].id, for: parent.id, owner: parent.owner)
        XCTAssertEqual(try store.load(children[1].id), children[1])
        XCTAssertEqual(try store.reviewReceipts(for: parent.id, owner: parent.owner).map(\.id), [children[0].id])
        try store.delete(children[0].id)
        XCTAssertTrue(try store.reviewReceipts(for: parent.id, owner: parent.owner).isEmpty)
        XCTAssertEqual(try store.tasks(owner: other).count, 0)
        XCTAssertEqual(try store.tasks(owner: parent.owner).count, 2)
    }

    @MainActor func testReturnOnlyTeamOpinionsOnceAcrossReopenAndCheckGrants() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let db = try AgentTaskStore(path: path.path)
        var source = AgentRecord(owner: UUID(), goal: "privat mål", model: "phone", context: "privat fil")
        source.state = .completed
        source.answer = "Cykler koster 800 kr. Ring til mit firma."
        try db.save(source)
        let people = [UUID(), UUID()]
        let recipients = people.map { AgentTaskStore.ReviewTarget(owner: $0, model: "phone") }
        let models = Dictionary(uniqueKeysWithValues: (people + [source.owner]).map { ($0, "phone") })
        func start() throws -> [AgentRecord] {
            try db.forkReviews(from: source, excerpt: "Cykler koster 800 kr.", mode: .team, recipients: recipients, permittedOwners: Set(models.keys), summaryModel: "phone")
        }
        var tasks = try start()
        let ticket = tasks[0].id
        XCTAssertNotEqual(tasks[0].goal, tasks[1].goal)
        tasks[0].state = .completed; tasks[0].answer = "Mangler dokumentation"
        try db.save(tasks[0])
        XCTAssertNil(try db.finishTeam(ticket: ticket, permittedModels: models))
        tasks[1].state = .completed; tasks[1].answer = "Mulig leje"
        try db.save(tasks[1])
        let store = try AgentTaskStore(path: path.path)
        XCTAssertNil(try store.finishTeam(ticket: ticket, permittedModels: models.filter { $0.key != people[1] }))
        let summary = try XCTUnwrap(store.finishTeam(ticket: ticket, permittedModels: models))
        XCTAssertEqual(summary.owner, source.owner)
        XCTAssertTrue(summary.context.contains("Mulig leje"))
        XCTAssertTrue(summary.context.contains("Mangler dokumentation"))
        XCTAssertFalse(summary.context.contains("firma"))
        XCTAssertFalse(summary.context.contains("privat fil"))
        XCTAssertThrowsError(try store.load(summary.id, owner: people[0]))
        let result = try await PhoneAgentLoop(store: store).run(summary.id, tools: [], model: { prompt, _ in
            XCTAssertTrue(prompt.contains("Mulig leje"))
            return #"{"finish":"Undersøg leje.","evidence":[]}"#
        }, execute: { _, _ in XCTFail("No tools"); throw PhoneAgentError.missing })
        XCTAssertEqual(result.state, .completed)
        try store.delete(result.id)
        XCTAssertNil(try db.finishTeam(ticket: tasks[1].id, permittedModels: models))
    }

    func testTwoTeamsOnSameRevisionResolveOnlyTheirOwnSummaryAndRecheckAccess() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let db = try AgentTaskStore(path: file.path)
        var source = AgentRecord(owner: UUID(), goal: "Opgave", model: "phone")
        source.state = .completed
        source.answer = "Første uddrag. Andet uddrag."
        try db.save(source)
        let first = UUID(), second = UUID()
        let owners: Set<UUID> = [source.owner, first, second]
        let models = Dictionary(uniqueKeysWithValues: owners.map { ($0, "phone") })
        func launch(_ excerpt: String) throws -> [AgentRecord] {
            let tasks = try db.forkReviews(from: source, excerpt: excerpt, mode: .team,
                recipients: [first, second].map { .init(owner: $0, model: "phone") },
                permittedOwners: owners, summaryModel: "phone")
            for var task in tasks {
                task.state = .completed
                task.answer = "Vurdering af \(excerpt)"
                try db.save(task)
            }
            return tasks
        }
        let a = try launch("Første uddrag.")
        let summaryA = try XCTUnwrap(db.finishTeam(ticket: a[0].id, permittedModels: models))
        let b = try launch("Andet uddrag.")
        let pending = try XCTUnwrap(db.reviewReceipts(for: source.id, owner: source.owner).first { $0.id == b[0].id })
        XCTAssertTrue(pending.awaitingTeam)
        XCTAssertNil(pending.teamSummary(in: try db.tasks(), from: source, permittedOwners: owners))
        let summaryB = try XCTUnwrap(db.finishTeam(ticket: b[0].id, permittedModels: models))
        let reopened = try AgentTaskStore(path: file.path)
        let links = try reopened.reviewReceipts(for: source.id, owner: source.owner)
        let records = try reopened.tasks()
        XCTAssertEqual(links.count, 4)
        for link in links {
            let expected = a.contains(where: { $0.id == link.id }) ? summaryA : summaryB
            XCTAssertFalse(link.awaitingTeam)
            XCTAssertEqual(link.teamSummary(in: records, from: source, permittedOwners: owners)?.id, expected.id)
            XCTAssertNil(link.teamSummary(in: records, from: source, permittedOwners: [first, second]))
            XCTAssertNil(link.teamSummary(in: records, from: a[0], permittedOwners: owners))
            XCTAssertThrowsError(try reopened.load(expected.id, owner: link.recipient))
            XCTAssertEqual(link.visibleReview(in: records, from: source, permittedOwners: owners)?.id, link.id)
            XCTAssertNil(link.visibleReview(in: records, from: source, permittedOwners: owners.subtracting([link.recipient])))
            XCTAssertNil(link.visibleReview(in: records, from: a[0], permittedOwners: owners))
        }
        let firstLink = try XCTUnwrap(links.first { $0.id == b[0].id })
        var changed = b[0]
        changed.clarifications = ["Privat rettelse"]
        XCTAssertNil(firstLink.visibleReview(in: [changed], from: source, permittedOwners: owners))
        XCTAssertThrowsError(try reopened.reviewReceipts(for: source.id, owner: first))
        XCTAssertTrue(try reopened.reviewReceipts(for: b[0].id, owner: first).isEmpty)
        try reopened.delete(summaryB.id)
        let remaining = try reopened.reviewReceipts(for: source.id, owner: source.owner)
        XCTAssertEqual(remaining.compactMap { $0.teamSummary(in: records, from: source, permittedOwners: owners)?.id },
                       [summaryA.id, summaryA.id])
    }

    func testRemovingReceiptOrRecipientCancelsOnlyItsIncompleteBatchAcrossReopen() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let db = try AgentTaskStore(path: file.path)
        var source = AgentRecord(owner: UUID(), goal: "Opgave", model: "phone")
        source.state = .completed
        source.answer = "Delt tekst"
        try db.save(source)
        let recipients = [UUID(), UUID()]
        let owners = Set(recipients + [source.owner])
        let models = Dictionary(uniqueKeysWithValues: owners.map { ($0, "phone") })
        func launch() throws -> [AgentRecord] {
            try db.forkReviews(from: source, excerpt: source.answer, mode: .team,
                recipients: recipients.map { .init(owner: $0, model: "phone") },
                permittedOwners: owners, summaryModel: "phone")
        }
        let a = try launch(), b = try launch(), unaffected = try launch()
        try db.forgetReviewReceipt(a[0].id, for: source.id, owner: source.owner)
        try db.delete(b[0].id)
        let reopened = try AgentTaskStore(path: file.path)
        let links = try reopened.reviewReceipts(for: source.id, owner: source.owner)
        XCTAssertEqual(links.count, 4)
        XCTAssertEqual(Set(links.filter(\.awaitingTeam).map(\.id)), Set(unaffected.map(\.id)))
        XCTAssertEqual(try reopened.load(a[0].id, owner: recipients[0]).context, source.answer)
        XCTAssertEqual(try reopened.load(b[1].id, owner: recipients[1]).context, source.answer)
        XCTAssertNil(try reopened.finishTeam(ticket: a[1].id, permittedModels: models))
        XCTAssertNil(try reopened.finishTeam(ticket: b[1].id, permittedModels: models))
    }

    func testPanelRejectsPartialGrantStaleSourceAndEditedQuote() throws {
        let store = try AgentTaskStore()
        var task = AgentRecord(owner: UUID(), goal: "tjek", model: "local")
        task.state = .completed
        task.answer = "Faktisk 200 kr."
        try store.save(task)
        let targets = [AgentTaskStore.ReviewTarget(owner: UUID(), model: "local"), .init(owner: UUID(), model: "local")]
        let allowed = Set(targets.map(\.owner))
        XCTAssertThrowsError(try store.forkReviews(from: task, excerpt: "200", mode: .challenge, recipients: targets, permittedOwners: [targets[0].owner]))
        XCTAssertThrowsError(try store.forkReviews(from: task, excerpt: "500", mode: .decision, recipients: targets, permittedOwners: allowed))
        _ = try store.revise(task.id, owner: task.owner, message: "Tilføj fragt")
        XCTAssertThrowsError(try store.forkReviews(from: task, excerpt: "200", mode: .alternative, recipients: targets, permittedOwners: allowed))
        XCTAssertEqual(try store.tasks().count, 1)
    }

    @MainActor func testMemoryScopeAndActualInputVersion() async throws {
        let store = try AgentTaskStore()
        let id = UUID()
        var task = AgentRecord(owner: id, goal: "Hvad foretrækker jeg?", model: "test")
        task.requiresEvidence = false
        try store.save(task)
        let fact = AgentFact(id: UUID(), taskID: task.id, text: "Jeg foretrækker DKK")
        try store.remember(fact)
        XCTAssertEqual(try store.contextMemories(owner: id, query: "pris"), [fact])
        let record = try await PhoneAgentLoop(store: store).run(task.id, tools: [], model: { prompt, _ in
            XCTAssertTrue(prompt.contains(fact.text))
            return #"{"finish":"DKK","evidence":[]}"#
        }, execute: { _, _ in throw PhoneAgentError.missing })
        XCTAssertEqual(record.memoryInputs?.first?.id, fact.id)
        XCTAssertEqual(record.memoryInputs?.first?.version, fact.created)
        try store.reviseMemory(fact.id, owner: id, text: "EUR", scope: .task, expected: fact)
        XCTAssertTrue(try store.contextMemories(owner: id, query: "EUR", taskID: UUID()).isEmpty)
        let current = try XCTUnwrap(store.contextMemories(owner: id, query: "pris", taskID: task.id).first)
        XCTAssertEqual(current.text, "EUR")
        XCTAssertNotEqual(current.version, fact.version)
        XCTAssertThrowsError(try store.reviseMemory(fact.id, owner: id, text: "SEK", expected: fact))
        XCTAssertThrowsError(try store.reviseMemory(fact.id, owner: UUID(), text: "SEK"))
        try store.reviseMemory(fact.id, owner: id, text: "EUR", scope: .paused)
        XCTAssertTrue(try store.contextMemories(owner: id, query: "EUR", taskID: task.id).isEmpty)
        try store.forget(fact.id)
        XCTAssertTrue(try store.memories(owner: id).isEmpty)
    }

    func testCurrentTaskEvidenceExcludesOlderDeletedUnverifiedAndOtherOwners() {
        let owner = UUID()
        var task = AgentRecord(owner: owner, goal: "Tjek kilder", model: "test")
        let older = AgentReceipt(call: .init(tool: "web_search", input: ""), output: "Tidligere fund", verified: true)
        let current = AgentReceipt(call: .init(tool: "workspace_read", input: ""), output: "Gemt fil", verified: true)
        let removed = AgentReceipt(call: .init(tool: "source_read", input: ""), output: "Fjernet", verified: true)
        let failed = AgentReceipt(call: .init(tool: "mail_read", input: ""), output: "Ikke læst", verified: false)
        let write = AgentReceipt(call: .init(tool: "source_read", input: ""), output: "Ændring", verified: true, changesData: true)
        let discovery = AgentReceipt(call: .init(tool: AgentToolDiscovery.spec.name, input: ""), output: "Muligheder", verified: true)
        task.receipts = [older, current, removed, failed, write, discovery]
        task.revisionReceiptStart = 1
        task.deletedResults = [removed.id]

        XCTAssertEqual(task.evidenceReceipts(owner: owner).map(\.id), [current.id])
        XCTAssertTrue(task.evidenceReceipts(owner: UUID()).isEmpty)
    }

    func testArchiveSearchPrivacyAndDeletion() throws {
        let store = try AgentTaskStore()
        var task = AgentRecord(owner: UUID(), goal: "Mine biler", model: "test")
        task.state = .completed
        task.answer = "Kolding"
        let receipt = AgentReceipt(call: .init(tool: "source_read", input: "a"), output: "Blå Polo", verified: true)
        task.receipts = [receipt]
        try store.save(task)
        XCTAssertTrue(task.matchesJournal("polo BILER", owner: task.owner))
        XCTAssertFalse(task.matchesJournal("polo", owner: UUID()))
        _ = try store.revise(task.id, owner: task.owner, message: "Ret byen til Viborg")
        XCTAssertEqual(try store.versions(task.id, owner: task.owner).first?.answer, "Kolding")
        XCTAssertThrowsError(try store.clearVersions(task.id, owner: UUID()))
        try store.clearVersions(task.id, owner: task.owner)
        XCTAssertTrue(try store.versions(task.id, owner: task.owner).isEmpty)
        task.deletedResults = [receipt.id]
        XCTAssertFalse(task.matchesJournal("polo", owner: task.owner))
    }
}
