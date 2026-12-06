import Foundation

enum LibraryItemDeletion {
    /// Delete one app-owned UUID folder and update its index as one operation.
    /// An index-write failure restores the files before returning an error.
    static func remove(_ id: UUID, root: URL, commit: () throws -> Void, rollback: () throws -> Void) throws {
        let manager = FileManager.default
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        let folder = base.appendingPathComponent(id.uuidString, isDirectory: true)
        guard folder.deletingLastPathComponent().path == base.path,
              folder.standardizedFileURL.path == folder.resolvingSymlinksInPath().standardizedFileURL.path else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let staged = base.appendingPathComponent("delete-" + UUID().uuidString, isDirectory: true)
        let hasFiles = manager.fileExists(atPath: folder.path)
        if hasFiles { try manager.moveItem(at: folder, to: staged) }
        do {
            try commit()
            if hasFiles { try manager.removeItem(at: staged) }
        } catch {
            if hasFiles, manager.fileExists(atPath: staged.path) { try? manager.moveItem(at: staged, to: folder) }
            try? rollback()
            throw error
        }
    }
}
