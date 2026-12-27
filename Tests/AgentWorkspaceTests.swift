import Foundation
import XCTest
@testable import SweatCaster

final class AgentWorkspaceTests: XCTestCase {
    func testGroupedExcerptsStayWithTheirOwnerAndRefreshAfterEdit() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = UUID()
        let store = AgentWorkspace(botID: owner, root: root)
        let first = try store.addFile(name: "Første", text: "Kort tekst")
        let second = try store.addFile(name: "Anden", text: String(repeating: "ø", count: 10_000) + "privat")
        let reader = AgentWorkspace.ReadSession(store)
        async let a = reader.excerpt(owner: owner, id: first.id)
        async let b = reader.excerpt(owner: owner, id: second.id)
        let (one, two) = try await (a, b)
        XCTAssertEqual(one, "Fil \(first.id) · Første\nKort tekst")
        XCTAssertTrue(two?.contains("[Uddrag") == true)
        XCTAssertFalse(two?.contains("privat") == true)
        do {
            _ = try await reader.excerpt(owner: UUID(), id: first.id)
            XCTFail("En anden bot må ikke læse filen")
        } catch AgentWorkspace.Failure.invalid {}
        try store.edit { $0.files.removeAll() }
        let removed = try await reader.excerpt(owner: owner, id: first.id)
        XCTAssertNil(removed)
    }

    func testBrowserRetryKeepsSavedJobIdentityAndLeavesOtherJobsAlone() throws {
        try withStore { store in
            let original = try store.beginBrowser("Se åbningstiderne")
            let other = try store.beginBrowser("Læs programmet")
            XCTAssertEqual(original.state, .running)
            XCTAssertThrowsError(try store.beginBrowser(original.prompt, retrying: original.id))
            try store.update(original.id) { $0.state = .paused }
            XCTAssertThrowsError(try store.beginBrowser("Forkert opgave", retrying: original.id))
            let retry = try store.beginBrowser(original.prompt, retrying: original.id)
            XCTAssertEqual(retry.id, original.id)
            XCTAssertEqual(retry.created.timeIntervalSinceReferenceDate, original.created.timeIntervalSinceReferenceDate, accuracy: 0.001)
            XCTAssertEqual(retry.state, .running)
            XCTAssertEqual(try store.load().jobs.map(\.id), [original.id, other.id])
        }
    }

    func testBrowserRetryDoesNotOverwriteACompletedOrCancelledJob() throws {
        try withStore { store in
            let complete = try store.beginBrowser("Se siden")
            try store.complete(complete.id, text: "Resultat", name: "Browser.md")
            let cancelled = try store.beginBrowser("Åbn siden")
            try store.update(cancelled.id) { $0.state = .cancelled }
            let before = try store.load()
            XCTAssertThrowsError(try store.beginBrowser(complete.prompt, retrying: complete.id))
            XCTAssertThrowsError(try store.beginBrowser(cancelled.prompt, retrying: cancelled.id))
            XCTAssertThrowsError(try store.beginBrowser("En anden opgave", retrying: UUID()))
            XCTAssertEqual(try store.load(), before)
        }
    }

    func testOpeningWorkspaceKeepsAnExistingLiveBrowserJobButRecoversInterruptedJobs() throws {
        try withStore { store in
            let live = try store.enqueue("Søg i browseren", kind: .browser)
            let interrupted = try store.enqueue("Tidligere browser", kind: .browser)
            for id in [live.id, interrupted.id] { try store.update(id) { $0.state = .running } }
            try store.recover(preserving: [live.id])
            let jobs = try store.load().jobs
            XCTAssertEqual(jobs.first { $0.id == live.id }?.state, .running)
            XCTAssertEqual(jobs.first { $0.id == interrupted.id }?.state, .paused)
            XCTAssertNil(AgentWorkspace.nextComputerJob(jobs, after: nil, connectedPC: nil))
        }
    }
    func testComputerScreenIgnoresAnotherRunAndLateFramesAfterStop() {
        var screen = AgentComputerScreen(title: "Adam", phase: .running)
        let currentID = screen.id
        screen.receive(["id": UUID().uuidString, "phase": "running", "text": "En anden agents tekst"])
        XCTAssertTrue(screen.text.isEmpty)
        screen.receive(["id": currentID, "phase": "running", "text": "Mit aktuelle resultat"])
        XCTAssertEqual(screen.text, "Mit aktuelle resultat")
        screen.phase = .stopped
        screen.receive(["id": currentID, "phase": "completed", "text": "For sent"])
        XCTAssertEqual(screen.text, "Mit aktuelle resultat")
        XCTAssertEqual(screen.phase, .stopped)
    }

    func testComputerScreenIsBoundedAndStripsGuestTerminalControlCharacters() {
        let raw = "\u{001B}[31mRød\u{001B}[0m\r\næble\u{0000}"
        XCTAssertEqual(AgentComputerScreen.visibleText(raw), "Rød\næble")
        var screen = AgentComputerScreen(phase: .running)
        screen.receive(["id": screen.id, "phase": "running", "text": String(repeating: "æ", count: 20_000), "error": String(repeating: "x", count: 2_000)])
        XCTAssertEqual(screen.text.count, 16_000)
        XCTAssertEqual(screen.error.count, 1_024)
        var other = AgentComputerScreen(phase: .running)
        other.receive(["id": other.id, "phase": "completed", "text": "Anden fil"])
        XCTAssertEqual(screen.phase, .running)
        XCTAssertEqual(other.text, "Anden fil")
    }

    func testPendingComputerJobsRotateWithoutBlockingLaterReceipt() {
        var first = AgentWorkspace.Job(id: UUID(), kind: .computer, prompt: "Stadig i gang", created: .now)
        first.state = .checking; first.submitted = true; first.pcID = "min-pc"
        var second = AgentWorkspace.Job(id: UUID(), kind: .computer, prompt: "Har et færdigt resultat", created: .now)
        second.state = .checking; second.submitted = true; second.pcID = "min-pc"
        let jobs = [first, second]
        let initial = AgentWorkspace.nextComputerJob(jobs, after: nil, connectedPC: "min-pc")
        XCTAssertEqual(initial?.id, first.id)
        // The first job can remain pending indefinitely; the next poll must
        // check the second instead of repeatedly selecting the first.
        let next = AgentWorkspace.nextComputerJob(jobs, after: initial?.id, connectedPC: "min-pc")
        XCTAssertEqual(next?.id, second.id)
        XCTAssertEqual(AgentWorkspace.nextComputerJob(jobs, after: next?.id, connectedPC: "min-pc")?.id, first.id)
        XCTAssertEqual(jobs, [first, second])
    }
    func testComputerPollingSkipsOtherTargetsAndFinishedJobs() {
        var wrongPC = AgentWorkspace.Job(id: UUID(), kind: .computer, prompt: "Anden PC", created: .now)
        wrongPC.state = .waitingForPC; wrongPC.pcID = "anden"
        var finished = AgentWorkspace.Job(id: UUID(), kind: .computer, prompt: "Færdig", created: .now)
        finished.state = .completed
        var selected = AgentWorkspace.Job(id: UUID(), kind: .computer, prompt: "Min PC", created: .now)
        selected.state = .waitingForPC; selected.pcID = "min-pc"
        let jobs = [wrongPC, finished, selected]
        XCTAssertEqual(AgentWorkspace.nextComputerJob(jobs, after: nil, connectedPC: "min-pc")?.id, selected.id)
        XCTAssertNil(AgentWorkspace.nextComputerJob(jobs, after: selected.id, connectedPC: "ukendt"))
        XCTAssertNil(AgentWorkspace.nextComputerJob(jobs, after: nil, connectedPC: nil))
        XCTAssertEqual(AgentWorkspace.nextComputerJob(jobs, after: UUID(), connectedPC: "min-pc")?.id, selected.id)
    }
    func testDocumentRetryKeepsOriginalInputAfterFileIsEditedAndRemoved() throws {
        try withStore { store in
            let file = try store.addFile(name: "Noter.md", text: "Første udgave")
            let job = try store.enqueue("Opsummér noterne", kind: .document, inputFileID: file.id)
            let original = try store.inputText(for: job)
            XCTAssertTrue(original.contains("Første udgave"))
            try store.update(job.id) { $0.inputSnapshot = original; $0.state = .paused }

            try store.revise(file.id, text: "Ændret udgave")
            let resumed = try XCTUnwrap(try store.load().jobs.first)
            XCTAssertEqual(try store.inputText(for: resumed), original)
            XCTAssertTrue(try store.inputText(for: job).contains("Ændret udgave"))

            try store.edit { $0.files.removeAll { $0.id == file.id } }
            XCTAssertEqual(try store.inputText(for: resumed), original)
            XCTAssertThrowsError(try store.inputText(for: job))
        }
    }
    private func withStore(_ test: (AgentWorkspace) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try test(AgentWorkspace(botID: UUID(), root: root))
    }
    func testHandingOffCodeResultUsesSavedFileEvenAfterRepeatedCompletion() throws {
        try withStore { store in
            let job = try store.enqueue("Læg beløb sammen", kind: .localCode)
            let saved = try XCTUnwrap(store.complete(job.id, text: "42", name: "Sum.txt"))
            let repeated = try store.complete(job.id, text: "0", name: "Forkert.txt")
            XCTAssertEqual(saved.text, "42")
            XCTAssertEqual(repeated, saved)
            XCTAssertEqual(try store.load().files, [saved])
            let stopped = try store.enqueue("Ny beregning", kind: .localCode)
            try store.update(stopped.id) { $0.state = .cancelled }
            XCTAssertNil(try store.complete(stopped.id, text: "For sent", name: "Svar.txt"))
        }
    }
    func testAgentsNeverShareFilesOrJobs() throws {
        try withStore { store in
            _ = try store.addFile(name: "../../note.txt", text: "Kun Adam")
            _ = try store.enqueue("Skriv en pakkeliste", kind: .document)
            let other = AgentWorkspace(botID: UUID(), root: store.root)
            XCTAssertEqual(try other.load(), .init())
            XCTAssertEqual(try store.load().files.first?.text, "Kun Adam")
            XCTAssertFalse(FileManager.default.fileExists(atPath: store.root.deletingLastPathComponent().appendingPathComponent("note.txt").path))
        }
    }
    func testInterruptedReadsResumeButUnknownWritesMustBeChecked() throws {
        try withStore { store in
            let local = try store.enqueue("Lav et dokument", kind: .document)
            let pc = try store.enqueue("Udfør på PC", kind: .computer)
            try store.update(local.id) { $0.state = .running }
            try store.update(pc.id) { $0.state = .running; $0.submitted = true }
            try store.recover()
            XCTAssertEqual(try store.load().jobs.map(\.state), [.paused, .checking])
        }
    }
    func testCompletionAndFileCommitAreIdempotent() throws {
        try withStore { store in
            let job = try store.enqueue("Lav en note", kind: .document)
            try store.complete(job.id, text: "Første resultat", name: "Note.md")
            try store.complete(job.id, text: "Dublet", name: "Anden.md")
            let saved = try store.load()
            XCTAssertEqual(saved.files.count, 1)
            XCTAssertEqual(saved.files[0].text, "Første resultat")
            XCTAssertEqual(saved.jobs[0].fileID, saved.files[0].id)
            XCTAssertEqual(saved.jobs[0].state, .completed)
        }
    }
    func testFailedSaveLeavesPreviousJournalAndVersionHistoryIntact() throws {
        try withStore { store in
            let file = try store.addFile(name: "Note", text: "En")
            try store.revise(file.id, text: "To")
            let before = try store.load()
            XCTAssertThrowsError(try store.revise(file.id, text: String(repeating: "x", count: 80_001)))
            XCTAssertEqual(try store.load(), before)
            XCTAssertEqual(before.files[0].previous, ["En"])
        }
    }
    func testShortcutEscapesInputAndRequiresSingleUseMatchingCallback() throws {
        try withStore { store in
            let shortcut = AgentWorkspace.Shortcut(id: UUID(), name: "Lys & musik", purpose: "Hjem")
            let job = try store.enqueue("Start", kind: .shortcut, shortcut: shortcut, input: "a&x-error=evil? #æ")
            let url = try XCTUnwrap(AgentShortcutBridge.launchURL(job: job, botID: store.botID))
            let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            XCTAssertEqual(items.first { $0.name == "text" }?.value, "a&x-error=evil? #æ")
            var callback = try XCTUnwrap(URLComponents(string: try XCTUnwrap(items.first { $0.name == "x-success" }?.value)))
            callback.queryItems?.append(.init(name: "result", value: "Klar"))
            XCTAssertFalse(try AgentShortcutBridge.receive(try XCTUnwrap(callback.url), root: store.root))
            try store.update(job.id) { $0.submitted = true; $0.state = .checking }
            XCTAssertTrue(try AgentShortcutBridge.receive(try XCTUnwrap(callback.url), root: store.root))
            XCTAssertFalse(try AgentShortcutBridge.receive(try XCTUnwrap(callback.url), root: store.root))
            XCTAssertEqual(try store.load().jobs[0].state, .completed)
            XCTAssertTrue(try store.load().jobs[0].result.contains("Genveje meldte"))
        }
    }
    func testShortcutRejectsForgedAndDuplicateToken() throws {
        try withStore { store in
            let shortcut = AgentWorkspace.Shortcut(id: UUID(), name: "Test", purpose: "")
            let job = try store.enqueue("Test", kind: .shortcut, shortcut: shortcut)
            try store.update(job.id) { $0.state = .checking; $0.submitted = true }
            let fake = URL(string: "fadedai://agent-shortcut?agent=\(store.botID)&job=\(job.id)&token=\(UUID())&outcome=success")!
            XCTAssertFalse(try AgentShortcutBridge.receive(fake, root: store.root))
            let duplicate = URL(string: fake.absoluteString + "&token=\(job.callbackToken!)")!
            XCTAssertFalse(try AgentShortcutBridge.receive(duplicate, root: store.root))
            XCTAssertEqual(try store.load().jobs[0].state, .checking)
        }
    }
    func testCommandsAreExplicitAndDoNotCatchOrdinaryConversation() {
        XCTAssertEqual(AgentWorkspace.command("lav et dokument: en pakkeliste")?.kind, .document)
        XCTAssertEqual(AgentWorkspace.command("kør genvej: Lys | stue")?.input, "Lys | stue")
        XCTAssertNotNil(AgentWorkspace.command("vis dine filer"))
        XCTAssertNil(AgentWorkspace.command("Hvad er et dokument?"))
        XCTAssertNil(AgentWorkspace.command("lav et dokument: "))
        XCTAssertEqual(AgentWorkspace.directTask("Lav et dokument om min ferie")?.input, "min ferie")
        XCTAssertEqual(AgentWorkspace.directTask("Undersøg og gem danske cykelruter")?.kind, .research)
        XCTAssertNil(AgentWorkspace.directTask("Hvad kan du skrive om min ferie?"))
        XCTAssertNil(AgentWorkspace.directTask("arbejd på pc: skriv en rapport"))
    }

    func testComparisonRequiresTwoFilesOwnedByThisAgent() throws {
        try withStore { store in
            let first = try store.addFile(name: "A", text: "Før")
            let other = AgentWorkspace(botID: UUID(), root: store.root)
            let foreign = try other.addFile(name: "B", text: "Privat")
            XCTAssertThrowsError(try store.enqueue("Sammenlign", kind: .document, inputFileID: first.id,
                                                   recipe: .compare, secondFileID: first.id))
            XCTAssertThrowsError(try store.enqueue("Sammenlign", kind: .document, inputFileID: first.id,
                                                   recipe: .compare, secondFileID: foreign.id))
            XCTAssertTrue(try store.load().jobs.isEmpty)
            let second = try store.addFile(name: "B", text: "Efter")
            let job = try store.enqueue("Sammenlign", kind: .document, inputFileID: first.id,
                                        recipe: .compare, secondFileID: second.id)
            XCTAssertEqual(try store.load().jobs.first, job)
        }
    }

    func testDeadlineDraftAndItsEvidenceSurviveAfterOriginalFileChanges() throws {
        try withStore { store in
            let draft = AgentWorkspace.Deadline(id: UUID(), citation: "Brev, side 3", quote: "Frist 20.12.2026",
                                                day: "2026-12-20", time: nil)
            let file = AgentWorkspace.File(id: UUID(), name: "Brev", text: draft.quote, updated: .now, deadlines: [draft])
            let job = try store.enqueue("Find frist", kind: .document, inputFileID: file.id,
                                        recipe: .deadlines, importedFile: file)
            XCTAssertEqual(try store.load().files, [file])
            try store.update(job.id) { $0.inputSnapshot = draft.citation + ": " + draft.quote }
            _ = try store.complete(job.id, text: draft.quote, name: "Frist.md", reminders: [draft])
            try store.revise(file.id, text: "Ny tekst")
            let updated = try store.load()
            XCTAssertNil(updated.files.first { $0.id == file.id }?.deadlines)
            XCTAssertEqual(updated.jobs.first?.reminders, [draft])
            XCTAssertTrue(updated.jobs.first?.inputSnapshot?.contains("side 3") == true)
        }
    }
    func testLinuxSourcesSurviveRestartAndRetryAndKeepCompletedFile() throws {
        try withStore { store in
            let source = AgentWorkspace.CodeFile(id: UUID(), name: "../andet navn", text: "æbler")
            let id = try store.beginCode(resuming: nil, name: "Frugt", code: "cat file-1.txt", input: "", linux: true, files: [source])
            XCTAssertThrowsError(try store.beginCode(resuming: id, name: "Samtidig", code: "true", input: "", linux: true, files: []))
            try store.recover()
            let saved = try XCTUnwrap(store.load().jobs.first)
            XCTAssertEqual(saved.state, .paused)
            XCTAssertEqual(saved.localFiles, [source])
            XCTAssertTrue(AgentWorkReview.input(saved).contains(source.text))
            XCTAssertThrowsError(try store.beginCode(resuming: id, name: "Skift", code: "true", input: "", linux: false, files: []))
            XCTAssertEqual(try store.beginCode(resuming: id, name: "Nyt navn", code: "cat", input: "pærer", linux: true, files: []), id)
            _ = try store.complete(id, text: "pærer", name: "Frugt.txt")
            XCTAssertNotEqual(try store.beginCode(resuming: id, name: "Frugt", code: "cat", input: "", linux: true, files: []), id)
            XCTAssertThrowsError(try store.beginCode(resuming: nil, name: "Stor", code: "cat", input: String(repeating: "ø", count: 80000), linux: true, files: [source]))
            XCTAssertEqual(try store.load().jobs.count, 2)
            XCTAssertEqual(try store.load().files.first?.text, "pærer")
        }
    }
    func testFileContextFitsPCByteLimitAndCannotBorrowAnotherAgentsFile() throws {
        let text = String(repeating: "🇩🇰 Æble ", count: 2_000)
        let clipped = AgentWorkspace.excerpt(text, maximumBytes: 6_000)
        XCTAssertLessThanOrEqual(clipped.utf8.count, 6_000)
        XCTAssertTrue(text.hasPrefix(clipped))
        XCTAssertFalse(clipped.contains("�"))
        try withStore { store in
            XCTAssertThrowsError(try store.enqueue("Brug filen", kind: .document, inputFileID: UUID()))
            let file = try store.addFile(name: "Min note", text: "En tekst")
            let job = try store.enqueue("Brug filen", kind: .document, inputFileID: file.id)
            XCTAssertEqual(job.inputFileID, file.id)
        }
    }
}

extension AgentWorkspaceTests {
    func testChatJournalDecodesOldDataAndCommitsOnlyOneNoteAfterResume() throws {
        let old = try JSONDecoder().decode(AgentWorkspace.Snapshot.self,
            from: Data(#"{"files":[],"jobs":[],"shortcuts":[]}"#.utf8))
        XCTAssertNil(old.assistantRuns)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = UUID()
        let storage = AgentWorkspace(botID: owner, root: root)
        let request = "Saml kilderne og gem et notat."
        let id = try storage.beginAssistantRun(request: request)
        try storage.checkpointAssistantRun(id, step: .readSources)
        try storage.pauseAssistantRun(id)
        let reopened = AgentWorkspace(botID: owner, root: root)
        XCTAssertEqual(try reopened.load().assistantRuns?.first?.phase, .paused)
        XCTAssertEqual(try reopened.beginAssistantRun(request: request, resuming: id), id)
        try reopened.checkpointAssistantRun(id, step: .foundFiles)
        XCTAssertEqual(try reopened.load().assistantRuns?.first?.step, .readSources)
        let first = try reopened.completeAssistantNote(id, text: "Resultat")
        let replay = try reopened.completeAssistantNote(id, text: "Skal ikke overskrive.")
        XCTAssertEqual(first, replay)
        XCTAssertEqual(try reopened.load().files.count, 1)
        XCTAssertThrowsError(try reopened.beginAssistantRun(request: request, resuming: id))
    }
}
