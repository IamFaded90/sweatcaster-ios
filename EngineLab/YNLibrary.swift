import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct YNPack: Identifiable, Codable, Sendable {
    let id: UUID
    let name: String
    let poses: [String: Int]
    var variant: String { "pack:" + id.uuidString }
}

/// No URLs supplied by a pack are followed. Images and metadata live under an
/// app-owned random identifier. Only bundled media is needed to run offline.
actor YNLibrary {
    static let shared = YNLibrary()
    private let files = FileManager.default
    private let root = URL.applicationSupportDirectory.appending(path: "BotCharacters", directoryHint: .isDirectory)

    enum ImportError: LocalizedError {
        case missing, invalid, limit, incomplete
        var errorDescription: String? {
            switch self {
            case .missing: return "Mappen mangler et billede med navnet idle."
            case .invalid: return "Vælg en lokal, læsbar PNG-, JPEG-, HEIC- eller WebP-fil."
            case .limit: return "Grænsen er 8 MB pr. billede, 24 MB pr. figur og 16 megapixel pr. billede."
            case .incomplete: return "Kontrollér, at animationsarkene er komplette, i rækkefølge og har tre kolonner og to rækker."
            }
        }
    }

    private func pack(_ id: UUID) throws -> YNPack {
        let path = root.appending(path: id.uuidString).appending(path: "info.json")
        let info = try JSONDecoder().decode(YNPack.self, from: Data(contentsOf: path))
        guard info.id == id else { throw ImportError.invalid }
        return info
    }

    func list() throws -> [YNPack] {
        guard files.fileExists(atPath: root.path) else { return [] }
        let items = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        return items.compactMap { path -> YNPack? in
            guard let id = UUID(uuidString: path.lastPathComponent) else { return nil }
            // Even if metadata is damaged the owned copy must still be deletable.
            return (try? pack(id)) ?? YNPack(id: id, name: "Ulæselig figur", poses: [:])
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func delete(_ id: UUID) throws {
        let path = root.appending(path: id.uuidString, directoryHint: .isDirectory)
        if files.fileExists(atPath: path.path) { try files.removeItem(at: path) }
    }

    /// Imports a single static portrait, a folder of named stills, or a full
    /// offline 3×2 atlas folder in the same format as the supplied characters.
    func add(_ url: URL) throws -> YNPack {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let attributes = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard attributes.isSymbolicLink != true else { throw ImportError.invalid }
        let folder = attributes.isDirectory == true
        let paths = folder ? try files.contentsOfDirectory(at: url, includingPropertiesForKeys: nil,
                                                            options: [.skipsHiddenFiles]) : [url]
        let id = UUID()
        let temporary = files.temporaryDirectory.appending(path: "YN-" + id.uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: temporary, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: temporary) }
        var budget = 24_000_000
        var poses = [String: Int]()
        var frames = Set<String>()
        for file in paths {
            try Task.checkCancellation()
            let stem = folder ? file.deletingPathExtension().lastPathComponent.lowercased() : "idle"
            let pose = YNPose(rawValue: stem)
            let prefix = String(stem.dropLast(2))
            let animation = YNPose(rawValue: prefix)
            let validFrame = animation.map { item in
                (0..<item.sheets).contains(where: { stem == item.rawValue + "-\($0)" })
            } ?? false
            guard pose != nil || validFrame else { continue }
            guard frames.insert(stem).inserted else { throw ImportError.invalid }
            let bytes = try validated(file, sheet: validFrame, remaining: budget)
            budget -= bytes.count
            try bytes.write(to: temporary.appending(path: stem + ".image"), options: [.atomic, .completeFileProtection])
            if let pose { poses[pose.rawValue] = 0 }
        }
        guard poses["idle"] != nil else { throw ImportError.missing }
        for item in YNPose.allCases where item.sheets > 0 {
            let count = (0..<item.sheets).filter { frames.contains(item.rawValue + "-\($0)") }.count
            if count > 0 {
                guard count == item.sheets, poses[item.rawValue] != nil else { throw ImportError.incomplete }
                poses[item.rawValue] = count
            }
        }
        // Reuse an identical pack even if the source folder has been renamed.
        let entries = try files.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil)
        for saved in try list() where saved.poses == poses {
            try Task.checkCancellation()
            let other = root.appending(path: saved.id.uuidString)
            if entries.allSatisfy({ files.contentsEqual(atPath: $0.path, andPath: other.appendingPathComponent($0.lastPathComponent).path) }) {
                return saved
            }
        }
        let label = folder ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        let info = YNPack(id: id, name: String(label.prefix(50)), poses: poses)
        try JSONEncoder().encode(info).write(to: temporary.appending(path: "info.json"), options: [.atomic, .completeFileProtection])
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        var storage = root
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try storage.setResourceValues(flags)
        try Task.checkCancellation()
        try files.moveItem(at: temporary, to: root.appending(path: id.uuidString, directoryHint: .isDirectory))
        return info
    }

    private func validated(_ url: URL, sheet: Bool, remaining: Int) throws -> Data {
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true else { throw ImportError.invalid }
        let limit = min(8_000_000, remaining)
        guard let size = attributes.fileSize, size > 0, size <= limit else { throw ImportError.limit }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: limit + 1), bytes.count == size else { throw ImportError.invalid }
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil), CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source),
              [UTType.png, UTType.jpeg, UTType.heic, UTType.webP].contains(where: { $0.identifier == type as String }),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw ImportError.invalid }
        guard width <= 16_000_000 / height, max(width, height) <= 8192 else { throw ImportError.limit }
        if sheet && (width % 3 != 0 || height % 2 != 0 || width / 3 != height / 2 || width > 1440 ||
                     (properties[kCGImagePropertyOrientation] as? Int ?? 1) != 1) {
            throw ImportError.incomplete
        }
        guard Self.thumbnail(source, side: 96) != nil else { throw ImportError.invalid }
        return bytes
    }

    struct Track: Sendable {
        let folder: URL
        let pose: YNPose
        let sheets: Int
        let imported: Bool

        func file(_ index: Int?) -> URL {
            let name = pose.rawValue + (index.map { "-\($0)" } ?? "")
            return folder.appending(path: name + (imported ? ".image" : ".webp"))
        }
    }

    func track(_ request: YNPlayback) -> Track {
        if let id = YNPlayback.importedID(request.variant), let info = try? pack(id) {
            let pose: YNPose = info.poses[request.pose.rawValue] == nil ? .idle : request.pose
            let count = info.poses[pose.rawValue] == pose.sheets ? pose.sheets : 0
            return Track(folder: root.appending(path: id.uuidString), pose: pose, sheets: count, imported: true)
        }
        let folder = Bundle.main.bundleURL.appending(path: "Mascot").appending(path: request.bundleName)
        if let look = MuseLook.find(request.variant), request.pose == .idle || request.pose == .full {
            let art = folder.deletingLastPathComponent().appending(path: "looks").appending(path: look.rawValue)
            if files.fileExists(atPath: art.appending(path: "full.webp").path) {
                return Track(folder: art, pose: .full, sheets: 0, imported: false)
            }
        }
        let pose = request.pose.bundledPose(standard: request.bundleName == "standard")
        return Track(folder: folder, pose: pose, sheets: pose.sheets, imported: false)
    }

    private static func thumbnail(_ source: CGImageSource, side: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }

    /// ImageIO runs off the main actor. Never hold the full animation in RAM.
    func decode(_ file: URL, side: Int) -> CGImage? {
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return Self.thumbnail(source, side: side)
    }

    private lazy var coatContext = CIContext(options:[.cacheIntermediates:false, .workingColorSpace:NSNull()])
    private lazy var coatTable: Data = {
        var values = [Float]()
        for blue in 0...32 {
            for green in 0...32 {
                for red in 0...32 {
                    let r = Float(red)/32, g = Float(green)/32, b = Float(blue)/32
                    // Restrict the coat to pale warm tones. Preserve saturated props,
                    // transparency, dark outlines and the original strand highlights.
                    let light = min(1,max(0,(r-0.44)*6))
                    let warmth = min(1,max(0,(r-b+0.01)*14))
                    let neutral = min(1,max(0,(0.39-abs(r-b))*10))
                    let mix = light * warmth * neutral * min(1,max(0,(0.24-abs(r-g))*12))
                    let gray = 0.035 + powf(g,5)*0.27
                    values.append(contentsOf:[r*(1-mix)+gray*mix,g*(1-mix)+gray*mix,b*(1-mix)+(gray+0.015)*mix,1])
                }
            }
        }
        return values.withUnsafeBytes { Data($0) }
    }()

    func museCoat(_ frame: CGImage?) -> CGImage? {
        guard let frame, !Task.isCancelled else { return nil }
        let source = CIImage(cgImage:frame)
        let tinted = source.applyingFilter("CIColorCube",parameters:["inputCubeDimension":33,"inputCubeData":coatTable])
        return coatContext.createCGImage(tinted,from:source.extent)
    }
}
