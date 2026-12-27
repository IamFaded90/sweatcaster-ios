import Foundation

enum SongMode: String, CaseIterable, Codable, Identifiable {
    case new, inspiration, remix
    var id: Self { self }
    var title: String { switch self { case .new: "Ny sang"; case .inspiration: "Inspiration"; case .remix: "Remix" } }
}

/// One stereo-linked balance for the whole song. Quiet gaps between vocal
/// lines do not trick the mixer into turning up room tone or stem leakage.
struct SongVocalBalance: Sendable {
    enum Failure: LocalizedError {
        case invalid, vocal, backing, cancellation
        var errorDescription: String? {
            switch self {
            case .invalid: "Vokal og musik kunne ikke aflæses i samme længde og format. Prøv et andet uddrag."
            case .vocal: "Det isolerede vokalspor var for svagt. Vælg et uddrag med tydelig sang, eller slå originalvokalen fra."
            case .backing: "Den nye musik var for svag til et remix. Prøv en anden musikbeskrivelse."
            case .cancellation: "Vokal og musik udlignede hinanden. Prøv et andet uddrag."
            }
        }
    }

    struct Window {
        fileprivate var vocal = 0.0
        fileprivate var backing = 0.0
        fileprivate var count = 0

        mutating func add(vocal: Float, backing: Float) {
            self.vocal += Double(vocal) * Double(vocal)
            self.backing += Double(backing) * Double(backing)
            count += 1
        }
    }

    static let ceiling = Float(pow(10.0, -1.0 / 20)) // ACE's −1 dBFS sample peak
    let vocal: Float
    let backing: Float

    init(windows: [Window]) throws {
        guard !windows.isEmpty, windows.allSatisfy({ $0.count > 0 && $0.vocal.isFinite && $0.backing.isFinite }) else {
            throw Failure.invalid
        }
        // Stereo RMS over 100 ms windows. Ignore sections more than 24 dB
        // below each stem's strongest window. Avoid dividing by silent breaks.
        func activeRMS(_ key: KeyPath<Window, Double>) -> Double {
            let peak = windows.map { $0[keyPath: key] / Double($0.count) }.max() ?? 0
            let floor = peak * pow(10.0, -24.0 / 10)
            var energy = 0.0, samples = 0
            for block in windows where block[keyPath: key] >= floor * Double(block.count) {
                energy += block[keyPath: key]
                samples += block.count
            }
            return sqrt(energy / Double(max(1, samples)))
        }
        let voice = activeRMS(\.vocal)
        let music = activeRMS(\.backing)
        guard voice >= 0.0001 else { throw Failure.vocal }
        guard music >= 0.0001 else { throw Failure.backing }
        // Give the recorded voice 2 dB of space. Bound relative correction
        // to about 12 dB so an unreliable separation cannot bury either part.
        let ratio = min(4, max(0.25, pow(10.0, -2.0 / 20) * voice / music))
        vocal = Float(min(1, 1 / ratio))
        backing = Float(min(1, ratio))
    }

    func sum(vocal: Float, backing: Float) -> Float {
        self.vocal * vocal + self.backing * backing
    }

    /// Measure the actual summed samples first. One constant gain preserves
    /// dynamics without pumping, look-ahead delay or another ambience layer.
    func master(peak: Float) throws -> Float {
        guard peak.isFinite, peak >= 0 else { throw Failure.invalid }
        guard peak > 1e-6 else { throw Failure.cancellation }
        return min(2, Self.ceiling / peak)
    }

    func note(master: Float, newVocal: Bool = false) -> String {
        func change(_ gain: Float) -> String {
            String(format: "%+.1f dB", locale: Locale(identifier: "da_DK"), 20 * log10(Double(gain * master)))
        }
        let label = newVocal ? "Ny vokal" : "Justering af originalvokal"
        return "\(label) \(change(vocal)) · musik \(change(backing)) · uden tilføjet rumklang"
    }
}

enum SongLyricsChoice: String, Codable, CaseIterable, Identifiable {
    case original, new, backing
    var id: Self { self }
    var title: String {
        switch self {
        case .original: return "Behold teksten"
        case .new: return "Ny tekst og musik"
        case .backing: return "Syng til min musik"
        }
    }
}

/// Editor state for the alternative lyrics texts. New songs and inspiration share the free-writing text.
/// The per-choice texts are the editor's history: switching mode or lyrics
/// choice and switching back restores the earlier text (the undo the editor
/// relies on). SongStudioSession persists this value in UserDefaults so the
/// history survives leaving and reopening the studio; it is only cleared by
/// the session's explicit clearLyricDrafts().
struct SongLyricDrafts: Codable {
    private var texts: [SongLyricsChoice: String] = [:]
    private var lastImported: String?

    /// Bounded encoded history for small-data storage. Three choices of at
    /// most 6.000 characters plus one import stay far below this ceiling.
    func persistedData() -> Data? {
        guard let data = try? JSONEncoder().encode(self), data.count <= 100_000 else { return nil }
        return data
    }

    static func restored(from data: Data?) -> SongLyricDrafts {
        guard let data, data.count <= 100_000,
              let value = try? JSONDecoder().decode(SongLyricDrafts.self, from: data) else { return SongLyricDrafts() }
        return value
    }

    private func selection(_ draft: SongDraft) -> SongLyricsChoice {
        draft.mode == .remix ? (draft.lyricsChoice ?? .original) : .new
    }

    mutating func change(_ draft: inout SongDraft, mode: SongMode, choice: SongLyricsChoice) {
        let prior = selection(draft)
        let wasRemix = draft.mode == .remix
        texts[prior] = draft.lyrics
        draft.mode = mode
        if mode == .remix { draft.lyricsChoice = choice }
        let target = selection(draft)
        // A first shortcut from a new song may reuse the user's existing text.
        // Once edited, even deliberately empty alternatives are remembered.
        let firstBacking = !wasRemix && target == .backing
        draft.lyrics = texts[target] ?? (firstBacking ? draft.lyrics : "")
    }

    mutating func receive(_ incoming: String?, in draft: inout SongDraft) {
        guard let incoming, !incoming.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let active = selection(draft) == .original
        let existing = active ? draft.lyrics : texts[.original]
        // Replace a previous automatic fill only when the user has left it intact.
        guard existing == nil || existing == lastImported || (lastImported == nil && existing == "") else { return }
        lastImported = incoming
        texts[.original] = incoming
        if active { draft.lyrics = incoming }
    }
}

/// Song helpers may use a smaller installed model without changing the chat selection.
enum SongTextPreparation {
    struct Model: Equatable {
        let id: String
        let minimumMiB: UInt64
    }
    enum Failure: LocalizedError {
        case unavailable, memory
        var errorDescription: String? {
            switch self {
            case .unavailable: "Ingen lokal tekstmodel er klar. Skriv selv sangteksten, eller vælg Instrumental. Sangmodellen skal ikke hentes igen."
            case .memory: "Tekstforslaget kunne ikke laves med den ledige RAM. Skriv selv sangteksten, eller vælg Instrumental, og prøv igen. Sangmotoren er ikke startet."
            }
        }
    }

    static func candidates(_ models: [Model], preferred: String, availableBytes: UInt64) -> [Model] {
        var seen = Set<String>()
        let eligible = models.filter {
            let size = $0.minimumMiB.multipliedReportingOverflow(by: 1_048_576)
            return seen.insert($0.id).inserted && !size.overflow && size.partialValue <= availableBytes
        }
        // A short text does not need to load a 9B chat model. Prefer the selected
        // model only when it is small; otherwise use the lightest ready option.
        return Array(eligible.sorted {
            let lhsPreferred = $0.id == preferred && $0.minimumMiB <= 2_048
            let rhsPreferred = $1.id == preferred && $1.minimumMiB <= 2_048
            if lhsPreferred != rhsPreferred { return lhsPreferred }
            if $0.minimumMiB != $1.minimumMiB { return $0.minimumMiB < $1.minimumMiB }
            return $0.id < $1.id
        }.prefix(2))
    }

    @MainActor static func run(models: [Model], preferred: String, available: () -> UInt64,
                               generate: (String) async throws -> String) async throws -> String {
        guard !models.isEmpty else { throw Failure.unavailable }
        let choices = candidates(models, preferred: preferred, availableBytes: available())
        for model in choices {
            try Task.checkCancellation()
            guard !candidates([model], preferred: preferred, availableBytes: available()).isEmpty else { continue }
            do { return try await generate(model.id) }
            catch Failure.memory { continue }
        }
        throw Failure.memory
    }
}

struct SongDraft: Codable, Equatable {
    var id = UUID()
    var title = "Min nye sang"
    var prompt = ""
    var lyrics = ""
    var favorite = ""
    var mode = SongMode.new
    var seconds = 30.0
    var instrumental = false
    var language = "da"
    var enhancePrompt = true
    var source: Data?
    var voice: Data?
    var styleReference: Data?
    var coverStrength: Double?
    var lyricsChoice: SongLyricsChoice?
    var preserveRecordedVocal: Bool? = true
    var isolatedVocal: Bool? = nil
    var usesIsolatedVocal: Bool { keepsRecordedVocal && isolatedVocal == true }
    // Advanced musical wishes. They are honest inputs, not decoration:
    // promptWithMetadata() folds every set field into the prompt that is
    // actually sent to the phone engine and the PC API, and versionCount is
    // honoured by SongStudioSession.submitPCSongVersions. The PC backend
    // ignores the raw fields (it only reads its known keys), so the metadata
    // line in the prompt is what carries them to the PC engine.
    var bpm: Int? = nil
    var musicalKey: String? = nil
    var timeSignature: String? = nil
    var versionCount: Int = 1
    var vocalStylePrompt: String? = nil
    var keepsRecordedVocal: Bool { keepsOriginalLyrics && preserveRecordedVocal == true }
    var keepsBacking: Bool { mode == .remix && !instrumental && lyricsChoice == .backing }
    var effectiveCoverStrength: Double { coverStrength ?? 0.8 }
    var keepsOriginalLyrics: Bool { mode == .remix && (lyricsChoice ?? .original) == .original && !instrumental }
    var shouldWriteLyrics: Bool { !instrumental && !keepsOriginalLyrics && lyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The prompt exactly as an engine should receive it: the user's own text
    /// plus one metadata line naming every advanced field that is set, e.g.
    /// "BPM: 120 · Toneart: G-dur · Taktart: 4/4 · Vokalstil: varm og nær".
    /// Blank strings count as unset. With nothing set the prompt is returned
    /// unchanged, so existing songs keep their exact engine input.
    /// versionCount is deliberately absent: it steers how many jobs are
    /// created, not what one job sounds like.
    func promptWithMetadata() -> String {
        var parts: [String] = []
        if let bpm { parts.append("BPM: \(bpm)") }
        if let key = musicalKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            parts.append("Toneart: \(key)")
        }
        if let signature = timeSignature?.trimmingCharacters(in: .whitespacesAndNewlines), !signature.isEmpty {
            parts.append("Taktart: \(signature)")
        }
        if let vocal = vocalStylePrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !vocal.isEmpty {
            parts.append("Vokalstil: \(vocal)")
        }
        guard !parts.isEmpty else { return prompt }
        return prompt + "\n" + parts.joined(separator: " · ")
    }

    func phoneReferenceProblem(sourceSeconds: Double?) -> String? {
        guard mode == .remix, let sourceSeconds else { return nil }
        guard sourceSeconds.isFinite, sourceSeconds >= 10 else {
            return "Vælg mindst 10 sekunders lyd til et remix. En kortere fil kan bruges som inspiration."
        }
        // Allow the same single resampling hop as the native audio loader.
        if seconds > sourceSeconds + 0.04 {
            return "Remixet er længere end lydreferencen. Vælg højst \(Int(sourceSeconds)) sekunder eller en længere lydfil."
        }
        return nil
    }

    static func request(_ text: String) -> SongDraft? {
        let pattern = #"^(?:(?:kan|vil) du (?:lige )?)?(?:lav|skab|skriv) (?:en |et |min |mit |ny |nyt )*(sang|nummer|remix)(?:[ ,:]+(.*))?$"#
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: clean, range: NSRange(clean.startIndex..., in: clean)),
              let kind = Range(match.range(at: 1), in: clean) else { return nil }
        var result = SongDraft()
        result.title = "Min nye sang"
        if clean[kind].lowercased() == "remix" { result.mode = .remix }
        if let range = Range(match.range(at: 2), in: clean) { result.prompt = String(clean[range].prefix(1_500)) }
        return result
    }

    var problem: String? {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.count > 100 { return "Giv sangen en kort titel." }
        if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || prompt.count > 1_500 { return "Beskriv musikken med højst 1.500 tegn." }
        if lyrics.count > 6_000 || favorite.count > 220 { return "Forkort sangteksten eller referencens navn." }
        if !["da", "en"].contains(language) { return "Vælg dansk eller engelsk til sangteksten." }
        if let bpm, !(40...240).contains(bpm) { return "Vælg et tempo mellem 40 og 240 BPM." }
        if let musicalKey, musicalKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || musicalKey.count > 20 { return "Skriv en kort toneart, fx G-dur." }
        if let timeSignature, timeSignature.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || timeSignature.count > 8 { return "Skriv en kort taktart, fx 4/4." }
        if let vocalStylePrompt, vocalStylePrompt.count > 300 { return "Forkort beskrivelsen af vokalstilen til højst 300 tegn." }
        if !(1...4).contains(versionCount) { return "Vælg mellem 1 og 4 versioner." }
        if !seconds.isFinite || !(10...180).contains(seconds) { return "Vælg en længde mellem 10 og 180 sekunder." }
        if mode == .remix && source == nil { return "Vælg selve lydfilen til remix. Favorittens navn er ikke nok." }
        if !effectiveCoverStrength.isFinite || !(0...1).contains(effectiveCoverStrength) { return "Vælg, hvor tæt remixet skal følge originalen." }
        if keepsRecordedVocal && voice != nil { return "Fjern stemmereferencen for at beholde originalens indspillede vokal." }
        if keepsOriginalLyrics && !keepsRecordedVocal && lyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Indsæt originalens tekst, eller vælg en ny tekst under Sangtekst." }
        if let styleReference {
            if mode != .remix || styleReference.isEmpty || styleReference.count > 12_000_000 { return "Vælg en kort stilreference til dit remix." }
            if voice != nil { return "Brug enten sang B som stilreference eller din egen stemmereference." }
        }
        if let source, source.isEmpty || source.count > 36_000_000 { return "Vælg en kortere musikreference." }
        if let voice, voice.isEmpty || voice.count > 12_000_000 { return "Vælg en kortere optagelse af din stemme." }
        if voice != nil && instrumental { return "Slå instrumental fra for at prøve din stemme." }
        if voice != nil && mode == .inspiration && source != nil {
            return "Til en stemmeprøve: brug favoritnavnet og din stilbeskrivelse, eller vælg Remix med en lydfil."
        }
        return nil
    }
}

extension SongDraft {
    private enum CodingKeys: String, CodingKey {
        case id, title, prompt, lyrics, favorite, mode, seconds, instrumental, language, enhancePrompt
        case source, voice, styleReference, coverStrength, lyricsChoice, preserveRecordedVocal, isolatedVocal
        case bpm, musicalKey, timeSignature, versionCount, vocalStylePrompt
    }

    /// Hand-written decoding so drafts saved before the advanced fields
    /// existed still load: the synthesised decoder would reject a missing
    /// non-optional versionCount even though it has a default value.
    /// Encoding matches the previous synthesised output key for key
    /// (optionals are omitted when nil).
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try box.decodeIfPresent(String.self, forKey: .title) ?? "Min nye sang"
        prompt = try box.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        lyrics = try box.decodeIfPresent(String.self, forKey: .lyrics) ?? ""
        favorite = try box.decodeIfPresent(String.self, forKey: .favorite) ?? ""
        mode = try box.decodeIfPresent(SongMode.self, forKey: .mode) ?? .new
        seconds = try box.decodeIfPresent(Double.self, forKey: .seconds) ?? 30
        instrumental = try box.decodeIfPresent(Bool.self, forKey: .instrumental) ?? false
        language = try box.decodeIfPresent(String.self, forKey: .language) ?? "da"
        enhancePrompt = try box.decodeIfPresent(Bool.self, forKey: .enhancePrompt) ?? true
        source = try box.decodeIfPresent(Data.self, forKey: .source)
        voice = try box.decodeIfPresent(Data.self, forKey: .voice)
        styleReference = try box.decodeIfPresent(Data.self, forKey: .styleReference)
        coverStrength = try box.decodeIfPresent(Double.self, forKey: .coverStrength)
        lyricsChoice = try box.decodeIfPresent(SongLyricsChoice.self, forKey: .lyricsChoice)
        // No ?? true here: the previous synthesised decoder also turned a
        // missing key into nil, and nil vs. true changes keepsRecordedVocal.
        isolatedVocal = try box.decodeIfPresent(Bool.self, forKey: .isolatedVocal)
        preserveRecordedVocal = try box.decodeIfPresent(Bool.self, forKey: .preserveRecordedVocal)
        bpm = try box.decodeIfPresent(Int.self, forKey: .bpm)
        musicalKey = try box.decodeIfPresent(String.self, forKey: .musicalKey)
        timeSignature = try box.decodeIfPresent(String.self, forKey: .timeSignature)
        versionCount = try box.decodeIfPresent(Int.self, forKey: .versionCount) ?? 1
        vocalStylePrompt = try box.decodeIfPresent(String.self, forKey: .vocalStylePrompt)
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        try box.encode(id, forKey: .id)
        try box.encode(title, forKey: .title)
        try box.encode(prompt, forKey: .prompt)
        try box.encode(lyrics, forKey: .lyrics)
        try box.encode(favorite, forKey: .favorite)
        try box.encode(mode, forKey: .mode)
        try box.encode(seconds, forKey: .seconds)
        try box.encode(instrumental, forKey: .instrumental)
        try box.encode(language, forKey: .language)
        try box.encode(enhancePrompt, forKey: .enhancePrompt)
        try box.encodeIfPresent(source, forKey: .source)
        try box.encodeIfPresent(voice, forKey: .voice)
        try box.encodeIfPresent(styleReference, forKey: .styleReference)
        try box.encodeIfPresent(coverStrength, forKey: .coverStrength)
        try box.encodeIfPresent(lyricsChoice, forKey: .lyricsChoice)
        try box.encodeIfPresent(isolatedVocal, forKey: .isolatedVocal)
        try box.encodeIfPresent(preserveRecordedVocal, forKey: .preserveRecordedVocal)
        try box.encodeIfPresent(bpm, forKey: .bpm)
        try box.encodeIfPresent(musicalKey, forKey: .musicalKey)
        try box.encodeIfPresent(timeSignature, forKey: .timeSignature)
        try box.encode(versionCount, forKey: .versionCount)
        try box.encodeIfPresent(vocalStylePrompt, forKey: .vocalStylePrompt)
    }
}

extension SongDraft {
    /// Recreate an editable draft from a finished job, e.g. for a
    /// "Lav en ny version ud fra denne" action. The draft gets a fresh id:
    /// reusing the job's id would collide with the existing song and break
    /// the idempotency rule in needsNewPCJob.
    /// Honest limits: SongJob stores no language, lyricsChoice, cover
    /// strength or reference audio, and the advanced fields live only inside
    /// the job's prompt text — so language falls back to "da", the remix
    /// choices fall back to their defaults, no audio references are restored,
    /// and bpm/key/time signature/vocal style are not parsed back out of the
    /// prompt (the prompt, including any metadata line, is carried over
    /// verbatim, so the wishes still reach the engine on regeneration).
    /// engineLabel is a fact about the finished job, never a draft input,
    /// and is not transferred. enhancePrompt is turned off because the job's
    /// prompt is already the expanded engine prompt.
    static func fromJob(_ job: SongJob) -> SongDraft {
        var draft = SongDraft()
        draft.title = job.title
        draft.prompt = job.prompt
        draft.lyrics = job.lyrics
        draft.favorite = job.favorite
        draft.mode = job.mode
        draft.seconds = job.seconds
        draft.instrumental = job.instrumental
        draft.enhancePrompt = false
        return draft
    }
}

/// The engine names the code itself uses for its routes and profiles.
/// A job's engineLabel is stamped once, at creation, from the route that
/// actually ran — never guessed later from where the job is displayed.
enum SongEngineLabel {
    /// PhoneSongStudio's on-device ACE-Step (SongStudioView: "ACE-Step 1.5 · iPhone").
    static let phone = "ACE-Step 1.5 · iPhone"
    /// The paired PC's song-studio route; the backend service is "ACE-Step API".
    static let pc = "PC · ACE-Step"
    /// The separate PC profile route in PCMediaProfiles (song-studio/pc-models).
    /// That route returns a temporary file, not a SongJob, so this mapping is
    /// the integration point for the day it creates jobs: every non-Flash
    /// profile runs through WanGP (wgp.py), the Flash profile through
    /// audio.cpp. Display names are PCMediaProfiles' own choice titles.
    static func pcProfile(model: String) -> String? {
        switch model {
        case "ace_step_v1_5_turbo_lm_1_7b": return "WanGP · ACE-Step 1.5 Turbo 2B · 1.7B LM"
        case "ace_music_v1_flash": return "ACE Music V1 Flash"
        default: return nil
        }
    }
}

enum SongAudioFailure {
    enum Operation { case generation, referenceImport }

    static func message(_ error: Error, operation: Operation = .generation) -> String {
        let native = error as NSError
        // Core Audio reports invalid/incomplete containers as 'dta?'. This can
        // occur before ACE has started, including while importing for the PC.
        if ["com.apple.coreaudio.avfaudio", NSOSStatusErrorDomain].contains(native.domain),
           [1685348671, 1954115647, 1718449215].contains(native.code) {
            return "Lydfilens format kunne ikke læses. Hent filen helt ned i Filer, og vælg den igen. Prøv ellers en anden lydfil: MP3, M4A/AAC, WAV, FLAC, AIFF eller CAF."
        }
        if native.domain == NSCocoaErrorDomain {
            switch native.code {
            case CocoaError.fileReadNoPermission.rawValue, CocoaError.fileReadNoSuchFile.rawValue:
                return "Lydfilen er ikke tilgængelig. Vælg den igen via Vælg lydfil; en fil i iCloud skal hentes til telefonen først."
            case CocoaError.fileWriteOutOfSpace.rawValue:
                return "Der mangler lagerplads til sangens lydfiler. Frigør plads, og prøv igen."
            case CocoaError.fileReadCorruptFile.rawValue:
                return "Lydfilen kunne ikke læses. Prøv en anden lydfil: MP3, M4A/AAC, WAV, FLAC, AIFF eller CAF."
            default: break
            }
        }
        if let explanation = (error as? LocalizedError)?.errorDescription, !explanation.isEmpty {
            return explanation
        }
        if operation == .referenceImport {
            return "Lydfilen kunne ikke indlæses som reference. Sangmotoren er ikke startet. Vælg filen igen. Fejlkode: \(native.domain) \(native.code)."
        }
        return "Sangmotoren på iPhone stoppede. Prøv igen, eller vælg lydfilen på ny. Fejlkode: \(native.domain) \(native.code)."
    }
}

struct SongJob: Codable, Identifiable, Equatable {
    let id: UUID
    let title: String
    let prompt: String
    struct TimedLine: Codable, Equatable, Sendable {
        let start: Double
        let end: Double
        let text: String
    }
    var timedLyrics: [TimedLine]? = nil
    let lyrics: String
    let favorite: String
    let mode: SongMode
    let seconds: Double
    let instrumental: Bool
    let state: String
    let notice: String
    let created: Double
    var progress: SongJobProgress? = nil
    /// Which engine actually made this job (see SongEngineLabel), stamped at
    /// creation. Jobs saved before this field existed decode as nil; the
    /// view shows "Ukendt motor" for them rather than guessing a route.
    var engineLabel: String? = nil
    var finished: Bool { ["completed", "failed", "removed"].contains(state) }
}

extension SongDraft {
    /// Called only when the user presses Create. An acknowledged terminal job
    /// needs a fresh ID; a lost response must keep its ID for idempotent recovery.
    func needsNewPCJob(previous: SongDraft?, knownJob: SongJob?) -> Bool {
        if let knownJob, knownJob.id == id, knownJob.finished { return true }
        guard let previous else { return false }
        var comparison = self
        comparison.id = previous.id
        return comparison != previous
    }
}

/// Bind the confirmation to the job and machine the user saw. A PC job may
/// finish while the dialog is open, or another machine may replace the catalog.
struct SongRemovalRequest {
    let job: SongJob
    let computer: String?

    func stillMatches(local: [SongJob], remote: [SongJob], connected: String?) -> Bool {
        let onPhone = local.filter { $0.id == job.id }
        let onComputer = remote.filter { $0.id == job.id }
        if let computer {
            guard !computer.isEmpty, computer == connected, onPhone.isEmpty else { return false }
        } else if !onComputer.isEmpty { return false }
        let matches = computer == nil ? onPhone : onComputer
        guard matches.count == 1, let live = matches.first else { return false }
        return live.created == job.created && live.title == job.title && live.state == job.state
    }
}

struct SongJobProgress: Codable, Equatable {
    let stage: String
    let updated: Double
    let lastChecked: Double?
}

extension SongJob {
    var progressStep: Int {
        if state == "completed" { return 4 }
        switch progress?.stage ?? state {
        case "preparing", "submitting", "separating": return 1
        case "rendering": return 2
        case "saving", "mixing": return 3
        default: return 0
        }
    }
    var progressTitle: String {
        if state == "failed" { return "Sangen kunne ikke laves" }
        return ["I kø på PC’en", "Klargør musikmotoren", "Skaber din sang", "Gør lyden klar", "Sangen er klar"][progressStep]
    }
}

struct SongStudioCatalog: Decodable {
    let ready: Bool
    let voiceReference: Bool
    let jobs: [SongJob]
    var remixControls: Bool? = nil
    var recordedVocalRemix: Bool? = nil
    var backingVocalRemix: Bool? = nil
    var isolatedVocal: Bool? = nil
    var songParameters: Bool? = nil
    var hasActiveJobs: Bool { jobs.contains { !$0.finished } }

    func including(_ job: SongJob) -> Self {
        .init(ready: ready, voiceReference: voiceReference, jobs: [job] + jobs.filter { $0.id != job.id },
              remixControls: remixControls, recordedVocalRemix: recordedVocalRemix, backingVocalRemix: backingVocalRemix, isolatedVocal: isolatedVocal, songParameters: songParameters)
    }
}

struct SongPCSubmissionReceipt: Codable, Equatable {
    let id: UUID
    let title: String

    struct Store {
        var root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FadedAI/SongReceipts", isDirectory: true)

        func read(for target: String) -> SongPCSubmissionReceipt? {
            guard let file = try? location(target),
                  let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 4_096,
                  let data = try? Data(contentsOf: file) else { return nil }
            return try? JSONDecoder().decode(SongPCSubmissionReceipt.self, from: data)
        }

        func save(_ receipt: SongPCSubmissionReceipt?, for target: String) throws {
            let file = try location(target)
            if let receipt {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                try JSONEncoder().encode(receipt).write(to: file, options: [.atomic, .completeFileProtection])
            } else {
                do { try FileManager.default.removeItem(at: file) }
                catch CocoaError.fileNoSuchFile { }
            }
        }

        private func location(_ target: String) throws -> URL {
            guard target.utf8.count == 64, target.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
            else { throw CocoaError(.fileWriteInvalidFileName) }
            return root.appendingPathComponent(target + ".json", isDirectory: false)
        }
    }
}

struct SongLibrary {
    var root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("FadedAI/Songs", isDirectory: true)
    private static let remixOriginalSuffix = "original.wav"
    private static let remixOriginalSize = 45...70_000_000
    static func trackID(_ id: UUID) -> String { "faded-song-" + id.uuidString.lowercased() }
    func storedJob(_ trackID: String) -> SongJob? {
        guard let audio = localURL(trackID) else { return nil }
        let metadata = audio.deletingPathExtension().appendingPathExtension("json")
        guard let size = try? metadata.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= 100_000, let data = try? Data(contentsOf: metadata),
              let job = try? JSONDecoder().decode(SongJob.self, from: data),
              Self.trackID(job.id) == trackID else { return nil }
        return job
    }
    func localURL(_ id: String) -> URL? {
        guard id.hasPrefix("faded-song-"), let key = UUID(uuidString: String(id.dropFirst(11))) else { return nil }
        let file = root.appendingPathComponent(key.uuidString.lowercased() + ".wav")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    /// Keep a private copy of the input used for this particular remix. The
    /// draft's reference may be replaced as soon as the user begins another song.
    func remixOriginalURL(for id: UUID) -> URL? {
        let file = storedFile(id, suffix: Self.remixOriginalSuffix)
        return Self.isRemixOriginal(file) ? file : nil
    }

    func preserveRemixOriginal(for id: UUID, from source: URL) async throws {
        try await preserveRemixOriginal(for: id) { file in
            guard Self.isRemixOriginal(source) else { throw CocoaError(.fileReadCorruptFile) }
            try FileManager.default.copyItem(at: source, to: file)
        }
    }

    func preserveRemixOriginal(for id: UUID, bytes: Data) async throws {
        try await preserveRemixOriginal(for: id) { file in
            guard Self.remixOriginalSize.contains(bytes.count), Self.isWAVHeader(bytes) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try bytes.write(to: file, options: [.atomic, .completeFileProtection])
        }
    }

    private func preserveRemixOriginal(for id: UUID, write: @escaping @Sendable (URL) throws -> Void) async throws {
        let destination = storedFile(id, suffix: Self.remixOriginalSuffix)
        let work = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            if Self.isRemixOriginal(destination) { return }
            let manager = FileManager.default
            let directory = destination.deletingLastPathComponent()
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            let staged = directory.appendingPathComponent(".original-" + UUID().uuidString + ".wav")
            defer { try? manager.removeItem(at: staged) }
            try write(staged)
            guard Self.isRemixOriginal(staged) else { throw CocoaError(.fileReadCorruptFile) }
            #if canImport(UIKit)
            try manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: staged.path)
            #endif
            try Task.checkCancellation()
            do { try manager.moveItem(at: staged, to: destination) }
            catch {
                // A concurrent retry may have already saved this UUID's reference.
                guard Self.isRemixOriginal(destination) else { throw error }
            }
        }
        try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    private static func isRemixOriginal(_ file: URL) -> Bool {
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, remixOriginalSize.contains(size),
              let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 12) else { return false }
        return isWAVHeader(header)
    }

    private static func isWAVHeader(_ bytes: Data) -> Bool {
        bytes.count >= 12 && bytes.prefix(4) == Data("RIFF".utf8) && bytes.dropFirst(8).prefix(4) == Data("WAVE".utf8)
    }

    private func storedFile(_ id: UUID, suffix: String) -> URL {
        root.appendingPathComponent(id.uuidString.lowercased() + "." + suffix)
    }

    func save(_ audio: Data, job: SongJob) throws -> MusicTrack {
        guard job.state == "completed", audio.count > 44, audio.count <= 70_000_000,
              audio.prefix(4) == Data("RIFF".utf8), audio[8..<12] == Data("WAVE".utf8) else { throw CocoaError(.fileReadCorruptFile) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent(job.id.uuidString.lowercased() + ".wav")
        try audio.write(to: file, options: [.atomic, .completeFileProtection])
        try JSONEncoder().encode(job).write(to: file.deletingPathExtension().appendingPathExtension("json"), options: .atomic)
        return .init(id: Self.trackID(job.id), title: job.title, artist: "Skabt i FadedAI", duration: job.seconds)
    }
    /// Keep large on-device results on disk instead of making another complete RAM copy.
    func saveFile(_ source: URL, job: SongJob) throws -> MusicTrack {
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard job.state == "completed", values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, (45...70_000_000).contains(size) else { throw CocoaError(.fileReadCorruptFile) }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let header = try input.read(upToCount: 12) ?? Data()
        guard header.count == 12, header.prefix(4) == Data("RIFF".utf8), header[8..<12] == Data("WAVE".utf8) else { throw CocoaError(.fileReadCorruptFile) }
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let target = root.appendingPathComponent(job.id.uuidString.lowercased() + ".wav")
        let metadata = target.deletingPathExtension().appendingPathExtension("json")
        let staged = root.appendingPathComponent(".song-" + UUID().uuidString + ".wav")
        defer { try? manager.removeItem(at: staged) }
        guard !manager.fileExists(atPath: target.path), !manager.fileExists(atPath: metadata.path) else { throw CocoaError(.fileWriteFileExists) }
        try manager.copyItem(at: source, to: staged)
        guard try staged.resourceValues(forKeys: [.fileSizeKey]).fileSize == size else { throw CocoaError(.fileReadCorruptFile) }
        #if canImport(UIKit)
        try manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: staged.path)
        #endif
        try manager.moveItem(at: staged, to: target)
        do { try JSONEncoder().encode(job).write(to: metadata, options: [.atomic, .completeFileProtection]) }
        catch { try? manager.removeItem(at: target); throw error }
        return .init(id: Self.trackID(job.id), title: job.title, artist: "Skabt i FadedAI", duration: job.seconds)
    }
    /// Restore local results after an interrupted update of the song list.
    func recoverPhoneSongs() -> [SongJob] {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { return [] }
        return files.compactMap { file in
            guard file.pathExtension == "json", let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  let attributes = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  attributes.isRegularFile == true, let size = attributes.fileSize, (1...100_000).contains(size),
                  let data = try? Data(contentsOf: file), let job = try? JSONDecoder().decode(SongJob.self, from: data),
                  job.id == id, job.state == "completed", job.notice.hasPrefix("Lavet på denne iPhone"),
                  localURL(Self.trackID(id)) != nil else { return nil }
            return job
        }.sorted { $0.created > $1.created }
    }
    func containsStoredFiles(_ id: UUID) -> Bool {
        ["wav", "json", "png", Self.remixOriginalSuffix].contains { ext in
            FileManager.default.fileExists(atPath: storedFile(id, suffix: ext).path)
        }
    }
    func remove(_ id: UUID) throws {
        for ext in ["wav", "json", "png", Self.remixOriginalSuffix] {
            let file = storedFile(id, suffix: ext)
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
    }
}
