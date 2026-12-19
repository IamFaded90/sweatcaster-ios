import Foundation

struct LabRoom: Codable, Identifiable {
    var id = UUID()
    var name: String
    var bots: Set<UUID> = []
    var threads: Set<UUID> = []
    var notes = ""
    struct Attachment: Codable, Identifiable {
        var id = UUID()
        var name: String
        var bytes: Data
    }
    var attachments: [Attachment] = []
}

#if canImport(SwiftUI)
import SwiftUI
import UniformTypeIdentifiers

struct LabRooms: View {
    @ObservedObject var chat: LabChat
    @State private var rooms: [LabRoom] = []
    @State private var name = ""
    @State private var notice = ""
    @State private var readable = false
    private var file: URL { URL.applicationSupportDirectory.appending(path: "lab-rooms.json") }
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
            if !notice.isEmpty { Text(notice) }
        }.navigationTitle("Arbejdsrum")
        .onAppear {
            do {
                if FileManager.default.fileExists(atPath: file.path) { rooms = try JSONDecoder().decode([LabRoom].self, from: Data(contentsOf: file)) }
                readable = true
            } catch { readable = false; notice = error.localizedDescription }
        }
        .onChange(of: try? JSONEncoder().encode(rooms)) { _, data in
            guard readable, let data else { return }
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: file, options: [.atomic, .completeFileProtection])
                notice = ""
            } catch { notice = error.localizedDescription }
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
                guard bytes.count <= limit, room.attachments.reduce(bytes.count, { $0 + $1.bytes.count }) <= limit * 5 else {
                    errorText = "Højst 2 MB pr. bilag og 10 MB pr. rum."; return
                }
                room.attachments.append(.init(name: url.lastPathComponent, bytes: bytes))
                errorText = ""
            } catch { errorText = error.localizedDescription }
        }
    }
}
#endif
