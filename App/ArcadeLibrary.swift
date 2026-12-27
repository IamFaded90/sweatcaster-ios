import Foundation
import ArcadeZIPFoundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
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

    // Plan 11 (Runde 06): læg spilletid oven i spillets samlede total.
    // Kun positive bidrag tæller, og kun de persisteres.
    func addPlayTime(_ id: UUID, seconds: Int) throws -> [ArcadeGame] {
        var games = try load()
        guard let i = games.firstIndex(where: { $0.id == id }) else { throw ArcadeError.missingFile }
        if seconds > 0 {
            games[i].playedSeconds += seconds
            try persist(games)
        }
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

    // Plan 11 (Runde 06): en navngiven plads læst fra disk. date/image er
    // nil, indtil pladsen faktisk har en state-fil med matchende miniature.
    struct NamedSaveInfo: Identifiable, Sendable {
        let save: ArcadeNamedSave
        let date: Date?
        let image: Data?
        var id: UUID { save.id }
    }

    // Plan 11 (Runde 06): én eksisterende sikkerhedskopi af en state-fil.
    struct BackupInfo: Identifiable, Sendable {
        let fileName: String
        let date: Date
        var id: String { fileName }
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

    // MARK: - Plan 11 (Runde 06): navngivne pladser, sikkerhedskopier, snydekoder

    /// Spillets mappe med samme sikkerhedstjek som resten af lageret.
    private func gameFolder(_ id: UUID) throws -> URL {
        guard let game = try load().first(where: { $0.id == id }) else { throw ArcadeError.missingFile }
        let folder = directory(game)
        guard Self.regularDirectory(folder) else { throw ArcadeError.invalidFile }
        return folder
    }

    /// Metadata for navngivne pladser bor i slots.json i spillets mappe.
    /// Manglende fil betyder blot, at spillet ingen navngivne pladser har.
    private func namedSaveMetadata(in folder: URL) throws -> [ArcadeNamedSave] {
        let url = folder.appendingPathComponent("slots.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([ArcadeNamedSave].self, from: Data(contentsOf: url))
    }

    private func persistNamedSaveMetadata(_ saves: [ArcadeNamedSave], in folder: URL) throws {
        try Self.writeAsset(JSONEncoder().encode(saves), to: folder.appendingPathComponent("slots.json"))
    }

    private func namedSave(_ saveID: UUID, in folder: URL) throws -> ArcadeNamedSave {
        guard let save = try namedSaveMetadata(in: folder).first(where: { $0.id == saveID })
        else { throw ArcadeError.missingFile }
        return save
    }

    /// Miniaturebillede for en vilkårlig state-fil, kun hvis kvitteringen
    /// matcher state's aktuelle dato+størrelse — samme regel som saves().
    private func validThumbnail(in folder: URL, stateFile: String, thumbnailFile: String) -> Data? {
        guard let stamp = Self.stateStamp(in: folder, fileName: stateFile) else { return nil }
        let url = folder.appendingPathComponent(thumbnailFile)
        let data = try? Self.readAsset(url, limit: ArcadeStateThumbnail.maximumFileBytes)
        let receipt = data.flatMap { try? JSONDecoder().decode(ArcadeStateThumbnail.self, from: $0) }
        return receipt.flatMap { $0.matches(savedAt: stamp.date, stateBytes: stamp.size) ? $0.jpeg : nil }
    }

    func namedSaves(_ id: UUID) throws -> [NamedSaveInfo] {
        let folder = try gameFolder(id)
        return try namedSaveMetadata(in: folder)
            .sorted { $0.updatedAt > $1.updatedAt }
            .map { save in
                NamedSaveInfo(save: save,
                              date: Self.stateStamp(in: folder, fileName: save.stateFileName)?.date,
                              image: validThumbnail(in: folder, stateFile: save.stateFileName, thumbnailFile: save.thumbnailFileName))
            }
    }

    /// Opretter KUN metadata — state-filen skrives først, når spilleren
    /// gemmer på pladsen. Pladsen kan slettes igen med deleteNamedSave,
    /// som fjerner metadata, state, miniature og sikkerhedskopier.
    func createNamedSave(_ id: UUID, name: String, saveID: UUID = UUID()) throws -> [NamedSaveInfo] {
        let folder = try gameFolder(id)
        var saves = try namedSaveMetadata(in: folder)
        guard !saves.contains(where: { $0.id == saveID }) else { throw ArcadeError.invalidFile }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        saves.append(ArcadeNamedSave(id: saveID, name: trimmed.isEmpty ? "Navnløs position" : trimmed,
                                     createdAt: now, updatedAt: now, locked: false))
        try persistNamedSaveMetadata(saves, in: folder)
        return try namedSaves(id)
    }

    func renameNamedSave(_ id: UUID, saveID: UUID, name: String) throws -> [NamedSaveInfo] {
        let folder = try gameFolder(id)
        var saves = try namedSaveMetadata(in: folder)
        guard let index = saves.firstIndex(where: { $0.id == saveID }) else { throw ArcadeError.missingFile }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        saves[index].name = trimmed.isEmpty ? "Navnløs position" : trimmed
        try persistNamedSaveMetadata(saves, in: folder)
        return try namedSaves(id)
    }

    func setNamedSaveLocked(_ id: UUID, saveID: UUID, locked: Bool) throws -> [NamedSaveInfo] {
        let folder = try gameFolder(id)
        var saves = try namedSaveMetadata(in: folder)
        guard let index = saves.firstIndex(where: { $0.id == saveID }) else { throw ArcadeError.missingFile }
        saves[index].locked = locked
        try persistNamedSaveMetadata(saves, in: folder)
        return try namedSaves(id)
    }

    /// Sletter netop denne plads: metadata i slots.json, dens state-fil,
    /// dens miniaturefil og alle dens sikkerhedskopier (også ud over de
    /// sædvanlige 3 — præfikset scannes). Andre pladser, resume/checkpoint
    /// og spillet selv røres ikke.
    func deleteNamedSave(_ id: UUID, saveID: UUID) throws -> [NamedSaveInfo] {
        let folder = try gameFolder(id)
        var saves = try namedSaveMetadata(in: folder)
        guard let index = saves.firstIndex(where: { $0.id == saveID }) else { throw ArcadeError.missingFile }
        guard !saves[index].locked else { throw ArcadeError.invalidFile }
        let save = saves.remove(at: index)
        try persistNamedSaveMetadata(saves, in: folder)
        let manager = FileManager.default
        try? manager.removeItem(at: folder.appendingPathComponent(save.stateFileName))
        try? manager.removeItem(at: folder.appendingPathComponent(save.thumbnailFileName))
        let backupPrefix = "slot-" + saveID.uuidString.lowercased() + "-backup-"
        if let entries = try? manager.contentsOfDirectory(atPath: folder.path) {
            for entry in entries where entry.hasPrefix(backupPrefix) {
                try? manager.removeItem(at: folder.appendingPathComponent(entry))
            }
        }
        return try namedSaves(id)
    }

    /// Kaldes af spilleren efter en vellykket skrivning til pladsens
    /// state-fil, så listen kan sorteres efter senest opdaterede plads.
    func markNamedSaveUpdated(_ id: UUID, saveID: UUID) throws {
        let folder = try gameFolder(id)
        var saves = try namedSaveMetadata(in: folder)
        guard let index = saves.firstIndex(where: { $0.id == saveID }) else { throw ArcadeError.missingFile }
        saves[index].updatedAt = Date()
        try persistNamedSaveMetadata(saves, in: folder)
    }

    private func backupList(in folder: URL, backupFile: (Int) -> String) -> [BackupInfo] {
        (1...3).compactMap { index in
            let name = backupFile(index)
            guard let stamp = Self.stateStamp(in: folder, fileName: name) else { return nil }
            return BackupInfo(fileName: name, date: stamp.date)
        }.sorted { $0.date > $1.date }
    }

    func namedSaveBackups(_ id: UUID, saveID: UUID) throws -> [BackupInfo] {
        let folder = try gameFolder(id)
        let save = try namedSave(saveID, in: folder)
        return backupList(in: folder) { save.backupFileName($0) }
    }

    func checkpointBackups(_ id: UUID) throws -> [BackupInfo] {
        let folder = try gameFolder(id)
        return backupList(in: folder) { ArcadeSaveSlot.checkpoint.backupFileName($0) }
    }

    /// Erstat en fil via en staging-kopi i samme mappe, så destinationen
    /// aldrig står halvt skrevet (samme mønster som spillerens saveState).
    private func replaceViaStaging(from source: URL, to destination: URL) throws {
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent(UUID().uuidString + ".state")
        try FileManager.default.copyItem(at: source, to: staging)
        defer { try? FileManager.default.removeItem(at: staging) }
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: staging)
        } else {
            try FileManager.default.moveItem(at: staging, to: destination)
        }
    }

    /// Fælles gendannelse: den valgte kopi lægges først i staging (rotation
    /// flytter nemlig indeksene og sletter den ældste kopi, så kilden skal
    /// sikres først), derefter roteres den nuværende state til backups —
    /// så gendannelsen selv kan fortrydes — og til sidst skrives kopien
    /// over state-filen. Miniaturekvitteringen slettes, fordi den hører
    /// til den tidligere state.
    private func restoreBackup(in folder: URL, backupFile: String, stateFile: String, thumbnailFile: String,
                               backupName: (Int) -> String) throws {
        let backup = folder.appendingPathComponent(backupFile)
        guard Self.stateStamp(in: folder, fileName: backupFile) != nil else { throw ArcadeError.missingFile }
        let staged = folder.appendingPathComponent(UUID().uuidString + ".state")
        try FileManager.default.copyItem(at: backup, to: staged)
        defer { try? FileManager.default.removeItem(at: staged) }
        try Self.rotateBackups(in: folder, stateFile: stateFile, backupFile: backupName, stagedState: staged)
        let thumbnail = folder.appendingPathComponent(thumbnailFile)
        if FileManager.default.fileExists(atPath: thumbnail.path) {
            try? FileManager.default.removeItem(at: thumbnail)
        }
    }

    func restoreNamedSaveBackup(_ id: UUID, saveID: UUID, backupFile: String) throws {
        let folder = try gameFolder(id)
        let save = try namedSave(saveID, in: folder)
        guard !save.locked, (1...3).map({ save.backupFileName($0) }).contains(backupFile) else { throw ArcadeError.invalidFile }
        try restoreBackup(in: folder, backupFile: backupFile, stateFile: save.stateFileName,
                          thumbnailFile: save.thumbnailFileName) { save.backupFileName($0) }
    }

    func restoreCheckpointBackup(_ id: UUID, backupFile: String) throws {
        let folder = try gameFolder(id)
        let slot = ArcadeSaveSlot.checkpoint
        guard (1...3).map({ slot.backupFileName($0) }).contains(backupFile) else { throw ArcadeError.invalidFile }
        try restoreBackup(in: folder, backupFile: backupFile, stateFile: slot.stateFile,
                          thumbnailFile: slot.thumbnailFile) { slot.backupFileName($0) }
    }

    /// Kopiér en navngiven plads' state til resume.state, så spillet
    /// fortsætter derfra. Pladsens eget indhold bevares uændret; resume-
    /// miniaturekvitteringen skrives ud fra pladsens gyldige billede —
    /// eller fjernes, hvis pladsen intet gyldigt billede har.
    func promoteNamedSaveToResume(_ id: UUID, saveID: UUID) throws {
        let folder = try gameFolder(id)
        let save = try namedSave(saveID, in: folder)
        let source = folder.appendingPathComponent(save.stateFileName)
        guard Self.stateStamp(in: folder, fileName: save.stateFileName) != nil else { throw ArcadeError.missingFile }
        let image = validThumbnail(in: folder, stateFile: save.stateFileName, thumbnailFile: save.thumbnailFileName)
        try replaceViaStaging(from: source, to: folder.appendingPathComponent(ArcadeSaveSlot.resume.stateFile))
        try Self.recordThumbnail(image, in: folder, stateFile: ArcadeSaveSlot.resume.stateFile,
                                 thumbnailFile: ArcadeSaveSlot.resume.thumbnailFile)
    }

    /// Snydekoder bor i cheats.json i spillets mappe. Manglende fil giver
    /// en tom liste. Hele listen kan slettes igen ved at gemme [] samme vej.
    func cheats(_ id: UUID) throws -> [ArcadeCheat] {
        let folder = try gameFolder(id)
        let url = folder.appendingPathComponent("cheats.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([ArcadeCheat].self, from: Data(contentsOf: url))
    }

    func setCheats(_ id: UUID, _ cheats: [ArcadeCheat]) throws -> [ArcadeCheat] {
        let folder = try gameFolder(id)
        let kept = Array(cheats.prefix(50))
        try Self.writeAsset(JSONEncoder().encode(kept), to: folder.appendingPathComponent("cheats.json"))
        return kept
    }

    nonisolated static func recordThumbnail(_ jpeg: Data?, in folder: URL, slot: ArcadeSaveSlot) throws {
        try recordThumbnail(jpeg, in: folder, stateFile: slot.stateFile, thumbnailFile: slot.thumbnailFile)
    }

    // Plan 11 (Runde 06): filbaseret variant af miniaturekvitteringen, så
    // navngivne pladser (vilkårlige state-/miniaturefilnavne) bruger præcis
    // samme binding mellem billede og state's dato+størrelse som de faste
    // pladser. Uden gyldigt billede fjernes kvitteringen, så et forældet
    // billede aldrig vises for en nyere state.
    nonisolated static func recordThumbnail(_ jpeg: Data?, in folder: URL, stateFile: String, thumbnailFile: String) throws {
        guard regularDirectory(folder) else { throw ArcadeError.invalidFile }
        let url = folder.appendingPathComponent(thumbnailFile)
        guard let jpeg, !jpeg.isEmpty, jpeg.count <= ArcadeStateThumbnail.maximumImageBytes,
              let stamp = stateStamp(in: folder, fileName: stateFile) else {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        let receipt = ArcadeStateThumbnail(savedAt: stamp.date, stateBytes: stamp.size, jpeg: jpeg)
        try writeAsset(JSONEncoder().encode(receipt), to: url)
    }

    private nonisolated static func stateStamp(in folder: URL, slot: ArcadeSaveSlot) -> (date: Date, size: Int)? {
        stateStamp(in: folder, fileName: slot.stateFile)
    }

    // Plan 11 (Runde 06): filbaseret variant, som den slot-baserede delegerer
    // til. Kun almindelige filer (ingen symlinks) med indhold tæller.
    nonisolated static func stateStamp(in folder: URL, fileName: String) -> (date: Date, size: Int)? {
        let location = folder.appendingPathComponent(fileName)
        guard let info = try? location.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size > 0,
              let date = info.contentModificationDate else { return nil }
        return (date, size)
    }

    // Plan 11 (Runde 06): roter sikkerhedskopierne af en state-fil, så den
    // nuværende state bliver backup 1, den gamle 1'er bliver 2'er osv.
    // Opret kopien først. Hvis disken er fuld, bevares den nuværende position og tidligere kopier.
    nonisolated static func rotateBackups(in folder: URL, stateFile: String, backupFile: (Int) -> String,
                                           keep: Int = 3, stagedState: URL? = nil,
                                           beforeInstall: () throws -> Void = {}) throws {
        guard (1...3).contains(keep) else { throw ArcadeError.invalidFile }
        let manager = FileManager.default
        let names = [stateFile] + (1...keep).map(backupFile)
        guard Set(names).count == names.count, names.allSatisfy({ ArcadeFilePolicy.isLeaf($0) }) else { throw ArcadeError.invalidFile }
        let files = names.map { folder.appendingPathComponent($0) }
        if let stagedState {
            guard stagedState.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path,
                  !names.contains(stagedState.lastPathComponent),
                  stateStamp(in: folder, fileName: stagedState.lastPathComponent) != nil else { throw ArcadeError.invalidFile }
        }
        // Snapshot all files before touching a single slot. The live state is
        // installed last with a same-volume atomic rename, with no fallible work after it.
        let scratch = folder.appendingPathComponent(".rotate-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: scratch, withIntermediateDirectories: false)
        var preserveRecovery = false
        defer { if !preserveRecovery { try? manager.removeItem(at: scratch) } }
        var original: [Int:URL] = [:]
        for i in files.indices where manager.fileExists(atPath: files[i].path) {
            guard stateStamp(in: folder, fileName: names[i]) != nil else { throw ArcadeError.invalidFile }
            let copy = scratch.appendingPathComponent(names[i])
            try manager.copyItem(at: files[i], to: copy)
            original[i] = copy
        }
        func install(_ source: URL, _ destination: URL) throws {
            let code = source.withUnsafeFileSystemRepresentation { src in
                destination.withUnsafeFileSystemRepresentation { dst in
                    guard let src, let dst else { return Int32(-1) }
                    return rename(src, dst)
                }
            }
            if code != 0 { throw ArcadeError.invalidFile }
        }
        var changed: [Int] = []
        do {
            if original[0] != nil {
                for i in (1...keep).reversed() {
                    guard let source = original[i-1] else { continue }
                    let ready = scratch.appendingPathComponent(UUID().uuidString)
                    try manager.copyItem(at: source, to: ready)
                    try install(ready, files[i])
                    changed.append(i)
                }
            }
            if let stagedState {
                try beforeInstall()
                try install(stagedState, files[0])
            }
        } catch {
            for i in changed.reversed() {
                do {
                    if let copy = original[i] { try install(copy, files[i]) }
                    else { try manager.removeItem(at: files[i]) }
                } catch { preserveRecovery = true }
            }
            throw error
        }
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
