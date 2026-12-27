import XCTest
@testable import SweatCaster

@MainActor final class CodeBotTabRevisionTests: XCTestCase {
    private let id = UUID()

    private func tab(_ title: String, _ line: String) -> CodeBotTab {
        CodeBotTab(id: id, page: .init(title: title, summary: "Vejr", html: "<body>\n\(line)</body>"))
    }

    func testChangeRangeIncludesMultilineAndSingleLineInsertions() {
        let old = tab("Før", "1")
        let next = tab("Efter", "2")
        let diff = CodeBotTabComparison(old.page, next.page)
        XCTAssertEqual(diff.summary, "Ændret · titel, kode")
        XCTAssertEqual(diff.firstLine, 2)
        XCTAssertEqual(diff.before, "1")
        XCTAssertEqual(diff.after, "2")
        let extended = tab("Efter", "2🌤")
        let insertion = CodeBotTabComparison(next.page, extended.page)
        XCTAssertEqual(insertion.before, "")
        XCTAssertEqual(insertion.after, "🌤")
        let deletion = CodeBotTabComparison(extended.page, next.page)
        XCTAssertEqual(deletion.before, "🌤")
        XCTAssertEqual(deletion.after, "")
        XCTAssertEqual(CodeBotTabComparison(old.page, old.page).summary, "Ingen ændringer")
    }

    func testLegacyLibraryReopenRollbackDeleteAndScope() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = tab("Original", "1")
        let next = tab("Næste", "2")
        let third = tab("Nyere", "3")
        let unrelated = CodeBotTab(id: UUID(), page: old.page)
        try JSONEncoder().encode([old, unrelated]).write(to: root.appendingPathComponent("code-bot-tabs.json"))
        let library = CodeBotTabLibrary(root: root)
        XCTAssertEqual(library.tabs, [old, unrelated])
        XCTAssertNil(library.previous(for: old))
        try library.keepDraft(next)
        try library.install(next, replacing: old)
        let reopened = CodeBotTabLibrary(root: root)
        XCTAssertEqual(reopened.tabs, [next, unrelated])
        XCTAssertEqual(reopened.previous(for: next), old)
        XCTAssertNil(reopened.previous(for: unrelated))
        XCTAssertNil(reopened.draft)
        XCTAssertThrowsError(try reopened.install(third, replacing: old))
        XCTAssertThrowsError(try reopened.remove(id, expected: old))
        XCTAssertThrowsError(try reopened.forgetPrevious(unrelated, for: next))
        let backup = try JSONEncoder().encode(reopened.tabsForBackup())
        let recovered = try JSONDecoder().decode([CodeBotInstalledTab].self, from: backup)
        XCTAssertEqual(recovered.first?.recovery, old)
        let legacy = try JSONEncoder().encode(reopened.tabs)
        let original = try JSONDecoder().decode([CodeBotInstalledTab].self, from: legacy)
        XCTAssertNil(original.first?.recovery)
        try reopened.restoreSavedTabs(original)
        try reopened.restoreSavedTabs(recovered)
        XCTAssertEqual(reopened.previous(for: next), old)
        try reopened.install(old, replacing: next)
        XCTAssertEqual(reopened.tabs, [old, unrelated])
        XCTAssertEqual(reopened.previous(for: old), next)
        try reopened.install(third, replacing: old)
        XCTAssertEqual(reopened.previous(for: third), old)
        try reopened.forgetPrevious(old, for: third)
        let clean = CodeBotTabLibrary(root: root)
        XCTAssertNil(clean.previous(for: third))
        XCTAssertEqual(clean.tabs, [third, unrelated])
        try clean.install(old, replacing: third)
        try clean.remove(id, expected: old)
        let deleted = CodeBotTabLibrary(root: root)
        XCTAssertEqual(deleted.tabs, [unrelated])
        XCTAssertNil(deleted.previous(for: old))
    }
}
