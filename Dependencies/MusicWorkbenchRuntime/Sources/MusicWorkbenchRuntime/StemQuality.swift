import Foundation

public enum StemQuality: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard, high
    public var id: String { rawValue }
    public var title: String { self == .high ? "Høj kvalitet" : "Hurtig" }
    public var modelName: String { self == .high ? "HTDemucs finjusteret" : "HTDemucs" }
    public var downloadMB: Int { self == .high ? 333 : 84 }
    public var minimumMiB: UInt64 { self == .high ? 1_800 : 1_400 }
}

/// A source is an immutable, privately owned import. Integer frames make cache
/// identity independent of slider rounding, and quality never silently falls back.
public struct StemCacheKey: Codable, Equatable, Sendable {
    public let source: UUID
    public let startFrame: Int64
    public let frameCount: Int64
    public let quality: StemQuality
    public init(source: UUID, start: Double, seconds: Double, quality: StemQuality) throws {
        guard start.isFinite, seconds.isFinite, start >= 0, start <= 900,
              seconds >= 1, seconds <= 180, start + seconds <= 901 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.source = source; self.startFrame = Int64((start * 44_100).rounded())
        self.frameCount = Int64((seconds * 44_100).rounded()); self.quality = quality
    }
    var valid: Bool { startFrame >= 0 && startFrame <= 900 * 44_100 &&
        (44_100...180 * 44_100).contains(frameCount) && startFrame + frameCount <= 901 * 44_100 }
    var component: String { "\(startFrame)-\(frameCount)-\(quality.rawValue)" }
}

/// A manifest is committed last. An interrupted or damaged result is never reused.
public struct StemCache: Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }
    private static let names = ["vocals", "drums", "bass", "other"]
    private struct Receipt: Codable { let version: Int; let key: StemCacheKey; let sizes: [String: Int] }
    public func directory(for key: StemCacheKey) -> URL {
        root.appendingPathComponent("stems-v1", isDirectory: true)
            .appendingPathComponent(key.source.uuidString, isDirectory: true)
            .appendingPathComponent(key.component, isDirectory: true)
    }
    private func checkedSizes(_ directory: URL) throws -> [String: Int] {
        var sizes: [String: Int] = [:]
        for name in Self.names {
            let file = directory.appendingPathComponent(name + ".wav")
            let info = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true,
                  let size = info.fileSize, (45...70_000_000).contains(size) else { throw CocoaError(.fileReadCorruptFile) }
            let handle = try FileHandle(forReadingFrom: file)
            let prefix: Data
            do { prefix = try handle.read(upToCount: 12) ?? Data(); try handle.close() }
            catch { try? handle.close(); throw error }
            guard prefix.count == 12, prefix.prefix(4) == Data("RIFF".utf8),
                  prefix.suffix(4) == Data("WAVE".utf8) else { throw CocoaError(.fileReadCorruptFile) }
            sizes[name] = size
        }
        return sizes
    }
    public func files(for key: StemCacheKey) -> [String: URL]? {
        guard key.valid else { return nil }
        let directory = directory(for: key), manifest = directory.appendingPathComponent("complete.json")
        guard let size = try? manifest.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 4096,
              let data = try? Data(contentsOf: manifest), let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
              receipt.version == 1, receipt.key == key, let sizes = try? checkedSizes(directory), sizes == receipt.sizes else { return nil }
        return Dictionary(uniqueKeysWithValues: Self.names.map { ($0, directory.appendingPathComponent($0 + ".wav")) })
    }
    public func commit(_ files: [String: URL], for key: StemCacheKey) throws -> [String: URL] {
        guard key.valid, Set(files.keys) == Set(Self.names) else { throw CocoaError(.fileReadCorruptFile) }
        if let existing = self.files(for: key) { return existing }
        let destination = directory(for: key)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        // Remove only the completion marker, retaining old files until replacements exist.
        let marker = destination.appendingPathComponent("complete.json")
        if FileManager.default.fileExists(atPath: marker.path) { try FileManager.default.removeItem(at: marker) }
        for name in Self.names {
            try Task.checkCancellation()
            let target = destination.appendingPathComponent(name + ".wav")
            let scratch = destination.appendingPathComponent(UUID().uuidString + ".tmp")
            defer { try? FileManager.default.removeItem(at: scratch) }
            try FileManager.default.copyItem(at: files[name]!, to: scratch)
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
            // Until the final receipt is committed, no reader accepts a partial set.
            try FileManager.default.moveItem(at: scratch, to: target)
        }
        let sizes = try checkedSizes(destination)
        try Task.checkCancellation()
        try JSONEncoder().encode(Receipt(version: 1, key: key, sizes: sizes)).write(to: marker, options: .atomic)
        guard let ready = self.files(for: key) else { throw CocoaError(.fileReadCorruptFile) }
        return ready
    }
}
