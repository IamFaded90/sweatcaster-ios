import Foundation
import ArcadeZIPFoundation
#if canImport(SwiftUI)
import SwiftUI
#endif

actor ArcadeStorage {
    static let shared = ArcadeStorage()
    nonisolated let root: URL
    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Arkade", isDirectory: true)
    }
    nonisolated func directory(_ game: ArcadeGame) -> URL { root.appendingPathComponent(game.id.uuidString, isDirectory: true) }
    nonisolated func rom(_ game: ArcadeGame) -> URL { directory(game).appendingPathComponent(game.fileName) }
    private var index: URL { root.appendingPathComponent("library.json") }

    func load() throws -> [ArcadeGame] {
        guard FileManager.default.fileExists(atPath: index.path) else { return [] }
        let games = try JSONDecoder().decode([ArcadeGame].self, from: Data(contentsOf: index))
        guard games.allSatisfy(\.hasSafeFileName), Set(games.map(\.id)).count == games.count else { throw ArcadeError.invalidFile }
        return games
    }
    private func persist(_ games: [ArcadeGame]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(games).write(to: index, options: .atomic)
    }
    func remove(_ id: UUID) throws -> [ArcadeGame] {
        let games = try load()
        guard let game = games.first(where: { $0.id == id }) else { return games }
        let remaining = games.filter { $0.id != id }
        try LibraryItemDeletion.remove(game.id, root: root, commit: { try persist(remaining) }, rollback: { try persist(games) })
        return remaining
    }
    func update(_ id: UUID, toggleFavorite: Bool = false, played: Bool = false) throws -> [ArcadeGame] {
        var games = try load()
        guard let i = games.firstIndex(where: { $0.id == id }) else { throw ArcadeError.missingFile }
        if toggleFavorite { games[i].favorite.toggle() }
        if played { games[i].lastPlayed = Date() }
        try persist(games)
        return games
    }
    func importGame(_ source: URL, named name: String? = nil) throws -> [ArcadeGame] {
        try Task.checkCancellation()
        #if canImport(Darwin)
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        #endif
        let name = name ?? source.lastPathComponent
        let staging = root.appendingPathComponent("import-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let input: URL
        if URL(fileURLWithPath: name).pathExtension.lowercased() == "zip" {
            input = try extractGame(source, into: staging)
        } else {
            guard ArcadeSystem.matching(name) != nil else { throw ArcadeError.unsupported }
            input = source
        }
        let finalName = input == source ? name : input.lastPathComponent
        guard let system = ArcadeSystem.matching(finalName) else { throw ArcadeError.unsupported }
        let size = try input.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard size.isRegularFile == true, let bytes = size.fileSize, bytes >= 512 else { throw ArcadeError.invalidFile }
        guard bytes <= ArcadeFilePolicy.maximumROMBytes else { throw ArcadeError.tooLarge }
        let handle = try FileHandle(forReadingFrom: input)
        defer { try? handle.close() }
        let metadata = try handle.read(upToCount: ArcadeHeaderIdentity.readLimit) ?? Data()
        let header = Data(metadata.prefix(4))
        if system == .nes, header != Data([0x4e, 0x45, 0x53, 0x1a]) { throw ArcadeError.invalidFile }
        if system == .n64, ![Data([0x80, 0x37, 0x12, 0x40]), Data([0x37, 0x80, 0x40, 0x12]), Data([0x40, 0x12, 0x37, 0x80])].contains(header) {
            throw ArcadeError.invalidFile
        }
        let ext = URL(fileURLWithPath: finalName).pathExtension.lowercased()
        let game = ArcadeGame(id: UUID(), title: ArcadeFilePolicy.readableTitle(finalName), system: system,
                              fileName: "game." + ext, imported: Date(), headerIdentity: ArcadeHeaderIdentity.parse(metadata, system: system))
        let folder = directory(game)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try Task.checkCancellation()
            try FileManager.default.copyItem(at: input, to: rom(game))
            var games = try load()
            games.insert(game, at: 0)
            try persist(games)
            return games
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// Plan 5 (06D/S16): læs en ZIP (eller løs fil) uden at importere, så
    /// importkontrollen kan køre samme plads- og dublettjek for ZIP som for
    /// løse filer. Genbruger extractGame i en midlertidig staging-mappe med
    /// defer-rydning — intet persisteres.
    func peekImport(_ source: URL) throws -> (title: String, system: ArcadeSystem, bytes: Int) {
        try Task.checkCancellation()
        #if canImport(Darwin)
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        #endif
        let name = source.lastPathComponent
        let staging = root.appendingPathComponent("peek-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let input: URL
        if URL(fileURLWithPath: name).pathExtension.lowercased() == "zip" {
            input = try extractGame(source, into: staging)
        } else {
            guard ArcadeSystem.matching(name) != nil else { throw ArcadeError.unsupported }
            input = source
        }
        let finalName = input == source ? name : input.lastPathComponent
        guard let system = ArcadeSystem.matching(finalName) else { throw ArcadeError.unsupported }
        let values = try input.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, let bytes = values.fileSize, bytes >= 512 else { throw ArcadeError.invalidFile }
        guard bytes <= ArcadeFilePolicy.maximumROMBytes else { throw ArcadeError.tooLarge }
        return (ArcadeFilePolicy.readableTitle(finalName), system, bytes)
    }

    func selectLayout(_ id: UUID, _ layout: ArcadeControllerLayout) throws -> [ArcadeGame] {
        var games = try load()
        guard let index = games.firstIndex(where: { $0.id == id }) else { throw ArcadeError.missingFile }
        games[index].controllerLayout = layout == .standard ? nil : layout
        try persist(games)
        return games
    }

    private static let coverBytes = 2_000_000

    func cover(_ game: ArcadeGame) throws -> Data? {
        guard let filename = game.safeCoverFileName else { return nil }
        let folder = directory(game)
        guard Self.regularDirectory(folder) else { throw ArcadeError.invalidFile }
        return try Self.readAsset(folder.appendingPathComponent(filename), limit: Self.coverBytes)
    }

    func setCover(_ id: UUID, jpeg: Data?) throws -> [ArcadeGame] {
        var games = try load()
        guard let index = games.firstIndex(where: { $0.id == id }) else { throw ArcadeError.missingFile }
        let folder = directory(games[index])
        guard Self.regularDirectory(folder) else { throw ArcadeError.invalidFile }
        let old = games[index].safeCoverFileName.map { folder.appendingPathComponent($0) }
        var written: URL?
        if let jpeg {
            guard (3...Self.coverBytes).contains(jpeg.count), jpeg.prefix(3) == Data([255, 216, 255])
            else { throw ArcadeError.invalidFile }
            let name = "cover-" + UUID().uuidString.lowercased() + ".jpg"
            let location = folder.appendingPathComponent(name)
            try Self.writeAsset(jpeg, to: location)
            written = location
            games[index].coverFileName = name
        } else {
            games[index].coverFileName = nil
        }
        do { try persist(games) }
        catch {
            if let written { try? FileManager.default.removeItem(at: written) }
            throw error
        }
        if let old { try? FileManager.default.removeItem(at: old) }
        return games
    }

    struct SaveInfo: Identifiable, Sendable {
        let slot: ArcadeSaveSlot
        let date: Date
        let image: Data?
        var id: ArcadeSaveSlot { slot }
    }

    func saves(_ id: UUID) throws -> [SaveInfo] {
        guard let game = try load().first(where: { $0.id == id }) else { throw ArcadeError.missingFile }
        let folder = directory(game)
        guard Self.regularDirectory(folder) else { throw ArcadeError.invalidFile }
        return ArcadeSaveSlot.allCases.compactMap { slot in
            guard let stamp = Self.stateStamp(in: folder, slot: slot) else { return nil }
            let url = folder.appendingPathComponent(slot.thumbnailFile)
            let data = try? Self.readAsset(url, limit: ArcadeStateThumbnail.maximumFileBytes)
            let receipt = data.flatMap { try? JSONDecoder().decode(ArcadeStateThumbnail.self, from: $0) }
            let image = receipt.flatMap { $0.matches(savedAt: stamp.date, stateBytes: stamp.size) ? $0.jpeg : nil }
            return SaveInfo(slot: slot, date: stamp.date, image: image)
        }
    }

    nonisolated static func recordThumbnail(_ jpeg: Data?, in folder: URL, slot: ArcadeSaveSlot) throws {
        guard regularDirectory(folder) else { throw ArcadeError.invalidFile }
        let url = folder.appendingPathComponent(slot.thumbnailFile)
        guard let jpeg, !jpeg.isEmpty, jpeg.count <= ArcadeStateThumbnail.maximumImageBytes,
              let stamp = stateStamp(in: folder, slot: slot) else {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        let receipt = ArcadeStateThumbnail(savedAt: stamp.date, stateBytes: stamp.size, jpeg: jpeg)
        try writeAsset(JSONEncoder().encode(receipt), to: url)
    }

    private nonisolated static func stateStamp(in folder: URL, slot: ArcadeSaveSlot) -> (date: Date, size: Int)? {
        let location = folder.appendingPathComponent(slot.stateFile)
        guard let info = try? location.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size > 0,
              let date = info.contentModificationDate else { return nil }
        return (date, size)
    }

    private nonisolated static func regularDirectory(_ folder: URL) -> Bool {
        guard let info = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
        return info.isDirectory == true && info.isSymbolicLink != true
    }

    private nonisolated static func readAsset(_ url: URL, limit: Int) throws -> Data {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, (1...limit).contains(size) else { throw ArcadeError.invalidFile }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard (1...limit).contains(data.count) else { throw ArcadeError.invalidFile }
        return data
    }

    private nonisolated static func writeAsset(_ data: Data, to url: URL) throws {
        #if canImport(Darwin)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    private func extractGame(_ source: URL, into staging: URL) throws -> URL {
        let archive = try Archive(url: source, accessMode: .read, pathEncoding: nil)
        var candidates: [Entry] = []
        var count = 0
        for entry in archive {
            count += 1
            guard count <= ArcadeFilePolicy.maximumArchiveEntries else { throw ArcadeError.unsafeArchive }
            guard entry.type == .file, ArcadeSystem.matching(entry.path) != nil else { continue }
            guard ArcadeFilePolicy.isSafeArchivePath(entry.path) else { throw ArcadeError.unsafeArchive }
            guard entry.uncompressedSize <= ArcadeFilePolicy.maximumROMBytes else { throw ArcadeError.tooLarge }
            candidates.append(entry)
        }
        guard let entry = candidates.first else { throw ArcadeError.noGame }
        guard candidates.count == 1 else { throw ArcadeError.multipleGames }
        let target = staging.appendingPathComponent(URL(fileURLWithPath: entry.path).lastPathComponent)
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw ArcadeError.unsafeArchive }
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }
        var written: Int64 = 0
        let checksum = try archive.extract(entry, bufferSize: 65_536) { data in
            try Task.checkCancellation()
            written += Int64(data.count)
            guard written <= ArcadeFilePolicy.maximumROMBytes else { throw ArcadeError.tooLarge }
            try output.write(contentsOf: data)
        }
        guard checksum == entry.checksum else { throw ArcadeError.unsafeArchive }
        return target
    }
}

#if canImport(SwiftUI)
@MainActor final class ArcadeLibrary: ObservableObject {
    static let shared = ArcadeLibrary()
    @Published private(set) var games: [ArcadeGame] = []
    @Published private(set) var importing = false
    @Published private(set) var lastImportedID: UUID?
    @Published var notice: String?
    private let storage = ArcadeStorage.shared
    func refresh() async {
        do { games = try await storage.load() }
        catch { notice = "Spilbiblioteket kunne ikke læses: " + error.localizedDescription }
    }
    func importGame(_ url: URL, named name: String? = nil) async {
        guard !importing else { return }
        importing = true; notice = nil
        defer { importing = false }
        do {
            games = try await storage.importGame(url, named: name)
            lastImportedID = games.first?.id
            notice = "Spillet er klar i Mit bibliotek."
        }
        catch is CancellationError { notice = "Importen blev afbrudt." }
        catch { notice = error.localizedDescription }
    }
    /// Plan 5 (06D): tynd App-vendt bro til ArcadeStorage.peekImport.
    func peekImport(_ url: URL) async throws -> (title: String, system: ArcadeSystem, bytes: Int) {
        try await storage.peekImport(url)
    }
    func toggleFavorite(_ game: ArcadeGame) async {
        do { games = try await storage.update(game.id, toggleFavorite: true) } catch { notice = error.localizedDescription }
    }
    func remove(_ game: ArcadeGame) async {
        guard !importing else { return }
        importing = true
        defer { importing = false }
        do { games = try await storage.remove(game.id); notice = "\(game.title) og dets gemte spil er slettet fra FadedAI. Originalfilen er bevaret." }
        catch { notice = "Spillet kunne ikke slettes: " + error.localizedDescription }
    }

    func setCover(_ game: ArcadeGame, data: Data?) async throws {
        games = try await storage.setCover(game.id, jpeg: data)
    }

    func saveLayout(_ game: ArcadeGame, layout: ArcadeControllerLayout) async throws {
        games = try await storage.selectLayout(game.id, layout)
    }

    func played(_ game: ArcadeGame) async {
        do { games = try await storage.update(game.id, played: true) } catch { notice = error.localizedDescription }
    }
}
#endif
