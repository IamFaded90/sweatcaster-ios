import Foundation
import CryptoKit

/// Immutable, revision-pinned metadata. No discovery, account or model weights at launch.
public enum NativeVoicePack: String, CaseIterable, Identifiable, Sendable {
    case supertonic, plapre, pocket, phonon
    public var id: String { rawValue }
    public var name: String {
        switch self {
        case .supertonic: "Supertonic 3 · Core ML"
        case .plapre: "Plapre Pico"
        case .pocket: "Pocket TTS · 18M"
        case .phonon: "Phonon · 31M"
        }
    }
    public func supports(_ language: String) -> Bool {
        if language.hasPrefix("en") { return self != .plapre }
        return language.hasPrefix("da") && (self == .supertonic || self == .plapre)
    }
    struct Asset: Decodable, Sendable {
        let name, hash: String
        let size: Int
        func verify(_ url: URL) throws {
            let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, size > 0, info.fileSize == size else {
                throw CocoaError(.fileReadCorruptFile)
            }
            // Hub uses Git blob IDs for small text files and LFS SHA-256 for weights.
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            var large = SHA256()
            var small = Insecure.SHA1()
            small.update(data: Data("blob \(size)\0".utf8))
            while let block = try file.read(upToCount: 1024 * 1024), !block.isEmpty {
                try Task.checkCancellation()
                if hash.count == 64 { large.update(data: block) } else { small.update(data: block) }
            }
            let digest = hash.count == 64 ? Array(large.finalize()) : Array(small.finalize())
            guard digest.map({ String(format: "%02x", $0) }).joined() == hash else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
    }
    private struct Manifest: Decodable, Sendable {
        let repository, revision, prefix: String
        let files: [Asset]
        let voices: [String]
    }
    private static let manifests: [String: Manifest] = {
        guard let url = Bundle.module.url(forResource: "VoicePacks", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: Manifest].self, from: data)) ?? [:]
    }()
    private var manifest: Manifest? { Self.manifests[rawValue] }
    public var voices: [String] { manifest?.voices ?? [] }
    public var megabytes: Int { ((manifest?.files.reduce(0) { $0 + $1.size } ?? 0) + 999_999) / 1_000_000 }
    public var source: URL? { manifest.flatMap { URL(string: "https://huggingface.co/" + $0.repository) } }
    private var root: URL {
        URL.applicationSupportDirectory.appendingPathComponent("FadedAI/VoiceEngines/" + rawValue, isDirectory: true)
    }
    var folder: URL { root.appendingPathComponent(manifest?.revision ?? "missing", isDirectory: true) }
    var assets: URL { self == .supertonic ? folder.appendingPathComponent("supertonic-3") : folder }
    private var marker: URL { folder.appendingPathComponent("verified") }
    public var installed: Bool { manifest != nil && FileManager.default.fileExists(atPath: marker.path) }
    public var hasFiles: Bool { FileManager.default.fileExists(atPath: root.path) }
    func validate() throws {
        guard installed, let manifest, !manifest.files.isEmpty else { throw CocoaError(.fileReadNoSuchFile) }
        for item in manifest.files {
            let info = try assets.appendingPathComponent(item.name).resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard info.isRegularFile == true, info.fileSize == item.size else { throw CocoaError(.fileReadCorruptFile) }
        }
    }
    func erase() throws {
        if hasFiles { try FileManager.default.removeItem(at: root) }
    }
    func download(_ report: @Sendable (Double) -> Void) async throws {
        guard let manifest, let source, !manifest.files.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        let base = source.appendingPathComponent("resolve/" + manifest.revision + "/" + manifest.prefix)
        let fm = FileManager.default
        try fm.createDirectory(at: assets, withIntermediateDirectories: true)
        var directory = root
        var policy = URLResourceValues()
        policy.isExcludedFromBackup = true
        try directory.setResourceValues(policy)
        if installed { try fm.removeItem(at: marker) }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        var done = 0
        let total = manifest.files.reduce(0) { $0 + $1.size }
        for item in manifest.files {
            try Task.checkCancellation()
            let file = assets.appendingPathComponent(item.name)
            if (try? item.verify(file)) == nil {
                try Task.checkCancellation()
                let (temp, response) = try await session.download(from: base.appendingPathComponent(item.name))
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      response.url?.scheme == "https" else { throw URLError(.badServerResponse) }
                try item.verify(temp)
                try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
                try fm.moveItem(at: temp, to: file)
            }
            done += item.size
            report(Double(done) / Double(total))
        }
        try Task.checkCancellation()
        try Data(manifest.revision.utf8).write(to: marker, options: .atomic)
    }
}
