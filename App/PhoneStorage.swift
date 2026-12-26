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
    struct Segment: Identifiable, Sendable {
        let kind: Kind
        let bytes: Int64
        let start: Double
        let end: Double
        var id: Kind { kind }
    }

    struct Snapshot: Sendable {
        var bytes: [Kind: Int64] = [:]
        /// Antal filer pr. kategori, talt med samme inode-fradrag som bytes,
        /// så en delt fil aldrig tælles to gange (14A/14C).
        var counts: [Kind: Int] = [:]
        var files = 0
        var logicalBytes: Int64 = 0
        var capacity: Int64?
        var available: Int64?
        var partial = false
        var measured = Date()
        var total: Int64 { bytes.values.reduce(0, +) }

        // Phone capacity includes other apps. Only this scan contributes to the ring.
        var segments: [Segment] {
            let sum = total
            var cursor: Int64 = 0
            return Kind.allCases.sorted {
                let lhs = bytes[$0, default: 0], rhs = bytes[$1, default: 0]
                return lhs == rhs ? $0.rawValue < $1.rawValue : lhs > rhs
            }.map { kind in
                let count = bytes[kind, default: 0]
                let start = cursor
                cursor += count
                return Segment(kind: kind, bytes: count,
                               start: sum > 0 ? Double(start) / Double(sum) : 0,
                               end: sum > 0 ? Double(cursor) / Double(sum) : 0)
            }
        }

        var diskUsage: (used: Int64, free: Int64, fraction: Double)? {
            guard let capacity, capacity > 0, let available, (0...capacity).contains(available) else { return nil }
            return (capacity - available, available, Double(capacity - available) / Double(capacity))
        }
    }
    private struct FileIdentity: Hashable {
        let volume: UInt64
        let inode: UInt64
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
        var result = Snapshot(), visited = Set<FileIdentity>(), count = 0
        let manager = FileManager.default
        if let root = roots.first,
           let values = try? root.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]) {
            result.capacity = values.volumeTotalCapacity.map(Int64.init)
            result.available = values.volumeAvailableCapacity.map(Int64.init)
        }
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        for root in roots {
            guard manager.fileExists(atPath: root.path) else { continue }
            guard let rootAttributes = try? manager.attributesOfItem(atPath: root.path) else { result.partial = true; continue }
            guard rootAttributes[.type] as? FileAttributeType != .typeSymbolicLink else { continue }
            // Inspect link attributes before requesting URL metadata, which may
            // already be cached by the enumerator for a resolved resource.
            guard let files = manager.enumerator(at: root, includingPropertiesForKeys: nil,
                options: [], errorHandler: { _, _ in result.partial = true; return true }) else {
                result.partial = true; continue
            }
            for case let file as URL in files {
                guard !Task.isCancelled, count < maximumFiles else { result.partial = true; return result }
                count += 1
                guard let attributes = try? manager.attributesOfItem(atPath: file.path) else { result.partial = true; continue }
                let type = attributes[.type] as? FileAttributeType
                // DirectoryEnumerator never descends through links. Calling
                // skipDescendants for a non-directory can skip an unrelated
                // subtree on Darwin, so simply omit this entry.
                if type == .typeSymbolicLink { continue }
                guard type == .typeRegular, let length = attributes[.size] as? NSNumber else { continue }
                if let volume = attributes[.systemNumber] as? NSNumber, let inode = attributes[.systemFileNumber] as? NSNumber,
                   !visited.insert(.init(volume: volume.uint64Value, inode: inode.uint64Value)).inserted { continue }
                let values = try? file.resourceValues(forKeys: keys)
                let category = kind(for: Array(file.pathComponents.dropFirst(root.pathComponents.count)))
                let bytes = Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? length.intValue)
                result.bytes[category, default: 0] += max(0, bytes)
                result.counts[category, default: 0] += 1
                result.files += 1
                result.logicalBytes += max(0, length.int64Value)
            }
        }
        return result
    }
}
