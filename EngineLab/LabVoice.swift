import Foundation

struct LabVoiceChoice: Codable, Equatable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case system, clone, supertonic, eleven
        var label: String {
            switch self {
            case .system: return "Apple"
            case .clone: return "Egen stemme"
            case .supertonic: return "Supertonic 3"
            case .eleven: return "ElevenLabs"
            }
        }
    }
    let kind: Kind
    let id: String
    let name: String
    static let standard = Self(kind: .system, id: "", name: "Apple · standard")
    var local: Bool { kind != .eleven }
}

struct LabVoiceSettings: Codable, Equatable, Sendable {
    var choice: LabVoiceChoice = .standard
    var language = "da-DK"
    var rate = 1.0
    var pitch = 1.0
    var automatic = false

    mutating func select(_ voice: LabVoiceChoice) {
        choice = voice
        if !voice.local { automatic = false }
    }

    var playbackRate: Float { Float(rate.isFinite ? min(1.35, max(0.7, rate)) : 1) }
    var pitchMultiplier: Float { Float(pitch.isFinite ? min(1.25, max(0.75, pitch)) : 1) }
    var readsNewAnswers: Bool { automatic && choice.local }
}

enum LabVoiceFailure: LocalizedError {
    case unavailable, invalid, missing, busy, memory, heat, restricted, onlineLimit, long, corrupt, playback
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Den valgte stemme er ikke tilgængelig. Vælg en stemme i Stemmestudiet."
        case .invalid: return "Der er ingen tekst at læse op."
        case .missing: return "Lydfilen findes ikke længere hos denne bot."
        case .busy: return "Telefonen afslutter en anden lokal opgave. Prøv igen om et øjeblik."
        case .memory: return "Der er for lidt ledig hukommelse til stemmen. Prøv en af de mindre stemmer."
        case .heat: return "Lad telefonen køle af, før du bruger stemmemodellen."
        case .restricted: return "Kontrollér bottens adgang til Cloud og Forbindelser. Tekst med nøgler deles ikke."
        case .onlineLimit: return "Vælg op til 1.000 tegn i Stemmestudiet. Der er ikke sendt noget til ElevenLabs."
        case .long: return "Vælg et kortere afsnit i Stemmestudiet."
        case .corrupt: return "Lyden er tom, for stor eller i et ukendt format."
        case .playback: return "iPhone kunne ikke afspille lyden. Kontrollér lydudgangen og prøv igen."
        }
    }
}

enum LabVoicePlan {
    // The local studio can compare engines without changing the saved voice.
    // Only the user's currently selected, approved clone is eligible.
    static func testVoices(_ current: LabVoiceSettings, compare: Bool, installed: LabVoiceChoice?) -> [LabVoiceSettings] {
        var choices = current.choice.local ? [current] : []
        guard compare else { return choices }
        var extra = LabVoiceSettings(language:current.language)
        if current.choice.kind != .system { choices.append(extra) }
        if current.choice.kind != .supertonic, let installed, installed.kind == .supertonic {
            extra.select(installed)
            choices.append(extra)
        }
        return choices
    }

    static func clipLimit(_ kind: LabVoiceChoice.Kind) -> Int {
        switch kind {
        case .clone: return 185
        case .supertonic: return 220
        case .system: return 500
        case .eleven: return 1_000
        }
    }

    // Limit local synthesis per pass. Do not silently truncate or make several billable calls.
    static func sections(_ text: String, kind: LabVoiceChoice.Kind) throws -> [String] {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw LabVoiceFailure.invalid }
        if kind == .eleven {
            guard clean.count <= clipLimit(kind) else { throw LabVoiceFailure.onlineLimit }
            return [clean]
        }
        guard clean.utf8.count <= 48_000 else { throw LabVoiceFailure.long }
        let length = clipLimit(kind)
        var remaining = clean[...]
        var result: [String] = []
        while !remaining.isEmpty {
            let prefix = remaining.prefix(length)
            var cut = prefix.endIndex
            if cut < remaining.endIndex {
                let tail = prefix.dropFirst(length / 3)
                if let i = tail.lastIndex(where: { ".!?…\n".contains($0) }) {
                    cut = prefix.index(after:i)
                } else if let i = tail.lastIndex(where: \.isWhitespace) {
                    cut = i
                }
            }
            let piece = remaining[..<cut].trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty { result.append(piece) }
            remaining = remaining[cut...].drop(while: \.isWhitespace)
        }
        return result
    }

    // Same scale as VillageSpeechMotion.SpeechAudioLevel, driven by live AVAudioPlayer metering.
    static func mouth(decibels: Double) -> Double {
        decibels.isFinite ? min(1, max(0, (decibels + 45) / 35)) : 0
    }
}

// One app-owned audio file per save. Never accept a path or a filename from the provider.
struct LabAudioShelf {
    struct Clip: Identifiable, Equatable {
        let id: UUID
        let name: String
        let url: URL
        let date: Date
    }
    private let folder: URL
    private let base: URL
    private static let maximum = 32_000_000

    init(owner: UUID, root: URL? = nil) {
        let parent = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        base = parent.resolvingSymlinksInPath().standardizedFileURL
            .appendingPathComponent("EngineLab-audio-v1", isDirectory: true)
        folder = base.appendingPathComponent(owner.uuidString, isDirectory: true)
    }

    private func checkedFolder() throws -> URL {
        for dir in [base,folder] {
            if (try? FileManager.default.destinationOfSymbolicLink(atPath:dir.path)) != nil {
                throw LabVoiceFailure.missing
            }
        }
        return folder
    }

    static func fileType(_ data: Data) throws -> String {
        guard (16...maximum).contains(data.count) else { throw LabVoiceFailure.corrupt }
        let first = Array(data.prefix(12))
        if first.starts(with: "RIFF".utf8), first[8...].elementsEqual("WAVE".utf8) { return "wav" }
        if first.starts(with: "caff".utf8) { return "caf" }
        if first.starts(with: "ID3".utf8) || (first[0] == 255 && (first[1] & 0xE0) == 0xE0) { return "mp3" }
        throw LabVoiceFailure.corrupt
    }

    func list() throws -> [Clip] {
        let dir = try checkedFolder()
        guard FileManager.default.fileExists(atPath: dir.path) else { return [] }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .creationDateKey]
        let urls = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys))
        return try urls.compactMap { url -> Clip? in
            guard ["mp3","wav","caf"].contains(url.pathExtension),
                  let id = UUID(uuidString: String(url.lastPathComponent.prefix(36))) else { return nil }
            let values = try url.resourceValues(forKeys: keys)
            guard values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            return Clip(id:id, name:String(url.deletingPathExtension().lastPathComponent.dropFirst(37)),
                        url:url, date:values.creationDate ?? .distantPast)
        }.sorted { $0.date > $1.date }
    }

    @discardableResult func save(_ data: Data, title: String) throws -> Clip {
        let ext = try Self.fileType(data)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn:" -_"))
        let filtered = title.unicodeScalars.prefix(44).filter { allowed.contains($0) }
        let short = String(String.UnicodeScalarView(filtered)).trimmingCharacters(in:.whitespaces)
        let name = short.isEmpty ? "Tale" : short
        let dir = try checkedFolder()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let id = UUID()
        let url = dir.appendingPathComponent("\(id.uuidString)-\(name).\(ext)")
        #if canImport(UIKit)
        try data.write(to:url, options:[.atomic, .completeFileProtection])
        #else
        try data.write(to:url, options:.atomic)
        #endif
        return Clip(id:id, name:name, url:url, date:Date())
    }

    private func file(_ id: UUID) throws -> URL {
        guard let target = try list().first(where:{ $0.id == id }) else { throw LabVoiceFailure.missing }
        return target.url
    }
    func read(_ id: UUID) throws -> Data {
        let url = try file(id)
        guard let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize, size <= Self.maximum else {
            throw LabVoiceFailure.corrupt
        }
        let bytes = try Data(contentsOf:url)
        _ = try Self.fileType(bytes)
        return bytes
    }
    func remove(_ id: UUID) throws { try FileManager.default.removeItem(at:file(id)) }
    func purge() throws {
        let dir = try checkedFolder()
        if FileManager.default.fileExists(atPath:dir.path) { try FileManager.default.removeItem(at:dir) }
    }
}
