import Foundation

enum MusicWorkbenchFiles {
    static func removeMix(_ file: URL, root: URL) throws {
        let folder = file.deletingLastPathComponent().standardizedFileURL
        guard file.lastPathComponent == "mix.wav", UUID(uuidString: folder.lastPathComponent) != nil,
              folder.deletingLastPathComponent().path == root.standardizedFileURL.path else { throw CocoaError(.fileWriteNoPermission) }
        try validate(folder, root: root)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    /// Models and copies saved in Music live separately and are deliberately untouched.
    static func clear(root: URL) throws {
        let manager = FileManager.default
        guard manager.fileExists(atPath: root.path) else { return }
        let contents = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let owned = contents.filter { UUID(uuidString: $0.lastPathComponent) != nil || ["source.json", "stems-v1"].contains($0.lastPathComponent) }
        // Validate the entire selection before deleting any item.
        for item in owned { try validate(item, root: root) }
        for item in owned { try manager.removeItem(at: item) }
    }

    private static func validate(_ url: URL, root: URL) throws {
        let base = root.standardizedFileURL
        let target = url.standardizedFileURL
        guard base.path == base.resolvingSymlinksInPath().path, target.deletingLastPathComponent().path == base.path,
              target.path == target.resolvingSymlinksInPath().path else { throw CocoaError(.fileWriteNoPermission) }
        guard FileManager.default.fileExists(atPath: target.path) else { return }
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey]
        let values = try target.resourceValues(forKeys: keys)
        guard values.isSymbolicLink != true else { throw CocoaError(.fileWriteNoPermission) }
        if values.isDirectory == true {
            let children = FileManager.default.enumerator(at: target, includingPropertiesForKeys: Array(keys))
            while let child = children?.nextObject() as? URL {
                guard try child.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                    throw CocoaError(.fileWriteNoPermission)
                }
            }
        }
    }
}
