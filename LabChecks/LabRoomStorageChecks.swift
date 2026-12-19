import Foundation

@main struct LabRoomStorageChecks {
    static func main() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let store = LabRoomStorage(root: root)
        let empty = try await load(store)
        precondition(empty.isEmpty)

        let first = UUID(), second = UUID()
        let data = Data("Bilag med æøå".utf8)
        let legacyRooms: [[String: Any]] = [first, second].map { id in
            ["id": UUID().uuidString, "name": "Test", "bots": [], "threads": [], "notes": "Noter",
             "attachments": [["id": id.uuidString, "name": "test.txt", "bytes": data.base64EncodedString()]]]
        }
        let index = root.appendingPathComponent("lab-rooms.json")
        try JSONSerialization.data(withJSONObject: legacyRooms).write(to: index)
        let rooms = try await load(store)
        precondition(rooms.count == 2 && rooms[0].notes == "Noter")
        precondition(rooms[0].attachments[0].byteCount == data.count)
        precondition(rooms[0].attachments[0].pendingBytes == nil)
        let migrated = try String(contentsOf: index, encoding: .utf8)
        precondition(!migrated.contains("\"bytes\""))
        let folder = root.appendingPathComponent("lab-room-attachments")
        let firstFile = folder.appendingPathComponent(first.uuidString)
        let secondFile = folder.appendingPathComponent(second.uuidString)
        let firstPayload = try Data(contentsOf: firstFile)
        precondition(firstPayload == data)

        var kept = rooms[1]
        kept.notes = "Opdateret"
        try await save([kept], in: store)
        precondition(!manager.fileExists(atPath: firstFile.path))
        let secondPayload = try Data(contentsOf: secondFile)
        precondition(secondPayload == data)
        let reopened = try await load(store)
        precondition(reopened == [kept])
        print("PASS room migration, metadata save, deletion and reopen")
    }

    private static func load(_ store: LabRoomStorage) async throws -> [LabRoom] {
        try await withCheckedThrowingContinuation { continuation in
            store.load { continuation.resume(with: $0) }
        }
    }

    private static func save(_ rooms: [LabRoom], in store: LabRoomStorage) async throws {
        try await withCheckedThrowingContinuation { continuation in
            store.save(rooms) { continuation.resume(with: $0) }
        }
    }
}
