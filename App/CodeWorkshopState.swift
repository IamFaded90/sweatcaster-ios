import Foundation

struct CodeWorkshopFile: Codable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let original: String
    var text: String

    var isEdited: Bool { !original.utf8.elementsEqual(text.utf8) }
}

struct CodeWorkshopProject: Codable, Identifiable, Sendable {
    var copiedTab: UUID? = nil
    let id: UUID
    let name: String
    var files: [CodeWorkshopFile] = []
    var tabs: [UUID] = []
    var active: UUID?
}

struct CodeWorkshopState: Codable, Sendable {
    enum Failure: LocalizedError {
        case invalidName, duplicateName, invalidSelection, limit, unreadable, versionChanged

        var errorDescription: String? {
            switch self {
            case .invalidName: "Brug et navn uden skråstreger, punktmapper eller kontroltegn."
            case .duplicateName: "Projektet eller filen findes allerede."
            case .invalidSelection: "Projektet eller filen er ikke længere åben."
            case .limit: "Projektet eller filen overskrider pladsgrænsen."
            case .versionChanged: "Projekterne er ændret et andet sted. Kopiér dit udkast, før du åbner værkstedet igen."
            case .unreadable: "Gemte projekter kunne ikke læses. Intet er overskrevet."
            }
        }
    }

    static let maxFileBytes = 65_536
    static let maxFiles = 24
    static let maxProjects = 12
    static let maxContentBytes = 1_500_000
    var revision: UUID?
    var projects: [CodeWorkshopProject] = []
    var activeProject: UUID?

    static func checkedName(_ input: String) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", name.utf8.count <= 100,
              !name.contains("/"), !name.contains("\\"),
              name.rangeOfCharacter(from: .controlCharacters) == nil else { throw Failure.invalidName }
        return name
    }

    func project(_ id: UUID) -> CodeWorkshopProject? { projects.first { $0.id == id } }

    mutating func createProject(named input: String) throws {
        let name = try Self.checkedName(input)
        guard projects.count < Self.maxProjects else { throw Failure.limit }
        guard !projects.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw Failure.duplicateName
        }
        let project = CodeWorkshopProject(id: UUID(), name: name)
        projects.append(project)
        activeProject = project.id
    }

    mutating func openTabCopy(id: UUID, name: String, html: String) throws {
        if let existing = projects.first(where: { $0.copiedTab == id }) {
            try selectProject(existing.id)
            return
        }
        let usable = name.unicodeScalars.prefix(20).map { scalar in
            scalar == "/" || scalar == "\\" || CharacterSet.controlCharacters.contains(scalar) ? " " : String(scalar)
        }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (usable.isEmpty ? "Webfane" : usable) + " (fanekopi)"
        var unique = title
        var ordinal = 2
        while projects.contains(where: { $0.name.caseInsensitiveCompare(unique) == .orderedSame }) {
            unique = title + " " + String(ordinal)
            ordinal += 1
        }
        var next = self
        try next.createProject(named: unique)
        guard let project = next.activeProject, let index = next.projects.firstIndex(where: { $0.id == project })
        else { throw Failure.invalidSelection }
        next.projects[index].copiedTab = id
        try next.addFile(named: "index.html", text: html, to: project)
        self = next
    }

    mutating func removeProject(_ id: UUID) throws {
        let index = try projectIndex(id)
        projects.remove(at: index)
        activeProject = projects.first?.id
    }

    mutating func selectProject(_ id: UUID) throws {
        guard project(id) != nil else { throw Failure.invalidSelection }
        activeProject = id
    }

    mutating func addFile(named input: String, text: String, to id: UUID) throws {
        let index = try projectIndex(id)
        let name = try Self.checkedName(input)
        guard projects[index].files.count < Self.maxFiles,
              text.utf8.count <= Self.maxFileBytes,
              2 * text.utf8.count <= Self.maxContentBytes - contentBytes else { throw Failure.limit }
        guard !projects[index].files.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw Failure.duplicateName
        }
        let file = CodeWorkshopFile(id: UUID(), name: name, original: text, text: text)
        projects[index].files.append(file)
        try open(file.id, in: id)
    }

    mutating func open(_ file: UUID, in project: UUID) throws {
        let index = try projectIndex(project)
        guard projects[index].files.contains(where: { $0.id == file }) else { throw Failure.invalidSelection }
        if !projects[index].tabs.contains(file) { projects[index].tabs.append(file) }
        projects[index].active = file
    }

    mutating func close(_ file: UUID, in project: UUID) throws {
        let index = try projectIndex(project)
        guard let position = projects[index].tabs.firstIndex(of: file) else { throw Failure.invalidSelection }
        projects[index].tabs.remove(at: position)
        if projects[index].active == file {
            let tabs = projects[index].tabs
            projects[index].active = tabs.isEmpty ? nil : tabs[min(position, tabs.count - 1)]
        }
    }

    mutating func edit(_ text: String, file: UUID, in project: UUID) throws {
        let index = try projectIndex(project)
        guard projects[index].active == file,
              let fileIndex = projects[index].files.firstIndex(where: { $0.id == file }) else {
            throw Failure.invalidSelection
        }
        guard text.utf8.count <= Self.maxFileBytes,
              text.utf8.count <= Self.maxContentBytes - contentBytes + projects[index].files[fileIndex].text.utf8.count
        else { throw Failure.limit }
        projects[index].files[fileIndex].text = text
    }

    func validate() throws {
        guard projects.count <= Self.maxProjects, contentBytes <= Self.maxContentBytes,
              Set(projects.map(\.id)).count == projects.count,
              Set(projects.compactMap(\.copiedTab)).count == projects.compactMap(\.copiedTab).count,
              Set(projects.map { $0.name.lowercased() }).count == projects.count,
              activeProject.map({ project($0) != nil }) ?? projects.isEmpty else { throw Failure.unreadable }
        for project in projects {
            let ids = Set(project.files.map(\.id))
            guard (try? Self.checkedName(project.name)) == project.name, project.files.count <= Self.maxFiles,
                  ids.count == project.files.count, Set(project.tabs).isSubset(of: ids),
                  Set(project.files.map { $0.name.lowercased() }).count == project.files.count,
                  Set(project.tabs).count == project.tabs.count,
                  project.active.map({ project.tabs.contains($0) }) ?? project.tabs.isEmpty,
                  project.files.allSatisfy({
                      (try? Self.checkedName($0.name)) == $0.name &&
                      $0.text.utf8.count <= Self.maxFileBytes && $0.original.utf8.count <= Self.maxFileBytes
                  }) else { throw Failure.unreadable }
        }
    }

    private var contentBytes: Int {
        projects.flatMap(\.files).reduce(0) { $0 + $1.original.utf8.count + $1.text.utf8.count }
    }

    private func projectIndex(_ id: UUID) throws -> Int {
        guard activeProject == id, let index = projects.firstIndex(where: { $0.id == id }) else {
            throw Failure.invalidSelection
        }
        return index
    }
}
// Adapted from h3pdesign/Neon-Vision-Editor f9300d112588091e455e5fa7c77f2cefd19e90ae,
// Neon Vision Editor/Core/DocumentDiff.swift, Apache-2.0. See docs/NEON-VISION-EDITOR-LICENSE.txt.
// FadedAI changes: project-specific names, byte-exact matching, LF byte splitting, and tighter bounds.

struct CodeWorkshopDiff: Sendable {
    enum RowKind: Sendable {
        case equal
        case removed
        case inserted
        case changed
    }

    struct Row: Identifiable, Sendable {
        let id: Int
        let leftLineNumber: Int?
        let rightLineNumber: Int?
        let leftText: String
        let rightText: String
        let kind: RowKind

        nonisolated var isChanged: Bool {
            if case .equal = kind { return false }
            return true
        }
    }

    struct Hunk: Identifiable, Sendable {
        let id: Int
        let startRowID: Int
        let rowCount: Int

        var accessibilityLabel: String {
            "Change \(id + 1), \(rowCount) \(rowCount == 1 ? "row" : "rows")"
        }
    }

    let rows: [Row]
    let hunks: [Hunk]
}

enum CodeWorkshopDiffBuilder {
    private enum Operation {
        case equal(String)
        case remove(String)
        case insert(String)
    }

    nonisolated private static let maxDynamicProgrammingCells = 300_000

    nonisolated static func build(leftContent: String, rightContent: String) -> CodeWorkshopDiff? {
        guard leftContent.utf8.count <= CodeWorkshopState.maxFileBytes,
              rightContent.utf8.count <= CodeWorkshopState.maxFileBytes,
              leftContent.utf8.lazy.filter({ $0 == 10 }).prefix(2_401).count <= 2_400,
              rightContent.utf8.lazy.filter({ $0 == 10 }).prefix(2_401).count <= 2_400 else { return nil }
        let leftLines = splitLines(leftContent)
        let rightLines = splitLines(rightContent)
        let operations = diffOperations(leftLines: leftLines, rightLines: rightLines)
        let rows = rows(from: operations)
        return CodeWorkshopDiff(rows: rows, hunks: hunks(from: rows))
    }

    nonisolated private static func splitLines(_ content: String) -> [String] {
        if content.isEmpty { return [] }
        return content.utf8.split(separator: 10, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
    }

    nonisolated private static func diffOperations(leftLines: [String], rightLines: [String]) -> [Operation] {
        var prefixCount = 0
        let sharedPrefixLimit = min(leftLines.count, rightLines.count)
        while prefixCount < sharedPrefixLimit && leftLines[prefixCount].utf8.elementsEqual(rightLines[prefixCount].utf8) {
            prefixCount += 1
        }

        var suffixCount = 0
        while suffixCount < leftLines.count - prefixCount &&
            suffixCount < rightLines.count - prefixCount &&
            leftLines[leftLines.count - 1 - suffixCount].utf8.elementsEqual(rightLines[rightLines.count - 1 - suffixCount].utf8) {
            suffixCount += 1
        }

        var operations: [Operation] = leftLines.prefix(prefixCount).map(Operation.equal)
        let leftMiddle = Array(leftLines[prefixCount..<(leftLines.count - suffixCount)])
        let rightMiddle = Array(rightLines[prefixCount..<(rightLines.count - suffixCount)])
        operations.append(contentsOf: middleOperations(leftLines: leftMiddle, rightLines: rightMiddle))
        operations.append(contentsOf: leftLines.suffix(suffixCount).map(Operation.equal))
        return operations
    }

    nonisolated private static func middleOperations(leftLines: [String], rightLines: [String]) -> [Operation] {
        guard !leftLines.isEmpty else { return rightLines.map(Operation.insert) }
        guard !rightLines.isEmpty else { return leftLines.map(Operation.remove) }

        let cellCount = leftLines.count * rightLines.count
        guard cellCount <= maxDynamicProgrammingCells else {
            return leftLines.map(Operation.remove) + rightLines.map(Operation.insert)
        }

        let columns = rightLines.count + 1
        var table = Array(repeating: 0, count: (leftLines.count + 1) * columns)

        for leftIndex in stride(from: leftLines.count - 1, through: 0, by: -1) {
            if Task.isCancelled { return [] }
            for rightIndex in stride(from: rightLines.count - 1, through: 0, by: -1) {
                let offset = leftIndex * columns + rightIndex
                if leftLines[leftIndex].utf8.elementsEqual(rightLines[rightIndex].utf8) {
                    table[offset] = table[(leftIndex + 1) * columns + rightIndex + 1] + 1
                } else {
                    table[offset] = max(
                        table[(leftIndex + 1) * columns + rightIndex],
                        table[leftIndex * columns + rightIndex + 1]
                    )
                }
            }
        }

        var operations: [Operation] = []
        var leftIndex = 0
        var rightIndex = 0
        while leftIndex < leftLines.count && rightIndex < rightLines.count {
            if leftLines[leftIndex].utf8.elementsEqual(rightLines[rightIndex].utf8) {
                operations.append(.equal(leftLines[leftIndex]))
                leftIndex += 1
                rightIndex += 1
            } else if table[(leftIndex + 1) * columns + rightIndex] >= table[leftIndex * columns + rightIndex + 1] {
                operations.append(.remove(leftLines[leftIndex]))
                leftIndex += 1
            } else {
                operations.append(.insert(rightLines[rightIndex]))
                rightIndex += 1
            }
        }
        while leftIndex < leftLines.count {
            operations.append(.remove(leftLines[leftIndex]))
            leftIndex += 1
        }
        while rightIndex < rightLines.count {
            operations.append(.insert(rightLines[rightIndex]))
            rightIndex += 1
        }
        return operations
    }

    nonisolated private static func rows(from operations: [Operation]) -> [CodeWorkshopDiff.Row] {
        var rows: [CodeWorkshopDiff.Row] = []
        var leftLineNumber = 1
        var rightLineNumber = 1
        var index = 0

        func appendEqual(_ text: String) {
            rows.append(
                CodeWorkshopDiff.Row(
                    id: rows.count,
                    leftLineNumber: leftLineNumber,
                    rightLineNumber: rightLineNumber,
                    leftText: text,
                    rightText: text,
                    kind: .equal
                )
            )
            leftLineNumber += 1
            rightLineNumber += 1
        }

        while index < operations.count {
            switch operations[index] {
            case let .equal(text):
                appendEqual(text)
                index += 1
            case .remove, .insert:
                var removed: [String] = []
                var inserted: [String] = []
                while index < operations.count {
                    switch operations[index] {
                    case let .remove(text):
                        removed.append(text)
                    case let .insert(text):
                        inserted.append(text)
                    case .equal:
                        break
                    }
                    if case .equal = operations[index] { break }
                    index += 1
                }

                let pairedCount = max(removed.count, inserted.count)
                for pairIndex in 0..<pairedCount {
                    let leftText = pairIndex < removed.count ? removed[pairIndex] : ""
                    let rightText = pairIndex < inserted.count ? inserted[pairIndex] : ""
                    let leftNumber = pairIndex < removed.count ? leftLineNumber : nil
                    let rightNumber = pairIndex < inserted.count ? rightLineNumber : nil
                    let kind: CodeWorkshopDiff.RowKind
                    if pairIndex < removed.count && pairIndex < inserted.count {
                        kind = .changed
                    } else if pairIndex < removed.count {
                        kind = .removed
                    } else {
                        kind = .inserted
                    }
                    rows.append(
                        CodeWorkshopDiff.Row(
                            id: rows.count,
                            leftLineNumber: leftNumber,
                            rightLineNumber: rightNumber,
                            leftText: leftText,
                            rightText: rightText,
                            kind: kind
                        )
                    )
                    if pairIndex < removed.count { leftLineNumber += 1 }
                    if pairIndex < inserted.count { rightLineNumber += 1 }
                }
            }
        }

        return rows
    }

    nonisolated private static func hunks(from rows: [CodeWorkshopDiff.Row]) -> [CodeWorkshopDiff.Hunk] {
        var hunks: [CodeWorkshopDiff.Hunk] = []
        var index = 0
        while index < rows.count {
            guard rows[index].isChanged else {
                index += 1
                continue
            }
            let start = index
            while index < rows.count && rows[index].isChanged {
                index += 1
            }
            hunks.append(
                CodeWorkshopDiff.Hunk(
                    id: hunks.count,
                    startRowID: rows[start].id,
                    rowCount: index - start
                )
            )
        }
        return hunks
    }
}


enum CodeWorkshopPreviewKind: Equatable, Sendable {
    case html, markdown, svg

    init?(filename: String) {
        switch (filename as NSString).pathExtension.lowercased() {
        case "html", "htm": self = .html
        case "md", "markdown": self = .markdown
        case "svg": self = .svg
        default: return nil
        }
    }

    func offlinePage(for source: String) -> String? {
        guard source.utf8.count <= CodeWorkshopState.maxFileBytes else { return nil }
        let base = #"<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; frame-src about:; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">"#
        switch self {
        case .html:
            let policy = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">"#
            let nested = (policy + source).replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            return base + #"<iframe title="Forhåndsvisning" sandbox referrerpolicy="no-referrer" style="border:0;width:100%;height:95vh" srcdoc=""# + nested + #"" ></iframe>"#
        case .svg:
            return base + #"<img alt="SVG" style="max-width:100%;max-height:95vh" src="data:image/svg+xml;base64,"# +
                Data(source.utf8).base64EncodedString() + #"">"#
        case .markdown:
            return nil
        }
    }
}


struct CodeWorkshopAIContext: Sendable {
    struct Result: Decodable {
        let replacement: String
    }

    private struct Input: Encodable {
        let request: String
        let selectedText: String
    }

    let projectID: UUID
    let fileID: UUID
    let name: String
    let selectedText: String
    private let baseline: String
    private let selection: NSRange

    init(projectID: UUID, fileID: UUID, name: String, baseline: String, selection: NSRange) throws {
        guard baseline.utf8.count <= CodeWorkshopState.maxFileBytes,
              selection.location >= 0, selection.location <= baseline.utf16.count, selection.length > 0,
              selection.length <= baseline.utf16.count - selection.location,
              let range = Range(selection, in: baseline) else { throw CodeWorkshopState.Failure.invalidSelection }
        let text = String(baseline[range])
        guard text.utf8.count <= 6_000 else { throw CodeWorkshopState.Failure.limit }
        self.projectID = projectID
        self.fileID = fileID
        self.name = name
        self.baseline = baseline
        self.selection = selection
        selectedText = text
    }

    func prompt(request: String) throws -> String {
        let clean = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf8.count <= 1_200 else { throw CodeWorkshopState.Failure.limit }
        return String(decoding: try JSONEncoder().encode(Input(request: clean, selectedText: selectedText)), as: UTF8.self)
    }

    func decodeResult(_ answer: String) throws -> String {
        guard answer.utf8.count <= 30_000 else { throw CodeWorkshopState.Failure.limit }
        let clean = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let json: String
        let lines = clean.split(whereSeparator: \.isNewline)
        let fence = "```"
        if lines.count >= 3, lines[0] == Substring(fence + "json"), lines[lines.count - 1] == Substring(fence) {
            json = lines.dropFirst().dropLast().joined(separator: "\n")
        } else {
            json = clean
        }
        let replacement = try JSONDecoder().decode(Result.self, from: Data(json.utf8)).replacement
        _ = try applying(replacement, to: baseline, projectID: projectID, fileID: fileID)
        return replacement
    }

    func applying(_ replacement: String, to current: String, projectID: UUID, fileID: UUID) throws -> String {
        guard self.projectID == projectID, self.fileID == fileID,
              baseline.utf8.elementsEqual(current.utf8), let range = Range(selection, in: current)
        else { throw CodeWorkshopState.Failure.versionChanged }
        guard !replacement.contains("\0"), replacement.utf8.count <= 12_000,
              replacement.utf8.count <= CodeWorkshopState.maxFileBytes - current.utf8.count + selectedText.utf8.count
        else { throw CodeWorkshopState.Failure.limit }
        return current.replacingCharacters(in: range, with: replacement)
    }
}
