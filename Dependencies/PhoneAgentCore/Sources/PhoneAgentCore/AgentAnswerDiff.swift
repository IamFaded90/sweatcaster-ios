import Foundation

// LCS row alignment adapted from Neon Vision Editor, DocumentDiff.swift,
// 093696c868eaa8400a9de1a80b8c485ff0575229 (Apache-2.0).
// Only already stored answer text is compared. No disk reads, writes or model calls.
public enum AgentAnswerDiff: Sendable, Equatable {
    public struct Row: Identifiable, Sendable, Equatable {
        public enum Kind: Sendable, Equatable { case removed, added }
        public var id: String { (kind == .removed ? "-" : "+") + String(number) }
        public let kind: Kind
        public let number: Int
        public let text: String
        public let ending: String
    }
    case unchanged, tooLarge, cancelled, changes([Row])

    public struct Input: Sendable, Equatable {
        public let taskID: UUID
        public let owner: UUID
        public let revision: Int
        let previous: String
        let current: String

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.taskID == rhs.taskID && lhs.owner == rhs.owner && lhs.revision == rhs.revision
                && lhs.previous.utf8.elementsEqual(rhs.previous.utf8)
                && lhs.current.utf8.elementsEqual(rhs.current.utf8)
        }
        public func compare() async -> AgentAnswerDiff {
            let worker = Task.detached(priority: .userInitiated) { AgentAnswerDiff.build(previous, current) }
            return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
        }
    }

    private struct Line {
        let bytes: ArraySlice<UInt8>
        var ending: String {
            bytes.last != 10 ? "uden linjeskift" : (bytes.dropLast().last == 13 ? "CRLF" : "LF")
        }
        var text: String {
            let body = bytes.last == 10 ? bytes.dropLast() : bytes
            return String(decoding: bytes.last == 10 && body.last == 13 ? body.dropLast() : body, as: UTF8.self)
        }
    }

    static func build(_ previous: String, _ current: String) -> Self {
        guard !Task.isCancelled else { return .cancelled }
        guard previous.utf8.count <= 64_000, current.utf8.count <= 64_000 else { return .tooLarge }
        if previous.utf8.elementsEqual(current.utf8) { return .unchanged }
        guard let left = lines(previous), let right = lines(current) else { return .tooLarge }

        // Skip shared prefix and suffix before allocating the LCS table.
        var prefix = 0, suffix = 0
        while prefix < min(left.count, right.count), left[prefix].bytes == right[prefix].bytes { prefix += 1 }
        while suffix < min(left.count, right.count) - prefix,
              left[left.count - 1 - suffix].bytes == right[right.count - 1 - suffix].bytes { suffix += 1 }
        let leftEnd = left.count - suffix, rightEnd = right.count - suffix
        let columns = rightEnd - prefix + 1
        let cells = (leftEnd - prefix + 1) * columns
        guard cells <= 100_000 else { return .tooLarge }
        // Pre-intern byte-exact lines, so comparisons inside the matrix are constant-time.
        var keys: [ArraySlice<UInt8>: Int] = [:]
        func key(_ line: Line) -> Int {
            if let value = keys[line.bytes] { return value }
            let value = keys.count
            keys[line.bytes] = value
            return value
        }
        let lhs = left[prefix..<leftEnd].map(key), rhs = right[prefix..<rightEnd].map(key)
        var table = Array(repeating: 0, count: cells)
        for i in lhs.indices.reversed() {
            if Task.isCancelled { return .cancelled }
            for j in rhs.indices.reversed() {
                let offset = i * columns + j
                table[offset] = lhs[i] == rhs[j]
                    ? table[offset + columns + 1] + 1
                    : max(table[offset + columns], table[offset + 1])
            }
        }
        var i = 0, j = 0, rows: [Row] = []
        while i < lhs.count || j < rhs.count {
            if Task.isCancelled { return .cancelled }
            if i < lhs.count, j < rhs.count, lhs[i] == rhs[j] { i += 1; j += 1 }
            else if i < lhs.count, (j == rhs.count || table[(i + 1) * columns + j] >= table[i * columns + j + 1]) {
                let line = left[i + prefix]
                rows.append(.init(kind: .removed, number: i + prefix + 1, text: line.text, ending: line.ending))
                i += 1
            } else {
                let line = right[j + prefix]
                rows.append(.init(kind: .added, number: j + prefix + 1, text: line.text, ending: line.ending))
                j += 1
            }
            if rows.count > 240 { return .tooLarge }
        }
        return .changes(rows)
    }

    private static func lines(_ text: String) -> [Line]? {
        let bytes = Array(text.utf8)
        var result: [Line] = [], start = 0
        for index in bytes.indices where bytes[index] == 10 {
            guard result.count < 512 else { return nil }
            result.append(.init(bytes: bytes[start...index]))
            start = index + 1
        }
        if start < bytes.count {
            guard result.count < 512 else { return nil }
            result.append(.init(bytes: bytes[start...]))
        }
        return result
    }
}

extension AgentRecord {
    public func answerDiffInput(taskID: UUID, owner: UUID) -> AgentAnswerDiff.Input? {
        guard id == taskID, self.owner == owner, state == .completed, readOnlyTurn != true,
              let revision, revision > 0, previousAnswerRevision != nil,
              let previousAnswer, !previousAnswer.isEmpty, !answer.isEmpty,
              previousAnswerDocumentID.map({ !deletedResults.contains($0) }) ?? true,
              deliveredDocumentID.map({ !deletedResults.contains($0) }) ?? true else { return nil }
        return .init(taskID: id, owner: owner, revision: revision, previous: previousAnswer, current: answer)
    }
}
