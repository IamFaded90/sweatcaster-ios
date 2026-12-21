import Foundation

struct LabRoom: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var bots: Set<UUID> = []
    var threads: Set<UUID> = []
    var notes = ""
    var roles: [UUID:String]?
    var decisions: String?

    var decisionSummary: String {
        var order = [String]()
        var latest = [String:String]()
        for raw in (decisions ?? "").split(separator:"\n") {
            let line = raw.trimmingCharacters(in:.whitespaces)
            guard !line.isEmpty else { continue }
            let subject = line.split(separator:"=", maxSplits:1, omittingEmptySubsequences:false)
            let key = subject.count == 2 && !subject[0].trimmingCharacters(in:.whitespaces).isEmpty
                ? "topic:" + subject[0].trimmingCharacters(in:.whitespaces).lowercased()
                : "line:" + line.lowercased()
            if latest[key] == nil { order.append(key) }
            latest[key] = line
        }
        return order.compactMap { latest[$0] }.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator:"\n")
    }

    func assignment(_ owner: UUID) -> String? {
        guard bots.contains(owner) else { return nil }
        switch roles?[owner] {
        case "Research": return "Find kilder til påstandene og markér huller i grundlaget."
        case "Redaktion": return "Saml bidragene i en kort aflevering med tydelige kilder."
        case "Kvalitetskontrol": return "Gennemgå bidragene for modstrid og manglende dokumentation."
        default: return nil
        }
    }

    func delivery(names: [UUID:String]) -> String {
        let roster = bots.compactMap { id -> String? in
            guard let name = names[id] else { return nil }
            return name + " · " + (roles?[id] ?? "Bidragyder")
        }.sorted()
        let summary = decisionSummary
        return [name, roster.joined(separator:"\n"), summary.isEmpty ? "" : "Beslutninger og begrundelser\n"+summary,
                notes.isEmpty ? "" : "Noter og godkendte bidrag\n"+notes].filter { !$0.isEmpty }.joined(separator:"\n\n")
    }

    struct Contribution: Equatable, Identifiable {
        let id: UUID
        let owner: UUID
        let thread: UUID
        let text: String
    }

    func reviewedNotes(_ candidate: Contribution, owner: UUID, thread: UUID,
                       permitted: Bool, confidential: (String) -> Bool) -> String? {
        let text = candidate.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard permitted, candidate.owner == owner, candidate.thread == thread,
              bots.contains(owner), threads.contains(thread),
              !text.isEmpty, text.utf8.count <= 8_000, !confidential(text),
              !notes.contains(text) else { return nil }
        let result = notes.isEmpty ? text : notes + "\n\n" + text
        return result.utf8.count <= 32_000 ? result : nil
    }

    struct Attachment: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var name: String
        var byteCount: Int
        var pendingBytes: Data?

        init(name: String, bytes: Data) {
            self.name = name
            byteCount = bytes.count
            pendingBytes = bytes
        }

        private enum CodingKeys: String, CodingKey { case id, name, byteCount, bytes }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(UUID.self, forKey: .id)
            name = try values.decode(String.self, forKey: .name)
            pendingBytes = try values.decodeIfPresent(Data.self, forKey: .bytes)
            if let pendingBytes {
                byteCount = pendingBytes.count
            } else {
                byteCount = try values.decode(Int.self, forKey: .byteCount)
            }
            guard byteCount >= 0 else {
                throw DecodingError.dataCorruptedError(forKey: .byteCount, in: values,
                                                       debugDescription: "Ugyldig bilagsstørrelse")
            }
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(id, forKey: .id)
            try values.encode(name, forKey: .name)
            try values.encode(byteCount, forKey: .byteCount)
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id && lhs.name == rhs.name && lhs.byteCount == rhs.byteCount
        }
    }
    var attachments: [Attachment] = []
}

// No session, model, tools, attachments or conversation history enter a worker.
struct LabRoomJob: Sendable, Identifiable, Hashable {
    let id: UUID
    let name: String
    let role: String
    let notes: String

    struct Update: Sendable {
        let start: Date
        let fraction: Double
        var end: Date?
        var output: String?
    }

    func launch(report: @escaping @Sendable (Update) async -> Void) -> Task<Void, Never> {
        Task.detached(priority: .userInitiated) {
            let start = Date()
            let lines = notes.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            var seen = Set<String>(), values = [String:String]()
            var findings = [String]()
            var fraction = 0.0
            for (index, line) in lines.enumerated() {
                if Task.isCancelled { break }
                let key = line.lowercased()
                switch role {
                case "Research":
                    if key.contains("https://") || key.contains("http://") {
                        findings.append("Link på linje \(index + 1) · \(line)")
                    } else if key.contains(where: \.isNumber) {
                        findings.append("Tal uden link på linje \(index + 1) · \(line)")
                    }
                case "Redaktion":
                    if seen.insert(key).inserted && findings.count < 6 {
                        findings.append(String(line.prefix(200)))
                    }
                case "Kvalitetskontrol":
                    let pair = key.split(separator: "=", maxSplits: 1)
                    if pair.count == 2 {
                        let topic = pair[0].trimmingCharacters(in: .whitespaces)
                        let value = pair[1].trimmingCharacters(in: .whitespaces)
                        if let old = values.updateValue(value, forKey: topic), old != value {
                            findings.append("Tjek \(topic) · \(old) / \(value)")
                        }
                    }
                    if !seen.insert(key).inserted { findings.append("Gentaget linje \(index + 1) · \(line)") }
                default:
                    if line.contains("?") || key.hasPrefix("todo") || key.hasPrefix("- [ ]") {
                        findings.append(line)
                    }
                }
                fraction = Double(index + 1) / Double(lines.count)
                if index % max(1, lines.count / 20) == 0 || index + 1 == lines.count {
                    await report(Update(start: start, fraction: fraction))
                }
            }
            let result = findings.isEmpty ? "Ingen fund i \(lines.count) linjer." : findings.joined(separator: "\n")
            await report(Update(start: start, fraction: fraction, end: Date(),
                                output: Task.isCancelled ? nil : result))
        }
    }
}

struct LabRoomStorage: Sendable {
    private static let queue = DispatchQueue(label: "FadedAI.LabRooms", qos: .utility)
    let root: URL
    private var index: URL { root.appendingPathComponent("lab-rooms.json") }
    private var attachments: URL { root.appendingPathComponent("lab-room-attachments", isDirectory: true) }

    func load(_ complete: @escaping @MainActor @Sendable (Result<[LabRoom], Error>) -> Void) {
        Self.queue.async {
            let result = Result { try read() }
            Task { @MainActor in complete(result) }
        }
    }

    func save(_ rooms: [LabRoom], _ complete: @escaping @MainActor @Sendable (Result<Void, Error>) -> Void) {
        Self.queue.async {
            let result = Result { try write(rooms) }
            Task { @MainActor in complete(result) }
        }
    }

    func context(room: LabRoom, notes: Bool, selected: Set<UUID>,
                 _ complete: @escaping @MainActor @Sendable (Result<String, Error>) -> Void) {
        Self.queue.async {
            let result = Result {
                var content = notes ? room.notes.trimmingCharacters(in: .whitespacesAndNewlines) : ""
                for item in room.attachments where selected.contains(item.id) {
                    let file = attachments.appendingPathComponent(item.id.uuidString)
                    let handle = try FileHandle(forReadingFrom: file)
                    defer { try? handle.close() }
                    let data = try handle.read(upToCount: 32_001) ?? Data()
                    guard data.count <= 32_000, let text = String(data: data, encoding: .utf8) else {
                        throw CocoaError(.fileReadInapplicableStringEncoding)
                    }
                    if !content.isEmpty { content += "\n\n" }
                    content += "Bilag: \(item.name)\n\(text)"
                }
                return content
            }
            Task { @MainActor in complete(result) }
        }
    }

    private func read() throws -> [LabRoom] {
        let data: Data
        do {
            data = try Data(contentsOf: index)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
        var rooms = try JSONDecoder().decode([LabRoom].self, from: data)
        if rooms.contains(where: { $0.attachments.contains { $0.pendingBytes != nil } }) {
            try write(rooms)
            for room in rooms.indices {
                for item in rooms[room].attachments.indices {
                    rooms[room].attachments[item].pendingBytes = nil
                }
            }
        }
        return rooms
    }

    private func write(_ rooms: [LabRoom]) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: attachments, withIntermediateDirectories: true)
        var retained = Set<String>()
        for item in rooms.flatMap(\.attachments) {
            let name = item.id.uuidString
            let file = attachments.appendingPathComponent(name)
            retained.insert(name)
            if let bytes = item.pendingBytes, !manager.fileExists(atPath: file.path) {
                try bytes.write(to: file, options: [.atomic, .completeFileProtection])
            }
        }
        // Publish the index after writing the payloads, and remove unused payloads after publishing it.
        try JSONEncoder().encode(rooms).write(to: index, options: [.atomic, .completeFileProtection])
        for file in try manager.contentsOfDirectory(at: attachments, includingPropertiesForKeys: nil) {
            let name = file.lastPathComponent
            if UUID(uuidString: name) != nil, !retained.contains(name) {
                try manager.removeItem(at: file)
            }
        }
    }
}

#if canImport(SwiftUI) && !LAB_ROOM_STORAGE_CHECK
import SwiftUI
import UniformTypeIdentifiers

struct LabRoomContextPicker: View {
    let owner: UUID
    let thread: UUID
    let botThreads: Set<UUID>
    let attach: (String) -> Bool
    @State private var rooms: [LabRoom] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        List {
            if loading { ProgressView("Henter arbejdsrum…") }
            else if let error { Text(error) }
            else if rooms.isEmpty {
                Text("Føj botten eller samtalen til et arbejdsrum under Profil for at bruge rummets noter og bilag her.")
            }
            ForEach(rooms) { room in
                NavigationLink(room.name) { LabRoomContextSelection(room: room, owner: owner, attach: attach) }
            }
        }
        .navigationTitle("Brug arbejdsrum")
        .task {
            LabRoomStorage(root: .applicationSupportDirectory).load { result in
                loading = false
                switch result {
                case .success(let stored):
                    rooms = stored.filter {
                        $0.bots.contains(owner) && botThreads.contains(thread) && $0.threads.contains(thread)
                    }
                case .failure(let failure):
                    error = failure.localizedDescription
                }
            }
        }
    }
}

private struct LabRoomContextSelection: View {
    let room: LabRoom
    let owner: UUID
    @State private var includeRole = false
    let attach: (String) -> Bool
    @State private var includeNotes = false
    @State private var selected: Set<UUID> = []
    @State private var loading = false
    @State private var error: String?
    private var textFiles: [LabRoom.Attachment] {
        room.attachments.filter { $0.byteCount <= 32_000 && ["txt", "md", "csv"].contains(URL(fileURLWithPath: $0.name).pathExtension.lowercased()) }
    }

    var body: some View {
        List {
            Section {
                if !room.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Toggle("Noter", isOn: $includeNotes)
                }
                if let role = room.assignment(owner) {
                    Toggle("Medtag rolleopgave", isOn: $includeRole)
                    Text(role).font(.footnote)
                }
                ForEach(textFiles) { item in
                    Toggle(item.name, isOn: Binding(get: { selected.contains(item.id) }, set: { enabled in
                        if enabled { selected.insert(item.id) } else { selected.remove(item.id) }
                    }))
                }
                if textFiles.isEmpty && room.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Arbejdsrummet har ingen noter eller tekstbilag, der kan bruges her.")
                }
            } footer: {
                Text("Vælg noter og UTF-8-filer i TXT, Markdown eller CSV. Du kan vedhæfte op til 32 KB samlet til næste besked.")
            }.disabled(loading)
            Button("Vedhæft til næste besked", action: prepare)
                .disabled(loading || (!includeNotes && selected.isEmpty))
            if let error { Text(error).foregroundStyle(.secondary) }
        }
        .navigationTitle(room.name)
    }

    private func prepare() {
        loading = true
        error = nil
        LabRoomStorage(root: .applicationSupportDirectory).context(room: room, notes: includeNotes, selected: selected) { result in
            loading = false
            switch result {
            case .success(let raw):
                let content = includeRole ? [room.assignment(owner), raw].compactMap { $0 }.joined(separator:"\n\n") : raw
                if content.utf8.count > 32_000 {
                    error = "Det valgte indhold fylder over 32 KB. Vælg færre bilag."
                } else if content.isEmpty || !attach(content) {
                    error = "Indholdet kunne ikke vedhæftes. Kontrollér, at samtalen stadig er åben, og prøv igen."
                }
            case .failure:
                error = "Et bilag kunne ikke åbnes som UTF-8. Fjern bilaget fra valget, og prøv igen."
            }
        }
    }
}

struct LabRooms: View {
    @ObservedObject var chat: LabChat
    @Environment(\.scenePhase) private var scenePhase
    @State private var rooms: [LabRoom] = []
    @State private var name = ""
    @State private var notice = ""
    @State private var readable = false
    @State private var loading = false
    @State private var saveTask: Task<Void, Never>?
    @State private var submittedRooms: [LabRoom] = []
    @State private var saveID = UUID()
    private let storage = LabRoomStorage(root: .applicationSupportDirectory)
    var body: some View {
        List {
            TextField("Navn på arbejdsrum", text: $name)
            Button("Opret arbejdsrum") {
                rooms.append(LabRoom(name: name.trimmingCharacters(in: .whitespacesAndNewlines)))
                name = ""
            }.disabled(!readable || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            ForEach($rooms) { $room in
                NavigationLink(room.name) { LabRoomEditor(chat: chat, room: $room) }
            }.onDelete { rooms.remove(atOffsets: $0) }
            if !notice.isEmpty {
                Text(notice)
                Button("Prøv igen") { if readable { save(force: true) } else { load() } }
            }
        }.navigationTitle("Arbejdsrum")
        .onAppear(perform: load)
        .onChange(of: rooms) {
            saveTask?.cancel()
            guard readable, rooms != submittedRooms else { return }
            saveTask = Task { @MainActor in
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                save()
            }
        }
        .onDisappear { save() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { save() }
        }
    }

    private func load() {
        guard !readable, !loading else { return }
        loading = true
        storage.load { result in
            loading = false
            switch result {
            case .success(let stored):
                submittedRooms = stored
                rooms = stored
                readable = true
                notice = ""
            case .failure(let error):
                notice = error.localizedDescription
            }
        }
    }

    private func save(force: Bool = false) {
        saveTask?.cancel()
        guard readable, force || rooms != submittedRooms else { return }
        submittedRooms = rooms
        let id = UUID()
        saveID = id
        storage.save(rooms) { result in
            guard saveID == id else { return }
            switch result {
            case .success:
                notice = ""
                for room in rooms.indices {
                    let savedItems = submittedRooms.first { $0.id == rooms[room].id }?.attachments ?? []
                    let savedIDs = Set(savedItems.map(\.id))
                    for item in rooms[room].attachments.indices where savedIDs.contains(rooms[room].attachments[item].id) {
                        rooms[room].attachments[item].pendingBytes = nil
                    }
                }
                for room in submittedRooms.indices {
                    for item in submittedRooms[room].attachments.indices {
                        submittedRooms[room].attachments[item].pendingBytes = nil
                    }
                }
            case .failure(let error):
                notice = error.localizedDescription
            }
        }
    }
}

@MainActor private final class LabRoomRunner: ObservableObject {
    @Published var updates = [UUID:LabRoomJob.Update]()
    @Published var running = Set<UUID>()
    private var tasks = [UUID:Task<Void,Never>]()
    private var generation = UUID()

    func start(_ jobs: [LabRoomJob]) {
        reset()
        let run = generation
        for job in jobs {
            let id = job.id
            running.insert(id)
            tasks[id] = job.launch { [weak self] update in
                await self?.receive(update, id: id, run: run)
            }
        }
    }

    private func receive(_ update: LabRoomJob.Update, id: UUID, run: UUID) {
        guard generation == run, let task = tasks[id] else { return }
        var state = update
        if task.isCancelled { state.output = nil }
        updates[id] = state
        if state.end != nil {
            running.remove(id)
            tasks[id] = nil
        }
    }

    func cancel(_ id: UUID) { tasks[id]?.cancel() }
    func reset() {
        generation = UUID()
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
        updates.removeAll()
        running.removeAll()
    }
}

private struct LabRoomParallelSection: View {
    let jobs: [LabRoomJob]
    @ObservedObject var runner: LabRoomRunner
    private func stamp(_ value: Date) -> String {
        value.formatted(.iso8601.time(includingFractionalSeconds: true))
    }
    var body: some View {
        Section("Parallel gennemgang") {
            Text("Lokale regler på fælles noter. Research finder links og tal uden link. Redaktion udvælger seks unikke linjer. Kvalitetskontrol finder gentagelser og forskellige værdier for emne = værdi. Bidragydere finder spørgsmål og åbne opgaver.").font(.footnote)
            if jobs.count < 2 {
                Text("Vælg mindst to bots med tilladelse til overdragelse. Brug op til 32 KB noter uden adgangsoplysninger.").font(.footnote)
            }
            Button("Godkend noter og start \(jobs.count) opgaver") { runner.start(jobs) }
                .disabled(jobs.count < 2 || !runner.running.isEmpty)
            ForEach(jobs) { job in
                VStack(alignment: .leading) {
                    Text(job.name + " · " + job.role).bold()
                    if let state = runner.updates[job.id] {
                        ProgressView(value: state.fraction)
                        Text("Start " + stamp(state.start)).font(.caption)
                        if let end = state.end {
                            Text((state.output == nil ? "Stoppet " : "Færdig ") + stamp(end)).font(.caption)
                        }
                        if let text = state.output { Text(text).textSelection(.enabled).privacySensitive() }
                    }
                    if runner.running.contains(job.id) {
                        Button("Stop " + job.name) { runner.cancel(job.id) }
                    }
                }
            }
            if !runner.updates.isEmpty || !runner.running.isEmpty {
                Button("Stop alle og ryd lokale resultater", role: .destructive) { runner.reset() }
                Text("Noterne bevares. Resultater ryddes også, når du forlader rummet.").font(.caption)
            }
        }
        .buttonStyle(.borderless)
    }
}

private struct LabRoomEditor: View {
    @ObservedObject var chat: LabChat
    @Binding var room: LabRoom
    @State private var importing = false
    @State private var errorText = ""
    @State private var review: LabRoom.Contribution?
    @StateObject private var runner = LabRoomRunner()

    private func checked(_ entry: LabRoom.Contribution) -> String? {
        let participants = chat.directory.bots.filter { room.bots.contains($0.id) }
        let allowed = !chat.busy && chat.bot.access.handoff &&
            participants.count == room.bots.count && participants.allSatisfy { $0.access.handoff }
        return room.reviewedNotes(entry, owner: chat.bot.id, thread: chat.bot.selected,
                                  permitted: allowed, confidential: LabSkill.containsSecret)
    }

    private var candidates: [LabRoom.Contribution] {
        chat.rows.reversed().compactMap { row -> LabRoom.Contribution? in
            guard row.owner == chat.bot.id, row.conversationID == chat.bot.selected,
                  row.state == .completed, row.pending == nil, row.receipts.isEmpty,
                  row.hasSharedFile != true, row.isSharedExcerpt != true, row.photoInput == nil,
                  row.context.isEmpty, row.revision == nil, row.cloudProvider == nil,
                  !row.requiresEvidence, !LabSkill.containsSecret(row.goal) else { return nil }
            let entry = LabRoom.Contribution(id: row.id, owner: row.owner, thread: chat.bot.selected,
                text: chat.bot.name + " · " + row.answer.trimmingCharacters(in: .whitespacesAndNewlines))
            return !row.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && checked(entry) != nil ? entry : nil
        }
    }

    private var jobs: [LabRoomJob] {
        let members = chat.directory.bots.filter { room.bots.contains($0.id) }
        guard chat.bot.access.handoff, members.count == room.bots.count, members.allSatisfy({ $0.access.handoff }),
              room.notes.utf8.count <= 32_000, !room.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !LabSkill.containsSecret(room.notes) else { return [] }
        return members.map { LabRoomJob(id: $0.id, name: $0.name, role: room.roles?[$0.id] ?? "Bidragyder", notes: room.notes) }
    }

    private var contributions: some View {
        Section("Bidrag fra den åbne tråd") {
            let items = candidates
            if items.isEmpty {
                Text("Vælg botten og dens åbne tråd i rummet. Kun lokale svar uden bilag eller opslag kan tilføjes. Alle bottens medspillere skal tillade overdragelse.")
                    .font(.footnote)
            }
            ForEach(items.prefix(6)) { item in
                Button { review = item } label: {
                    Label(item.text, systemImage: "text.badge.plus").lineLimit(2).privacySensitive()
                }
            }
        }
        .sheet(item: $review) { item in
            NavigationStack {
                List {
                    Section("Del med " + room.name) {
                        Text(chat.directory.bots.filter { room.bots.contains($0.id) }.map(\.name).joined(separator: ", "))
                        Text("Noten bliver i rummet og kan også ses af fremtidige medlemmer. Kontrollér teksten for private oplysninger.")
                    }
                    Text(item.text).privacySensitive()
                    Button("Føj dette svar til fælles noter") {
                        guard candidates.contains(item), let notes = checked(item) else {
                            errorText = "Svaret eller adgangen er ændret. Vælg et nyt svar."
                            review = nil
                            return
                        }
                        room.notes = notes
                        errorText = ""
                        review = nil
                    }
                }
                .navigationTitle("Gennemse svar")
                .toolbar { Button("Annuller") { review = nil } }
            }
        }
    }
    var body: some View {
        List {
            ForEach(chat.directory.bots) { bot in
                Section(bot.name) {
                    Toggle("Med i rummet", isOn: Binding(get: { room.bots.contains(bot.id) }, set: { value in
                        if value { room.bots.insert(bot.id) }
                        else { room.roles?.removeValue(forKey: bot.id); room.bots.remove(bot.id); room.threads.subtract(bot.threads.map(\.id)) }
                    }))
                    if room.bots.contains(bot.id) {
                        Picker("Rolle i afleveringen", selection: Binding(
                            get: { room.roles?[bot.id] ?? "Bidragyder" },
                            set: { role in
                                var next = room.roles ?? [:]
                                next[bot.id] = role
                                room.roles = next
                            })) {
                            ForEach(["Bidragyder","Research","Redaktion","Kvalitetskontrol"], id: \.self) { Text($0) }
                        }
                        ForEach(bot.threads) { thread in
                            Toggle(thread.title.isEmpty ? "Ny tråd" : thread.title, isOn: Binding(get: { room.threads.contains(thread.id) }, set: { value in
                                if value { room.threads.insert(thread.id) } else { room.threads.remove(thread.id) }
                            }))
                        }
                    }
                }
            }
            contributions
            LabRoomParallelSection(jobs: jobs, runner: runner)
            Section("Fælles aflevering") {
                TextField("Én beslutning og begrundelse pr. linje", text: Binding(
                    get: { room.decisions ?? "" },
                    set: { room.decisions = $0.isEmpty ? nil : String($0.prefix(4000)) }
                ), axis: .vertical)
                Text("Skriv fx Frist = fredag, fordi kunden skal godkende. Gentag emnet på en ny linje for at erstatte den gamle beslutning i resuméet.").font(.footnote)
                if !room.decisionSummary.isEmpty { Text(room.decisionSummary).privacySensitive() }
                NavigationLink("Gennemse samlet resultat") {
                    let names = Dictionary(uniqueKeysWithValues: chat.directory.bots.map { ($0.id,$0.name) })
                    let output = room.delivery(names: names)
                    List {
                        Text(output).textSelection(.enabled).privacySensitive()
                        if LabSkill.containsSecret(output) {
                            Text("Fjern adgangsoplysninger før deling.")
                        } else {
                            ShareLink("Del tekst uden bilag", item: output)
                        }
                        Text("Du kan medtage din rolleopgave, når du vedhæfter rummets noter i chatten. Der sendes ingen opgaver automatisk. Ryd beslutninger og noter i rummet for at fjerne dem fra resultatet. Delte kopier bevares.").font(.footnote)
                    }.navigationTitle("Aflevering")
                }
            }
            Section("Videnssamling") {
                TextField("Fælles noter til dit arbejdsrum", text: $room.notes, axis: .vertical)
                ForEach(room.attachments) { item in Text(item.name) }
                    .onDelete { room.attachments.remove(atOffsets: $0) }
                Button("Tilføj bilag") { importing = true }
                if !errorText.isEmpty { Text(errorText) }
            }
        }.navigationTitle(room.name)
        .onDisappear { runner.reset() }
        .onChange(of: jobs) { runner.reset() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                let limit = 2_000_000
                let bytes = try handle.read(upToCount: limit + 1) ?? Data()
                guard bytes.count <= limit, room.attachments.reduce(bytes.count, { $0 + $1.byteCount }) <= limit * 5 else {
                    errorText = "Højst 2 MB pr. bilag og 10 MB pr. rum."; return
                }
                room.attachments.append(.init(name: url.lastPathComponent, bytes: bytes))
                errorText = ""
            } catch { errorText = error.localizedDescription }
        }
    }
}
#endif
