import Foundation

// A single protected slot. Publish only complete data, never overwrite a pending review.
enum LabSharedSlot {
    enum Failure: Error { case unavailable, invalid }
    static func location() throws -> URL {
        guard let root = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: "group.com.kellyvv.phoneclaw.testshare"
        ) else { throw Failure.unavailable }
        return root.appendingPathComponent("TestDraft-v1.txt")
    }

    static func validate(_ text: String) throws -> String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              text.utf8.count <= 64_000 else { throw Failure.invalid }
        return text
    }

    static func publish(_ text: String, to slot: URL) throws {
        let temp = slot.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let bytes = Data(try validate(text).utf8)
        defer { try? FileManager.default.removeItem(at: temp) }
        try bytes.write(to: temp, options: [.withoutOverwriting, .completeFileProtection])
        try FileManager.default.linkItem(at: temp, to: slot)
    }

    static func read(_ slot: URL) throws -> String {
        let metadata = try slot.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard metadata.isRegularFile == true, metadata.isSymbolicLink != true,
              let size = metadata.fileSize, size <= 64_000 else { throw Failure.invalid }
        return try validate(String(contentsOf: slot, encoding: .utf8))
    }
}
