import Foundation
import GRDB

/// Database + AG-UI event are committed together before any effect is attempted.
public final class AgentTaskStore: @unchecked Sendable {
    private let db: DatabaseQueue
    public init(path: String = ":memory:") throws {
        var configuration = Configuration()
        configuration.prepareDatabase { db in try db.execute(sql: "PRAGMA secure_delete = ON") }
        db = try DatabaseQueue(path: path, configuration: configuration)
        var migrations = DatabaseMigrator()
        migrations.registerMigration("phone-agent-v1") { db in
            try db.execute(sql: """
                CREATE TABLE task (id TEXT PRIMARY KEY NOT NULL, updated DOUBLE NOT NULL, payload BLOB NOT NULL);
                CREATE TABLE event (sequence INTEGER PRIMARY KEY AUTOINCREMENT, taskID TEXT NOT NULL REFERENCES task(id) ON DELETE CASCADE, payload BLOB NOT NULL);
                CREATE TABLE memory (id TEXT PRIMARY KEY NOT NULL, taskID TEXT NOT NULL REFERENCES task(id) ON DELETE CASCADE, text TEXT NOT NULL, payload BLOB NOT NULL);
                CREATE INDEX event_task ON event(taskID, sequence);
                """)
        }
        try migrations.migrate(db)
    }

    public func save(_ task: AgentRecord, events: [AgentUIEvent] = []) throws {
        let payload = try JSONEncoder().encode(task)
        guard payload.count <= 1_000_000, task.receipts.count <= 100, task.userRequest.unicodeScalars.count <= 5_000 else { throw PhoneAgentError.tooLarge }
        let encoded = try events.map { try JSONEncoder().encode($0) }
        try db.write { db in
            try db.execute(sql: "INSERT INTO task VALUES (?, ?, ?) ON CONFLICT(id) DO UPDATE SET updated=excluded.updated, payload=excluded.payload",
                           arguments: [task.id.uuidString, task.updated.timeIntervalSince1970, payload])
            for event in encoded {
                try db.execute(sql: "INSERT INTO event(taskID,payload) VALUES (?,?)", arguments: [task.id.uuidString, event])
            }
        }
    }
    public func load(_ id: UUID) throws -> AgentRecord {
        try db.read { db in
            guard let data = try Data.fetchOne(db, sql: "SELECT payload FROM task WHERE id=?", arguments: [id.uuidString]) else { throw PhoneAgentError.missing }
            return try JSONDecoder().decode(AgentRecord.self, from: data)
        }
    }
    public func tasks() throws -> [AgentRecord] {
        try db.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM task ORDER BY updated DESC").map { try JSONDecoder().decode(AgentRecord.self, from: $0) }
        }
    }
    public func tasks(owner: UUID) throws -> [AgentRecord] { try tasks().filter { $0.owner == owner } }
    /// Reconcile the owner's actual file library after deletion outside the task view.
    /// This changes only the journal, never files, another owner, or a running operation.
    public func reconcileWorkspaceResults(owner: UUID, existingFileIDs: Set<UUID>, activeTaskIDs: Set<UUID> = []) throws {
        try db.write { db in
            for payload in try Data.fetchAll(db, sql: "SELECT payload FROM task") {
                var task = try JSONDecoder().decode(AgentRecord.self, from: payload)
                guard task.owner == owner, !activeTaskIDs.contains(task.id), task.state != .running, task.state != .queued else { continue }
                let missingOutputs = Set(task.receipts.filter {
                    $0.verified && $0.changesData && ["document_create", "run_javascript"].contains($0.tool) && !existingFileIDs.contains($0.id)
                }.map(\.id))
                let missingSources = (task.costCitations ?? []).flatMap(\.rows).compactMap { row -> UUID? in
                    guard row.receiptID != nil, !existingFileIDs.contains(row.sourceID) else { return nil }
                    return row.sourceID
                }
                let missing = missingOutputs.union(missingSources).subtracting(task.deletedResults)
                guard !missing.isEmpty else { continue }
                task.deletedResults.formUnion(missing); task.updated = .now
                if task.state == .completed { task.message = "Et tidligere resultat er fjernet fra denne AIs filer. Opgavehistorikken er bevaret." }
                try db.execute(sql: "UPDATE task SET updated=?,payload=? WHERE id=?", arguments: [task.updated.timeIntervalSince1970, try JSONEncoder().encode(task), task.id.uuidString])
                try db.execute(sql: "INSERT INTO event(taskID,payload) VALUES (?,?)", arguments: [task.id.uuidString, try JSONEncoder().encode(AgentUIEvent("STATE_SNAPSHOT", task: task))])
            }
        }
    }
    @discardableResult public func revise(_ id: UUID, owner: UUID, message: String, context: String = "",
                                          inspection: Bool = false, edit: AgentRevisionEdit.Kind? = nil, contextOnly: Bool = false,
                                          expected: AgentRecord? = nil, addingPhoto: UUID? = nil, photoModel: String? = nil) throws -> AgentRecord {
        try db.write { db in
            guard let data = try Data.fetchOne(db, sql: "SELECT payload FROM task WHERE id=?", arguments: [id.uuidString]) else { throw PhoneAgentError.missing }
            let original = try JSONDecoder().decode(AgentRecord.self, from: data)
            guard original.owner == owner else { throw PhoneAgentError.missing }
            // The classifier awaited inference outside this transaction. It may have seen
            // an older draft, or a file that has since been deleted from this workspace.
            if let expected, original != expected {
                throw PhoneAgentError.invalid("Opgaven blev ændret, mens beskeden blev læst. Åbn den seneste udgave, og prøv rettelsen igen.")
            }
            var task = try AgentContinuation.revised(original, owner: owner, message: message, context: context,
                                                     edit: inspection ? nil : edit)
            if let addingPhoto {
                guard original.awaitsAnotherPhoto, expected != nil, !inspection else { throw PhoneAgentError.missing }
                let previous = original.extraPhotoIDs ?? []
                guard !previous.contains(addingPhoto), previous.count < 4, original.context.count < 59_000 else { throw PhoneAgentError.tooLarge }
                task.extraPhotoIDs = previous + [addingPhoto]; task.unreadPhotoID = addingPhoto
                task.editKind = nil; task.requiresEvidence = true
                if let photoModel { task.model = photoModel }
            }
            if inspection {
                task.readOnlyTurn = true; task.requiresArtifact = false
                if contextOnly {
                    task.contextOnlyTurn = true
                    task.exchanges.append("Brug det leverede svar som data. Ingen nye opslag eller værktøjer. Afslut med forklaring og tom evidensliste.")
                }
                task.exchanges.append("Besvar kun det seneste spørgsmål om resultatet; udfør ikke den oprindelige opgave igen.")
            }
            let payload = try JSONEncoder().encode(task)
            guard payload.count <= 1_000_000 else { throw PhoneAgentError.tooLarge }
            try db.execute(sql: "UPDATE task SET updated=?,payload=? WHERE id=?", arguments: [task.updated.timeIntervalSince1970, payload, id.uuidString])
            try db.execute(sql: "INSERT INTO event(taskID,payload) VALUES (?,?)", arguments: [id.uuidString, try JSONEncoder().encode(AgentUIEvent("STATE_SNAPSHOT", task: task))])
            return task
        }
    }
    public func load(_ id: UUID, owner: UUID) throws -> AgentRecord {
        let task = try load(id)
        guard task.owner == owner else { throw PhoneAgentError.missing }
        return task
    }
    public func memories(owner: UUID, query: String = "") throws -> [AgentFact] {
        let ids = Set(try tasks(owner: owner).map(\.id))
        return try memories(query: query).filter { ids.contains($0.taskID) }
    }
    public func contextMemories(owner: UUID, query: String, corrections: [String] = []) throws -> [AgentFact] {
        AgentRelevantMemory.select(try memories(owner: owner), goal: query, recent: corrections)
    }
    public func reviseMemory(_ id: UUID, owner: UUID, text: String) throws {
        guard let previous = try memories(owner: owner).first(where: { $0.id == id }),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.count <= 1200 else { throw PhoneAgentError.missing }
        let item = AgentFact(id: id, taskID: previous.taskID, text: text)
        try db.write { db in
            try db.execute(sql: "UPDATE memory SET text=?,payload=? WHERE id=?", arguments: [text, try JSONEncoder().encode(item), id.uuidString])
        }
    }
    public func events(_ id: UUID) throws -> [AgentUIEvent] {
        try db.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM event WHERE taskID=? ORDER BY sequence", arguments: [id.uuidString])
                .map { try JSONDecoder().decode(AgentUIEvent.self, from: $0) }
        }
    }
    public func remember(_ item: AgentFact) throws {
        guard !item.text.isEmpty, item.text.count <= 1_200 else { throw PhoneAgentError.tooLarge }
        let data = try JSONEncoder().encode(item)
        try db.write { db in
            try db.execute(sql: "INSERT INTO memory VALUES (?,?,?,?) ON CONFLICT(id) DO NOTHING",
                           arguments: [item.id.uuidString, item.taskID.uuidString, item.text, data])
        }
    }
    public func memories(query: String = "") throws -> [AgentFact] {
        let facts = try db.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM memory ORDER BY rowid DESC").map { try JSONDecoder().decode(AgentFact.self, from: $0) }
        }
        let words = query.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count > 2 }
        return words.isEmpty ? facts : facts.filter { fact in words.contains { fact.text.lowercased().contains($0) } }
    }
    public func forget(_ id: UUID) throws {
        try db.write { db in try db.execute(sql: "DELETE FROM memory WHERE id=?", arguments: [id.uuidString]) }
    }
    public func delete(_ id: UUID) throws {
        try db.write { db in
            guard let data = try Data.fetchOne(db, sql: "SELECT payload FROM task WHERE id=?", arguments: [id.uuidString]) else { return }
            guard try JSONDecoder().decode(AgentRecord.self, from: data).state != .running else { throw PhoneAgentError.active }
            try db.execute(sql: "DELETE FROM task WHERE id=?", arguments: [id.uuidString])
        }
    }
    public func recover() throws {
        for var task in try tasks() where task.state == .running || task.state == .queued {
            task.state = .paused; task.message = "Afbrudt. Kan genoptages fra seneste gemte trin."
            try save(task, events: [AgentUIEvent("STATE_SNAPSHOT", task: task)])
        }
    }
    /// Parent acknowledgement + child creation are one transaction, even if the app dies at this point.
    public func dueFollowUps(at now: Date = Date()) throws -> [AgentRecord] {
        try tasks().filter { $0.state == .completed && $0.followUpText != nil && ($0.followUp.map { $0 <= now } ?? false) }
    }
    public func takeFollowUp(_ id: UUID) throws -> AgentRecord? {
        try db.write { db in
            guard let data = try Data.fetchOne(db, sql: "SELECT payload FROM task WHERE id=?", arguments: [id.uuidString]) else { throw PhoneAgentError.missing }
            var parent = try JSONDecoder().decode(AgentRecord.self, from: data)
            guard let text = parent.followUpText, parent.followUp != nil else { return nil }
            guard parent.state != .running else { throw PhoneAgentError.active }
            var child = AgentRecord(owner: parent.owner, goal: text, model: parent.model,
                context: String((parent.goal + "\n" + parent.answer).prefix(1_200)), instructions: parent.instructions)
            child.cloudProvider = parent.cloudProvider
            parent.followUp = nil; parent.followUpText = nil
            try db.execute(sql: "UPDATE task SET payload=? WHERE id=?", arguments: [try JSONEncoder().encode(parent), id.uuidString])
            try db.execute(sql: "INSERT INTO task VALUES (?,?,?)", arguments: [child.id.uuidString, child.updated.timeIntervalSince1970, try JSONEncoder().encode(child)])
            return child
        }
    }
}
