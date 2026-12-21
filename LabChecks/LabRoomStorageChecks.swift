import Foundation

// Hold each worker at its first processed line. A serial implementation fails the deadline.
private actor RoomOverlapProbe {
    var events = [UUID:[LabRoomJob.Update]]()
    var released = false
    func record(_ id: UUID, _ state: LabRoomJob.Update) async {
        events[id, default: []].append(state)
        while !released && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }
    func ready() -> Bool { events.count == 2 }
    func release() { released = true }
}

@main struct LabRoomStorageChecks {
    static func parallelChecks() async {
        let notes = "Pris = 40\nPris = 50\nKilde https://example.invalid"
        let a = LabRoomJob(id: UUID(), name: "A", role: "Research", notes: notes)
        let b = LabRoomJob(id: UUID(), name: "B", role: "Kvalitetskontrol", notes: notes)
        for cancel in [false, true] {
            let probe = RoomOverlapProbe()
            let left = a.launch { await probe.record(a.id, $0) }
            let right = b.launch { await probe.record(b.id, $0) }
            for _ in 0..<2000 {
                if await probe.ready() { break }
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
            let ready = await probe.ready()
            precondition(ready)
            if cancel { left.cancel() }
            await probe.release()
            await left.value
            await right.value
            let events = await probe.events
            let x = events[a.id]!.last!, y = events[b.id]!.last!
            precondition(max(x.start, y.start) <= min(x.end!, y.end!))
            precondition(y.fraction == 1 && y.output?.contains("40 / 50") == true)
            precondition(cancel ? x.output == nil : x.output?.contains("Tal uden link") == true)
            print("PASS overlap", x.start.timeIntervalSince1970, x.end!.timeIntervalSince1970,
                  y.start.timeIntervalSince1970, y.end!.timeIntervalSince1970, "cancel", cancel)
        }
    }

    static func main() async throws {
        await parallelChecks()
        let owner = UUID(), thread = UUID()
        var room = LabRoom(name: "Prøve", bots: [owner], threads: [thread])
        func result(_ text: String, allowed: Bool = true, actor: UUID? = nil, source: UUID? = nil) -> String? {
            room.reviewedNotes(.init(id: UUID(), owner: actor ?? owner, thread: source ?? thread, text: text),
                               owner: owner, thread: thread, permitted: allowed, confidential: { $0.contains("secret") })
        }
        precondition(result("Svar") == "Svar")
        precondition(result("secret") == nil && result("Svar", allowed: false) == nil)
        precondition(result("Svar", actor: UUID()) == nil && result("Svar", source: UUID()) == nil)
        precondition(result(String(repeating: "ø", count: 4001)) == nil)
        room.notes = "Svar"
        precondition(result("Svar") == nil && result("Nyt") == "Svar\n\nNyt")
        room.notes = String(repeating: "x", count: 31999)
        precondition(result("Nyt") == nil)
        room.notes = ""
        room.bots = []
        precondition(result("Nyt") == nil)
        room.bots = [owner]
        room.threads = []
        precondition(result("Nyt") == nil)
        print("PASS room contributions, isolation, revocation, redaction predicate, size and deduplication")
        let a = UUID(), b = UUID()
        var sample = LabRoom(name:"Plan",bots:[a,b],notes:"Anna · Fund\n\nBo · Tjek")
        sample.roles = [b:"Redaktion"]
        sample.decisions = "Udskyd – ny frist\n\nRet – forkert dato"
        let restored = try JSONDecoder().decode(LabRoom.self,from:JSONEncoder().encode(sample))
        let report = restored.delivery(names:[a:"Anna",b:"Bo"])
        precondition(report.contains("Bo · Redaktion") && report.contains("2. Ret") && report.contains("Anna · Fund"))
        sample.decisions = "Frist = tirsdag\nfrist = fredag, kunden skal godkende"
        precondition(sample.decisionSummary == "1. frist = fredag, kunden skal godkende")
        precondition(sample.assignment(b) != nil && sample.assignment(a) == nil)
        sample.bots.remove(b)
        precondition(sample.assignment(b) == nil)
        sample.decisions = nil
        precondition(!sample.delivery(names:[:]).contains("Udskyd"))
        print("PASS room delivery and decision removal")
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
