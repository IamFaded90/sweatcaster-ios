import Foundation

/// Measures file metadata inside this app only; never loads model/media contents.
enum PhoneStorage {
    enum Kind: String, CaseIterable, Sendable {
        case models = "Modeller og stemmer"
        case music = "Musik og sange"
        case games = "Spil og gemte spil"
        case clips = "Gamingklip"
        case knowledge = "Hukommelse, dokumenter og arbejdsrum"
        case other = "Andre lokale appfiler"
    }
    struct Snapshot: Sendable {
        var bytes: [Kind: Int64] = [:]
        var capacity: Int64?
        var available: Int64?
        var partial = false
        var measured = Date()
        var total: Int64 { bytes.values.reduce(0, +) }
    }
    static func kind(for components: [String]) -> Kind {
        let parts = components.map { $0.lowercased() }
        let folders = Set(parts.dropLast())
        let suffix = (parts.last.map { URL(fileURLWithPath: $0).pathExtension }) ?? ""
        if !folders.isDisjoint(with: ["models", "ggufmodels", "supertonic3", "offlinesongs"]) ||
            ["gguf", "safetensors", "ckpt", "mlmodel", "mlpackage"].contains(suffix) ||
            folders.contains(where: { $0.hasSuffix(".mlmodelc") || $0.hasSuffix(".mlpackage") }) { return .models }
        if folders.contains("arkade") { return .games }
        if folders.contains("gamingclips") { return .clips }
        if !folders.isDisjoint(with: ["fadedmusic", "songs", "songversions", "musicworkbench"]) { return .music }
        if !folders.isDisjoint(with: ["agentmemory", "ordinarywax", "agentdocuments", "agentworkspaces", "scans"]) { return .knowledge }
        return .other
    }

    static func scan(roots: [URL], maximumFiles: Int = 250_000) -> Snapshot {
        var result = Snapshot(), visited = Set<NSObject>(), count = 0
        if let root = roots.first,
           let values = try? root.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]) {
            result.capacity = values.volumeTotalCapacity.map(Int64.init)
            result.available = values.volumeAvailableCapacity.map(Int64.init)
        }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileResourceIdentifierKey,
                                       .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]
        for root in roots {
            guard FileManager.default.fileExists(atPath: root.path) else { continue }
            guard (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else { continue }
            guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                options: [], errorHandler: { _, _ in result.partial = true; return true }) else {
                result.partial = true; continue
            }
            for case let file as URL in files {
                guard !Task.isCancelled, count < maximumFiles else { result.partial = true; return result }
                count += 1
                guard let values = try? file.resourceValues(forKeys: keys) else { result.partial = true; continue }
                if values.isSymbolicLink == true { files.skipDescendants(); continue }
                guard values.isRegularFile == true else { continue }
                if let id = values.fileResourceIdentifier as? NSObject, !visited.insert(id).inserted { continue }
                let category = kind(for: Array(file.pathComponents.dropFirst(root.pathComponents.count)))
                let bytes = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
                result.bytes[category, default: 0] += max(0, bytes)
            }
        }
        return result
    }
}
