import Foundation

/// Files are staged in the same directory; GRDB remains authoritative after a crash.
public struct AgentPhotoFiles {
    let root: URL
    public init(root: URL) { self.root = root }

    public func recover(retaining tasks: [AgentRecord]) throws {
        let manager = FileManager.default
        guard manager.fileExists(atPath: root.path) else { return }
        let retained = Set(tasks.flatMap(\.photoNames))
        for file in try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            let stem = file.deletingPathExtension().lastPathComponent
            let ids = stem.components(separatedBy: "_")
            guard (1...2).contains(ids.count), ids.allSatisfy({ UUID(uuidString: $0)?.uuidString == $0 }),
                  ["image","deleting"].contains(file.pathExtension) else { continue }
            let name = stem + ".image"
            if !retained.contains(name) { try manager.removeItem(at: file) }
            else if file.pathExtension == "deleting" {
                let original = root.appendingPathComponent(name)
                if manager.fileExists(atPath: original.path) { try manager.removeItem(at: file) }
                else { try manager.moveItem(at: file, to: original) }
            }
        }
    }

    public func delete(_ task: AgentRecord, commit: () throws -> Void) throws {
        let manager = FileManager.default
        var staged = [(original: URL, temporary: URL)]()
        do {
            for name in task.photoNames {
                let path = root.appendingPathComponent(name)
                let temporary = path.deletingPathExtension().appendingPathExtension("deleting")
                if manager.fileExists(atPath: path.path) {
                    try manager.moveItem(at: path, to: temporary)
                    staged.append((path, temporary))
                }
            }
            try commit()
        } catch {
            for item in staged { try? manager.moveItem(at: item.temporary, to: item.original) }
            throw error
        }
        // Undeleted staged files are retried on the next launch.
        for item in staged { try? manager.removeItem(at: item.temporary) }
    }
}
