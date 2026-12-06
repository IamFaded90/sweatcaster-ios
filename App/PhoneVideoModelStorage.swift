import Foundation

/// Only named model assets are removed. Never recursively delete a model folder:
/// FastWan's encoder and VAE also belong to the optional VACE reference probe.
enum PhoneVideoModelStorage {
    enum Model: String, CaseIterable, Identifiable {
        case wan, fastWan
        var id: String { rawValue }
        var title: String { self == .wan ? "Wan 2.1" : "FastWan · eksperiment" }
    }
    static let wanModel = "wan_v2.1_1.3b_480p_q8p.ckpt"
    static let wanFiles = [wanModel, "umt5_xxl_encoder_q8p.ckpt", "wan_v2.1_video_vae_f16.ckpt"]
    static let fastWanFiles = ["fastwan-original.safetensors", "fastwan-vsa-Q8_0.gguf", "prepared.json"]
    static let fastWanShared = ["umt5-xxl-encoder-Q4_K_S.gguf", "wan_2.1_vae.safetensors"]
    static let referenceModel = "wan2.1-vace-1.3b-Q4_K.gguf"
    static let didChange = Notification.Name("phoneVideoModelsChanged")

    struct Locations {
        let containers: [URL]
        let wan: [URL]
        let fastWan: URL
        let reference: URL
        var protectedWanFiles: Set<String> = []
    }
    struct File {
        let url: URL
        let bytes: Int64
    }
    struct Inventory {
        var removable: [File] = []
        var retained: [File] = []
        var bytes: Int64 { removable.reduce(0) { $0 + $1.bytes } }
        var retainedBytes: Int64 { retained.reduce(0) { $0 + $1.bytes } }
    }
    enum Failure: LocalizedError {
        case unsafePath
        var errorDescription: String? { "En modelfil ligger uden for modellageret eller er et link. Den blev ikke slettet." }
    }

    static func inventory(_ model: Model, at locations: Locations) throws -> Inventory {
        let manager = FileManager.default
        var result = Inventory()
        var seen = Set<URL>()
        func collect(_ names: [String], root: URL, retained: Bool) throws {
            try validateRoot(root, containers: locations.containers)
            for name in names {
                let url = root.appendingPathComponent(name).standardizedFileURL
                guard seen.insert(url).inserted, manager.fileExists(atPath: url.path) else { continue }
                try validateFile(url)
                let bytes = Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
                let file = File(url: url, bytes: bytes)
                if retained { result.retained.append(file) } else { result.removable.append(file) }
            }
        }
        switch model {
        case .wan:
            // Conservatively keep dependencies of other imported Wan checkpoints,
            // including incomplete installations. The app's image assets are protected too.
            let otherWan = try locations.wan.contains { root in
                try validateRoot(root, containers: locations.containers)
                return ((try? manager.contentsOfDirectory(atPath: root.path)) ?? []).contains {
                    $0.hasPrefix("wan_") && $0.hasSuffix(".ckpt") && !wanFiles.contains($0)
                }
            }
            for root in locations.wan {
                for name in wanFiles {
                    let keep = locations.protectedWanFiles.contains(name) || (otherWan && name != wanModel)
                    try collect([name], root: root, retained: keep)
                }
            }
        case .fastWan:
            try validateRoot(locations.reference, containers: locations.containers)
            let hasReference = manager.fileExists(atPath: locations.reference.appendingPathComponent(referenceModel).path)
            // Pending downloads and resume receipts must not silently restore a deleted model.
            func includingTransfers(_ names: [String]) -> [String] {
                names.flatMap { [$0, $0 + ".pending", $0 + ".resume"] }
            }
            try collect(includingTransfers(fastWanFiles), root: locations.fastWan, retained: false)
            try collect(includingTransfers(fastWanShared), root: locations.fastWan, retained: hasReference)
        }
        return result
    }

    @discardableResult
    static func remove(_ model: Model, at locations: Locations) throws -> Inventory {
        // Re-evaluate sharing immediately before removal, not from an old UI snapshot.
        let current = try inventory(model, at: locations)
        try removeFiles(current)
        return current
    }

    static func referenceInventory(at locations: Locations) throws -> Inventory {
        try validateRoot(locations.reference, containers: locations.containers)
        try validateRoot(locations.fastWan, containers: locations.containers)
        let manager = FileManager.default
        let keepShared = fastWanFiles.flatMap { [$0, $0 + ".pending", $0 + ".resume"] }
            .contains { manager.fileExists(atPath: locations.fastWan.appendingPathComponent($0).path) }
        var inventory = Inventory()
        let shared = fastWanShared.flatMap { [$0, $0 + ".pending", $0 + ".resume"] }
        let entries = [(locations.reference, [referenceModel], false), (locations.fastWan, shared, keepShared)]
        for (root, names, retain) in entries {
            for name in names {
                let file = root.appendingPathComponent(name)
                guard manager.fileExists(atPath: file.path) else { continue }
                try validateFile(file)
                let entry = File(url: file, bytes: Int64(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0))
                if retain { inventory.retained.append(entry) } else { inventory.removable.append(entry) }
            }
        }
        return inventory
    }

    @discardableResult
    static func removeReference(at locations: Locations) throws -> Inventory {
        let current = try referenceInventory(at: locations)
        try removeFiles(current)
        return current
    }

    private static func removeFiles(_ inventory: Inventory) throws {
        for file in inventory.removable { try validateFile(file.url) }
        for file in inventory.removable { try FileManager.default.removeItem(at: file.url) }
    }

    private static func validateRoot(_ root: URL, containers: [URL]) throws {
        let path = root.standardizedFileURL
        guard path.path == path.resolvingSymlinksInPath().path, containers.contains(where: {
            path.path.hasPrefix($0.standardizedFileURL.resolvingSymlinksInPath().path + "/")
        }) else { throw Failure.unsafePath }
    }
    private static func validateFile(_ file: URL) throws {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard file.path == file.resolvingSymlinksInPath().path, values.isRegularFile == true,
              values.isSymbolicLink != true else { throw Failure.unsafePath }
    }
}

/// Public/private studios and the reference probe may coexist. Hold a claim until
/// cancellation has actually finished, including downloads outside LocalCompute.
@MainActor enum PhoneVideoModelActivity {
    private static var active = Set<UUID>()
    static func begin(_ id: UUID) { active.insert(id) }
    static func finish(_ id: UUID) { active.remove(id) }
    static func canRemove(computeBusy: Bool, imageDownloadBusy: Bool) -> Bool {
        active.isEmpty && !computeBusy && !imageDownloadBusy
    }
}
