import Foundation

@main enum AssistantCanvasChecks {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = UUID(), task = UUID()
        typealias Selection = AgentWorkspace.DraftSelection
        let a = Selection(owner: owner, kind: .document, recipe: .compare, first: task, second: nil)
        let pc = Selection(owner: owner, kind: .computer, recipe: .compare, first: task, second: nil)
        precondition(a.attachment(ifUnchanged: a) == .second)
        precondition(pc.attachment(ifUnchanged: pc) == .first)
        precondition(a.attachment(ifUnchanged: pc) == nil)
        precondition(a.attachment(ifUnchanged: .init(owner: UUID(), kind: .document, recipe: .compare, first: task, second: nil)) == nil)
        precondition(a.attachment(ifUnchanged: .init(owner: owner, kind: .document, recipe: .compare, first: UUID(), second: nil)) == nil)
        precondition(!Selection.acceptsStart(importing: true, active: false, count: 15))
        precondition(!Selection.acceptsStart(importing: false, active: false, count: 1201))
        precondition(Selection.acceptsStart(importing: false, active: false, count: 1200))
        let first = AgentWorkspace(botID: owner, root: root)
        let other = AgentWorkspace(botID: UUID(), root: root)
        let saved = try first.saveCanvas(task: task, revision: 1, expected: nil, name: "Budget", text: "200")
        let reopened = AgentWorkspace(botID: owner, root: root)
        let found = try reopened.canvasFile(task: task, revision: 1)
        let hidden = try other.canvasFile(task: task, revision: 1)
        precondition(found == saved && hidden == nil)
        let updated = try first.saveCanvas(task: task, revision: 1, expected: saved, name: "Budget", text: "250")
        precondition(updated.id == saved.id && updated.previous == ["200"])
        do {
            _ = try reopened.saveCanvas(task: task, revision: 1, expected: saved, name: "stale", text: "300")
            fatalError("stale edit")
        } catch AgentWorkspace.CanvasConflict.changed {}
        do {
            try other.removeWorkspaceFile(updated)
            fatalError("wrong owner")
        } catch AgentWorkspace.CanvasConflict.changed {}
        let second = try first.saveCanvas(task: task, revision: 2, expected: nil, name: "Nyt", text: "300")
        let job = try first.enqueue("Kontrollér", kind: .document, inputFileID: updated.id)
        do {
            try first.removeWorkspaceFile(updated)
            fatalError("busy")
        } catch AgentWorkspace.CanvasConflict.busy {}
        try first.update(job.id) { $0.state = .completed }
        try first.removeWorkspaceFile(updated)
        let preserved = try reopened.load()
        precondition(preserved.files == [second])
        let renewed = try first.saveCanvas(task: task, revision: 1, expected: nil, name: "Igen", text: "300")
        precondition(renewed.id != saved.id)
        let note = "🎸 Ét tilbud. Ét tilbud."
        let choice = WorkspaceExcerpt(note, range: note.range(of: "Ét", options: .backwards)!)!
        precondition(choice.preview("To", in: note)?.document == "🎸 Ét tilbud. To tilbud.")
        precondition(choice.preview("To", in: note + "!") == nil)
        precondition(choice.reviewQuote(in: note) == "Ét")
        precondition(choice.reviewQuote(in: "Et andet svar") == nil)
        let passage = "Intro\r\n  \n💻 Linje 3\nLinje 4\n  \nSlut"
        let excerpt = WorkspaceExcerpt(passage, range: passage.range(of: "  \n💻 Linje 3\nLinje 4\n  \n")!)!
        precondition(excerpt.lines == 3...4)
        precondition(excerpt.reviewQuote(in: passage) == "💻 Linje 3\nLinje 4")
        let insertion = WorkspaceExcerpt.Difference(from: "👩‍💻 tilbud", to: "👩‍💻 to tilbud")
        precondition(insertion.removed.isEmpty && insertion.inserted == "to ")
        let change = WorkspaceExcerpt.Difference(from: "🎸 Ét tilbud", to: "🎸 To tilbud")
        precondition(change.removed == "Ét" && change.inserted == "To")
        let digits = WorkspaceExcerpt.Difference(from: "40 kr.", to: "60 kr.")
        precondition(digits.removed == "40" && digits.inserted == "60")
        let more = WorkspaceExcerpt.Difference(from: "40", to: "140")
        precondition(more.removed == "40" && more.inserted == "140")
        let table = "| Post | Pris (DKK) |\n| --- | --- |\n| Vare | 230,50 |\n| Fragt | 40 kr. |\n| I alt | 270,50 |"
        let edit = WorkspaceExcerpt(table, range: table.range(of: "40")!)!
        let preview = edit.preview("60", in: table)!
        let undo = WorkspaceExcerpt.Undo(edit, preview: preview)
        precondition(undo.restore(in: preview.document) == table)
        precondition(undo.restore(in: preview.document + "\nMin egen rettelse.") == nil)
        precondition(preview.total == "270,50 → 290,5 DKK" && preview.document.contains("60 kr."))
        let staleSum = table.replacingOccurrences(of: "270,50", with: "280")
        precondition(WorkspaceExcerpt(staleSum, range: staleSum.range(of: "40")!)!.preview("60", in: staleSum)?.total == nil)
        precondition(WorkspaceExcerpt.decodeSuggestion(#"{"text":"Hej"}"#) == "Hej")
        precondition(WorkspaceExcerpt.decodeSuggestion(#"{"text":"Hej","action":"send"}"#) == nil)
        print("Canvas passed: reopen, isolation, versions, stale writes, busy, scoped deletion and recreate")
    }
}
