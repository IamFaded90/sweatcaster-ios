import Foundation

struct LabVoiceChoice: Codable, Equatable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case system, clone, supertonic, eleven, pico, pocket
        var label: String {
            switch self {
            case .system: return "Apple"
            case .clone: return "Egen stemme"
            case .pocket: return "Pocket TTS"
            case .pico: return "Plapre Pico"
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
    var style: String?

    mutating func select(_ voice: LabVoiceChoice) {
        choice = voice
        if !voice.local { automatic = false }
    }

    var playbackRate: Float { Float(rate.isFinite ? min(1.35, max(0.7, rate)) : 1) }
    var pitchMultiplier: Float { Float(pitch.isFinite ? min(1.25, max(0.75, pitch)) : 1) }
    var readsNewAnswers: Bool { automatic && choice.local }
}

enum LabVoiceFilter {
    static func process(_ input:[Float], hz:Int) -> [Float] {
        let peak = input.reduce(Float.zero) { max($0,abs($1)) }
        guard peak > 0.0001, peak.isFinite, hz > 0 else { return input }
        let gain = min(3,0.87 / peak)
        var output = [Float]()
        var quiet = 0
        var envelope: Float = 1
        for x in input {
            quiet = abs(x) < peak * 0.006 ? quiet + 1 : 0
            if quiet > hz * 3 / 4 { continue }
            let target: Float = quiet > hz / 8 ? 0.35 : 1
            envelope += (target - envelope) * (target < envelope ? 0.002 : 0.1)
            output.append(x * gain * envelope)
        }
        return output.count >= hz * 10 ? output : input.map { $0 * gain }
    }
    static func compare(_ expected:String,_ actual:String) -> String {
        // Kilde / AgentKerne / LokalTale.ord and gentagerStart, adapted to DA/EN.
        func tokens(_ text:String) -> [Substring] {
            text.precomposedStringWithCanonicalMapping.lowercased()
                .replacingOccurrences(of: #"['’]"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"[^\p{L}\p{M}\p{N}]+"#, with: " ", options: .regularExpression)
                .split(separator:" ")
        }
        let target = tokens(expected), heard = tokens(actual)
        if target == heard { return "Genkendte ord matcher teksten. Du bedømmer udtalen." }
        if !heard.isEmpty && target.starts(with:heard) { return "Mulig afkortning. iPhone hørte: " + actual }
        if !target.isEmpty && heard.starts(with:target) && heard.dropFirst(target.count).starts(with:target.prefix(2)) {
            return "Mulig gentagelse. iPhone hørte: " + actual
        }
        return "Mulig forskel i ord eller tal. iPhone hørte: " + actual
    }
}

enum LabPronunciation {
    static func read(_ input: String, language: String) -> String {
        guard input.count <= 16000 else { return input }
        let da = language == "da-DK"
        let numbers = NumberFormatter()
        numbers.locale = Locale(identifier: language)
        numbers.numberStyle = .spellOut
        func words(_ value: Int) -> String { numbers.string(from: NSNumber(value:value)) ?? String(value) }
        var result = input
        func replace(_ pattern: String, _ replacement: ([String]) -> String) {
            guard let re = try? NSRegularExpression(pattern:pattern) else { return }
            let source = result as NSString
            for hit in re.matches(in:result,range:NSRange(location:0,length:source.length)).reversed() {
                let groups = (0..<hit.numberOfRanges).map { hit.range(at:$0).location == NSNotFound ? "" : source.substring(with:hit.range(at:$0)) }
                result = (result as NSString).replacingCharacters(in:hit.range, with:replacement(groups))
            }
        }
        replace(#"(?<![\d:])([01]?\d|2[0-3]):([0-5]\d)(?![\d:])"#) { g in
            guard let hour = Int(g[1]), let minute = Int(g[2]) else { return g[0] }
            if minute == 0 { return words(hour) + (da ? " nul nul" : " hundred") }
            let zero = minute < 10 ? (da ? " nul " : " oh ") : " "
            return words(hour) + zero + words(minute)
        }
        let format = DateFormatter()
        format.locale = numbers.locale
        format.calendar = Calendar(identifier:.gregorian)
        format.dateStyle = .long
        func date(_ year:Int, _ month:Int, _ day:Int, _ original:String) -> String {
            var calendar = Calendar(identifier:.gregorian)
            calendar.timeZone = format.timeZone
            guard let stamp = calendar.date(from:DateComponents(year:year,month:month,day:day)),
                  calendar.component(.day,from:stamp) == day,
                  calendar.component(.month,from:stamp) == month else { return original }
            return format.string(from:stamp)
        }
        replace(#"(?<![\w/-])([0-9]{4})-([0-9]{2})-([0-9]{2})(?![\w/-])"#) { g in
            date(Int(g[1])!,Int(g[2])!,Int(g[3])!,g[0])
        }
        replace(#"(?<![\w/])([0-9]{1,2})/([0-9]{1,2})/([0-9]{4})(?![\w/])"#) { g in
            date(Int(g[3])!,Int(g[da ? 2 : 1])!,Int(g[da ? 1 : 2])!,g[0])
        }
        replace(da ? #"(?<![\w.,])([0-9]{1,3}(?:\.[0-9]{3}){1,3}|[0-9]{1,12})(?:,([0-9]{2}))?\s*(?:kr\.?|DKK)(?!\w)"# : #"(?<![\w.])\$([0-9]{1,3}(?:,[0-9]{3}){1,3}|[0-9]{1,12})(?:\.([0-9]{2}))?(?!\w|[.,][0-9])"#) { g in
            guard let amount = Int(g[1].replacingOccurrences(of:da ? "." : ",",with:"")) else { return g[0] }
            let cents = Int(g[2]) ?? 0
            let unit = da ? (amount == 1 ? " krone" : " kroner") : (amount == 1 ? " dollar" : " dollars")
            return (da && amount == 1 ? "en" : words(amount)) + unit + (cents == 0 ? "" : (da ? " og " : " and ") + words(cents) + (da ? " øre" : cents == 1 ? " cent" : " cents"))
        }
        replace(#"(?<![\w.,])([0-9]{1,6})\s*%(?!\w)"#) { g in
            words(Int(g[1])!) + (da ? " procent" : " percent")
        }
        replace(da ? #"(?<![\d+])(?:\+45[ -]?)?(?:[0-9]{2}[ -]){3}[0-9]{2}(?!\d)"# : #"(?<![\d+])(?:\+1[ -]?)?(?:\([0-9]{3}\) ?|[0-9]{3}[ -])[0-9]{3}[ -][0-9]{4}(?!\d)"#) { g in
            (g[0].hasPrefix("+") ? "plus " : "") + g[0].compactMap { $0.wholeNumberValue }.map(words).joined(separator:" ")
        }
        replace(da ? #"\b(?:kl\.|f\.eks\.|bl\.a\.)(?=\s)"# : #"\b(?:e\.g\.|i\.e\.)(?=\s)"#) {
            ["kl.":"klokken","f.eks.":"for eksempel","bl.a.":"blandt andet","e.g.":"for example","i.e.":"that is"][$0[0]] ?? $0[0]
        }
        return result
    }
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
        case .pocket: return 220
        case .pico: return 130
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
