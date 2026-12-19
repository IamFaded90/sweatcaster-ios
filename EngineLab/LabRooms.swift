import Foundation

struct LabRoom: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var bots: Set<UUID> = []
    var threads: Set<UUID> = []
    var notes = ""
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
                NavigationLink(room.name) { LabRoomContextSelection(room: room, attach: attach) }
            }
        }
        .navigationTitle("Brug arbejdsrum")
        .task {
            LabRoomStorage(root: .applicationSupportDirectory).load { result in
                loading = false
                switch result {
                case .success(let stored):
                    rooms = stored.filter {
                        $0.bots.contains(owner) && ($0.threads.isDisjoint(with: botThreads) || $0.threads.contains(thread))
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
            case .success(let content):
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

private struct LabRoomEditor: View {
    @ObservedObject var chat: LabChat
    @Binding var room: LabRoom
    @State private var importing = false
    @State private var errorText = ""
    var body: some View {
        List {
            ForEach(chat.directory.bots) { bot in
                Section(bot.name) {
                    Toggle("Med i rummet", isOn: Binding(get: { room.bots.contains(bot.id) }, set: { value in
                        if value { room.bots.insert(bot.id) }
                        else { room.bots.remove(bot.id); room.threads.subtract(bot.threads.map(\.id)) }
                    }))
                    if room.bots.contains(bot.id) {
                        ForEach(bot.threads) { thread in
                            Toggle(thread.title.isEmpty ? "Ny tråd" : thread.title, isOn: Binding(get: { room.threads.contains(thread.id) }, set: { value in
                                if value { room.threads.insert(thread.id) } else { room.threads.remove(thread.id) }
                            }))
                        }
                    }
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
