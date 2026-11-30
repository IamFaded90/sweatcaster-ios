import SwiftUI

/// Owns jobs independently of the chat view. Reopening a view never submits a job again.
@MainActor final class AssistantJobs: ObservableObject {
    static let shared = AssistantJobs()
    @Published private(set) var records: [AssistantJobRecord] = []
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private let file = URL.applicationSupportDirectory.appending(path: "FadedAI/Assistant/jobs.json")
    private init() {
        if let data = try? Data(contentsOf: file), data.count < 500_000,
           let saved = try? JSONDecoder().decode([AssistantJobRecord].self, from: data) {
            records = saved
            for index in records.indices { records[index].recoverAfterLaunch() }
        }
    }
    private func persist() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(records).write(to: file, options: [.atomic, .completeFileProtection])
    }
    private func update(_ id: UUID, state: AssistantJobRecord.State, _ message: String, track: MusicTrack? = nil) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].state = state; records[index].message = message
        if let track { records[index].trackID = track.id; records[index].title = track.title }
        do { try persist() } catch { records[index].message += " Status kunne ikke gemmes." }
    }
    func startSong(owner: UUID, original: String, context: AssistantWorkingContext?, api: LiveAPI?) throws -> String {
        guard AssistantSongRequest.accepts(original), original.count <= 1500 else { throw APIError.input }
        if let pending = records.first(where: { $0.owner == owner && $0.prompt == original && ($0.active || $0.state == .waiting) }) { return pending.receipt }
        guard !records.contains(where: \.active), !SongStudioSession.shared.busy, !PhoneSongStudio.shared.busy else { return "En sangopgave kører allerede. Vent, eller stop den først." }
        guard records.count < 100 else { throw AssistantJobError.message("Skjul nogle afsluttede chatopgaver, før du starter flere.") }
        let wording = original.lowercased()
        let phone = wording.contains("på pc") ? false
            : (wording.contains("på iphone") || wording.contains("på telefon")) ? true : SongStudioSession.shared.onPhone
        guard phone || api != nil else { return "Vælg en forbundet PC eller iPhone i Sangstudiet. Ingen opgave er startet." }
        let job = AssistantJobRecord(id: UUID(), owner: owner, prompt: original, phone: phone,
                                     pcTarget: phone ? nil : api?.queueTargetID, autoplay: AssistantSongRequest.autoplay(original), created: .now)
        records.insert(job, at: 0)
        do { try persist() } catch { records.removeAll { $0.id == job.id }; throw error }
        tasks[job.id] = Task {
            defer { tasks[job.id] = nil }
            var submitted = false
            do {
                let session = SongStudioSession.shared
                var draft = SongDraft(); draft.id = job.id; draft.prompt = original; draft.title = "Sang fra chatten"
                let text = original.lowercased()
                draft.instrumental = text.contains("instrumental") || text.contains("uden vokal") || text.contains("uden sang")
                var reference: URL?
                if text.contains("remix") || text.contains("inspiration") {
                    draft.mode = text.contains("remix") ? .remix : .inspiration
                    if let context, context.kind == .song, !context.privateContent,
                       let id = UUID(uuidString: String(context.id.dropFirst(5))),
                       let url = SongLibrary().localURL(SongLibrary.trackID(id)),
                       let source = SongLibrary().storedJob(SongLibrary.trackID(id)) {
                        reference = url; draft.favorite = source.title; draft.lyrics = source.lyrics
                        draft.instrumental = source.instrumental; draft.seconds = min(30, source.seconds)
                    } else if context?.id == session.assistantContext.id, let url = session.phoneMusicURL {
                        reference = url; draft.lyrics = session.draft.lyrics; draft.favorite = session.draft.favorite
                        draft.instrumental = session.draft.instrumental
                        draft.seconds = min(30, session.phoneMusicSeconds ?? 30)
                    } else {
                        throw AssistantJobError.message("Vælg en hentet sang eller lydfil i Sangstudiet først. Jeg har ikke erstattet din reference med en tekstbeskrivelse.")
                    }
                }
                if job.phone {
                    let engine = PhoneSongStudio.shared
                    guard engine.installed else { throw AssistantJobError.message("Hent ACE-Step i Sangstudiet først.") }
                    await engine.refreshReferenceModel()
                    engine.create(draft, musicReference: reference)
                    guard engine.busy else { throw AssistantJobError.message(engine.notice ?? "Sangmotoren startede ikke.") }
                    while engine.busy {
                        try Task.checkCancellation()
                        update(job.id, state: .running, engine.progress.isEmpty ? "Arbejder på iPhone…" : engine.progress)
                        try await Task.sleep(for: .seconds(2))
                    }
                    guard let result = engine.songs.first(where: { $0.id == job.id }) else {
                        throw AssistantJobError.message(engine.notice ?? "Sangen blev ikke færdig.")
                    }
                    try await finish(result, record: job, api: nil)
                } else if let api {
                    if let reference { draft.source = try await SongReferenceAudio.prepare(reference, seconds: 180) }
                    if let problem = draft.problem { throw AssistantJobError.message(problem) }
                    let status = try await api.songStudio()
                    guard status.ready else { throw AssistantJobError.message("PC’ens sangmotor er ikke klar.") }
                    try Task.checkCancellation()
                    update(job.id, state: .running, "Sender sangjobbet til PC’en…")
                    submitted = true
                    // An uncertain submission is recovered by GET with the same id, never another POST.
                    do { _ = try await api.createSong(draft) }
                    catch {
                        try Task.checkCancellation()
                        update(job.id, state: .waiting, "Svaret fra PC’en blev afbrudt. Kontrollerer samme job-id…")
                    }
                    try await followPC(job, api: api)
                }
            } catch is CancellationError {
                if job.phone { PhoneSongStudio.shared.cancel() }
                update(job.id, state: job.phone ? .stopped : .waiting, job.phone ? "Stoppet. Færdige sange er bevaret." : "Statusvisning stoppet. PC-jobbet kan stadig køre; brug Hent status.")
            } catch {
                update(job.id, state: submitted ? .waiting : .failed, error.localizedDescription)
            }
        }
        return "Sangopgave registreret på \(phone ? "iPhone" : "PC"). Følg status i chatten. Job \(job.id). Ikke færdig endnu."
    }
    private func followPC(_ record: AssistantJobRecord, api: LiveAPI) async throws {
        for _ in 0..<900 {
            try Task.checkCancellation()
            let result: SongJob
            do { result = try await api.songJob(record.id) }
            catch {
                try Task.checkCancellation()
                update(record.id, state: .waiting, "PC-status kunne ikke hentes. Hent status igen; samme job genbruges.")
                return
            }
            if result.state == "completed" { try await finish(result, record: record, api: api); return }
            if result.finished { update(record.id, state: .failed, result.notice); return }
            update(record.id, state: .running, result.progressTitle)
            try await Task.sleep(for: .seconds(4))
        }
        update(record.id, state: .waiting, "Statuspausen er nået. Hent status for at følge samme job videre.")
    }
    private func finish(_ result: SongJob, record: AssistantJobRecord, api: LiveAPI?) async throws {
        update(record.id, state: .running, "Kontrollerer og gemmer resultatet…")
        let track: MusicTrack
        if let local = SongLibrary().localURL(SongLibrary.trackID(result.id)) {
            try await AssistantMediaCheck.media(at: local, expectedDuration: result.seconds)
            track = .init(id: SongLibrary.trackID(result.id), title: result.title, artist: "Skabt i FadedAI", duration: result.seconds)
        } else if let api {
            let audio = try await api.songAudio(result.id)
            track = try await AssistantMediaCheck.saveSong(audio, job: result)
        }
        else { throw AssistantJobError.message("Den færdige lydfil mangler.") }
        try Task.checkCancellation()
        MusicLibrary.shared.addGenerated(track)
        update(record.id, state: .completed, "Lydspor og længde kontrolleret. Gemt i dit musikbibliotek.", track: track)
        if record.autoplay { MusicPlayer.shared.play(track) }
    }
    func stop(_ record: AssistantJobRecord) { tasks[record.id]?.cancel() }
    func resume(_ record: AssistantJobRecord, api: LiveAPI?) {
        guard !record.phone, tasks[record.id] == nil, record.state == .waiting, let api, api.queueTargetID == record.pcTarget else { return }
        tasks[record.id] = Task {
            defer { tasks[record.id] = nil }
            do { try await followPC(record, api: api) }
            catch { update(record.id, state: .waiting, "Status blev afbrudt. Jobbet er bevaret.") }
        }
    }
    func hide(_ record: AssistantJobRecord) {
        guard !record.active, record.state != .waiting else { return }
        let previous = records
        records.removeAll { $0.id == record.id }
        do { try persist() } catch { records = previous }
    }
}
enum AssistantJobError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}
