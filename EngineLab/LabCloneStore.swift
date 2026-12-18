import Foundation

// Adapted from FadedAI/App/ClonedVoice.swift. The model is shared across bots,
// but a profile may only be looked up through its owner and its local UUID.
enum LabCloneStore {
    struct Draft {
        private(set) var name = ""
        private(set) var edited = false
        var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

        mutating func edit(_ value: String) {
            edited = true
            name = String(value.prefix(60))
        }

        mutating func suggest(from original: URL?, existing: [String]) {
            guard !edited else { return }
            let raw = original?.deletingPathExtension().lastPathComponent ?? ""
            let title = raw.replacingOccurrences(of: "_", with: " ")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let generated = UUID(uuidString: title) != nil || title.hasPrefix("FadedAI-reference-") || title.hasPrefix("FadedAI-voice-")
            let base = String((title.isEmpty || generated ? "Min stemme" : title).prefix(60))
            name = base
            var number = 2
            while existing.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                let suffix = " \(number)"
                name = String(base.prefix(60 - suffix.count)) + suffix
                number += 1
            }
        }
    }

    struct Voice: Codable, Identifiable, Equatable, Sendable {
        var id = UUID()
        var name: String
        var created = Date()
        var previewApproved = false
        var valid: Bool { Self.validName(name) }
        static func validName(_ name: String) -> Bool {
            !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 60 &&
            name.utf8.count <= 1_000 && name.rangeOfCharacter(from: .controlCharacters) == nil
        }
    }
    struct Install: Codable, Equatable, Sendable {
        let files: [String: Int]
        func valid(in directory: URL) -> Bool {
            !files.isEmpty && files.count <= 1_000 && files.allSatisfy { path, size in
                guard size > 0, let url = try? safeFile(path, in: directory) else { return false }
                let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                return info?.isRegularFile == true && info?.fileSize == size
            }
        }
    }
    enum Failure: LocalizedError {
        case name, model, recording, samples, missing, approval, busy, storage, removal, language, silent
        var errorDescription: String? { switch self {
        case .name: "Giv stemmen et navn på højst 60 tegn."
        case .model: "Hent den flersprogede stemmemodel færdig, før du fortsætter."
        case .recording: "Brug 10–60 sekunders tydelig tale uden musik, højst 20 MB. Omkring 25–30 sekunder er bedst."
        case .samples: "Stemmemodellen gav ingen brugbar lyd. Prøv en kortere tekst."
        case .missing: "Stemmen mangler på denne iPhone. Vælg en anden stemme eller opret den igen."
        case .approval: "Lyt til hele prøven og godkend den, før stemmen kan bruges i chatten."
        case .busy: "Stop den aktive optagelse, hentning eller AI-opgave, og prøv igen."
        case .storage: "Kunne ikke gemme stemmeprofilen. Kontrollér pladsen på iPhone."
        case .removal: "Kunne ikke slette alle de valgte data. Kontrollér listen, og prøv igen."
        case .language: "Vælg dansk eller amerikansk engelsk."
        case .silent: "Optagelsen indeholder ingen tydelig lyd. Tal lidt tættere på mikrofonen."
        } }
    }
    static func safeFile(_ name: String, in root: URL) throws -> URL {
        let components = name.split(separator: "/", omittingEmptySubsequences: false)
        guard name.utf8.count <= 2_048, name.rangeOfCharacter(from: .controlCharacters) == nil,
              !components.isEmpty, components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains(":") && !$0.contains("\\") }) else { throw Failure.model }
        // Never follow a link to a sibling voice, including during deletion.
        var url = root.standardizedFileURL
        for component in components {
            url.appendPathComponent(String(component))
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil { throw Failure.model }
        }
        return url
    }

    static func profileDirectory(owner: UUID, root: URL) throws -> URL {
        try safeFile("VoiceProfiles/" + owner.uuidString.lowercased(), in: root)
    }

    static func allowedExtension(_ ext: String, bytes: Int) throws -> String {
        let value = ext.lowercased()
        guard (1...20_000_000).contains(bytes),
              ["wav", "mp3", "m4a", "aac", "aiff", "aif", "caf", "flac"].contains(value)
        else { throw Failure.recording }
        return value
    }

    static func language(_ locale: String) throws -> String {
        switch locale {
        case "da-DK": return "da"
        case "en-US": return "en"
        default: throw Failure.language
        }
    }
    static func recording(seconds: Double, bytes: Int) throws {
        guard seconds.isFinite, (10...60).contains(seconds), (1...20_000_000).contains(bytes) else { throw Failure.recording }
    }
    static func wav(_ samples: [Float], sampleRate: Int = 24_000) throws -> Data {
        guard (8_000...48_000).contains(sampleRate), !samples.isEmpty, samples.count <= sampleRate * 180,
              samples.allSatisfy(\.isFinite), samples.contains(where: { abs($0) > 0.00001 }) else { throw Failure.samples }
        var output = Data()
        func word<T: FixedWidthInteger>(_ value: T) { var little = value.littleEndian; withUnsafeBytes(of: &little) { output.append(contentsOf: $0) } }
        output.append(Data("RIFF".utf8)); word(UInt32(36 + samples.count * 2)); output.append(Data("WAVEfmt ".utf8))
        word(UInt32(16)); word(UInt16(1)); word(UInt16(1)); word(UInt32(sampleRate)); word(UInt32(sampleRate * 2)); word(UInt16(2)); word(UInt16(16))
        output.append(Data("data".utf8)); word(UInt32(samples.count * 2))
        for sample in samples { word(Int16((min(1, max(-1, sample)) * 32_767).rounded())) }
        return output
    }
    struct Store {
        let owner: UUID
        var root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        private var directory: URL { get throws { try profileDirectory(owner: owner, root: root) } }
        private func metadata(_ id: UUID) throws -> URL {
            try safeFile(id.uuidString.lowercased() + "/voice.json", in: directory)
        }
        func conditions(_ id: UUID) throws -> URL {
            try safeFile(id.uuidString.lowercased() + "/voice.safetensors", in: directory)
        }
        func prepare(_ id: UUID) throws -> URL {
            let url = try conditions(id)
            let folder = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            #if os(iOS)
            var profile = folder
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try profile.setResourceValues(flags)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: profile.path)
            #endif
            return url
        }
        func read(_ id: UUID) throws -> Voice {
            let url = try metadata(id)
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard info.isRegularFile == true, let size = info.fileSize, (1..<4_000).contains(size),
                  let voice = try? JSONDecoder().decode(Voice.self, from: Data(contentsOf: url)),
                  voice.id == id, voice.valid else { throw Failure.missing }
            return voice
        }
        func list() throws -> [Voice] {
            let folder = try directory
            guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
            return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .compactMap { url -> Voice? in
                    guard let id = UUID(uuidString: url.lastPathComponent),
                          url.lastPathComponent == id.uuidString.lowercased() else { return nil }
                    // Leave interrupted or corrupt creations visible so the user can remove them.
                    return (try? read(id)) ?? Voice(id: id, name: "Ufuldstændig profil · \(id.uuidString.prefix(6))",
                                                    created: .distantPast)
                }.sorted { $0.created > $1.created }
        }
        func ready(_ id: UUID) -> Bool {
            guard (try? read(id)) != nil, let file = try? conditions(id),
                  let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  info.isRegularFile == true else { return false }
            return (256...12_000_000).contains(info.fileSize ?? 0)
        }
        func playback(_ id: UUID, preview: Bool = false) throws -> URL {
            guard ready(id) else { throw Failure.missing }
            let voice = try read(id)
            guard preview || voice.previewApproved else { throw Failure.approval }
            return try conditions(id)
        }
        func approve(_ id: UUID, heard: Set<UUID>) throws -> Voice {
            guard ready(id) else { throw Failure.missing }
            var voice = try read(id)
            guard voice.previewApproved || heard.contains(id) else { throw Failure.approval }
            if !voice.previewApproved {
                voice.previewApproved = true
                try save(voice)
            }
            return voice
        }
        func save(_ voice: Voice) throws {
            guard voice.valid else { throw Failure.name }
            let url = try metadata(voice.id)
            _ = try prepare(voice.id)
            try JSONEncoder().encode(voice).write(to: url, options: [.atomic, .completeFileProtection])
        }
        func remove(_ id: UUID) throws {
            // removeItem removes a symlink itself without following it.
            let target = try directory.appendingPathComponent(id.uuidString.lowercased())
            try delete(target)
        }
        func purge() throws {
            try delete(directory)
        }
        private func delete(_ url: URL) throws {
            do { try FileManager.default.removeItem(at: url) }
            catch let error as CocoaError where error.code == .fileNoSuchFile { return }
            catch { throw Failure.removal }
        }
    }
}
