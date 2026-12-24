import SwiftUI

/// Owns jobs independently of the chat view. Reopening a view never submits a job again.
@MainActor final class AssistantJobs: ObservableObject {
    static let shared = AssistantJobs()
    @Published private(set) var records: [AssistantJobRecord] = []
    private var deleting = Set<UUID>()
    private var localVideoID: UUID?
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
    func startSong(owner: UUID, original: String, context: AssistantWorkingContext?, api: LiveAPI?,
                   thread: UUID? = nil, onPhone: Bool? = nil, registered: ((UUID) -> Void)? = nil) throws -> String {
        guard AssistantSongRequest.accepts(original), original.count <= 1500 else { throw APIError.input }
        let wording = original.lowercased()
        let phone = onPhone ?? (wording.contains("på pc") ? false
            : (wording.contains("på iphone") || wording.contains("på telefon")) ? true : SongStudioSession.shared.onPhone)
        if let pending = records.first(where: { $0.matches(original, owner: owner, thread: thread, phone: phone, target: api?.queueTargetID, video: false) }) {
            registered?(pending.id)
            return pending.receipt
        }
        guard !records.contains(where: \.active), !SongStudioSession.shared.busy, !PhoneSongStudio.shared.busy else {
            throw AssistantJobError.message("En medieopgave kører allerede. Vent, eller stop den først.")
        }
        guard records.count < 100 else { throw AssistantJobError.message("Skjul nogle afsluttede chatopgaver, før du starter flere.") }
        guard phone || api != nil else { return "Vælg en forbundet PC eller iPhone i Sangstudiet. Ingen opgave er startet." }
        var entry = AssistantJobRecord(id: UUID(), owner: owner, prompt: original, phone: phone,
                                     pcTarget: phone ? nil : api?.queueTargetID, autoplay: AssistantSongRequest.autoplay(original), created: .now)
        entry.threadID = thread
        let job = entry
        records.insert(job, at: 0)
        do { try persist() } catch { records.removeAll { $0.id == job.id }; throw error }
        registered?(job.id)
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
                    draft.lyrics = try await SongTextAssistant.lyrics(for: draft) { update(job.id, state: .running, $0) }
                    await engine.refreshReferenceModel()
                    try Task.checkCancellation()
                    engine.create(draft, musicReference: reference)
                    guard engine.generatingSongID == job.id else { throw AssistantJobError.message(engine.notice ?? "Sangmotoren startede ikke.") }
                    while engine.generatingSongID == job.id {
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
                    draft.lyrics = try await SongTextAssistant.lyrics(for: draft) { update(job.id, state: .running, $0) }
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
                if job.phone, PhoneSongStudio.shared.generatingSongID == job.id { PhoneSongStudio.shared.cancel() }
                update(job.id, state: submitted ? .waiting : .stopped, submitted ? "Statusvisning stoppet. PC-jobbet kan stadig køre. Brug Hent status." : "Stoppet. Færdige sange er bevaret.")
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
        guard result.id == record.id, !record.isVideo else { throw APIError.malformed }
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
    func stop(_ record: AssistantJobRecord) {
        tasks[record.id]?.cancel()
        if localVideoID == record.id { PhoneVideoStudio.shared.stop() }
    }
    func canResume(_ record: AssistantJobRecord, api: LiveAPI?) -> Bool {
        guard let api, !record.phone, record.state == .waiting, tasks[record.id] == nil,
              api.queueTargetID == record.pcTarget else { return false }
        return records.contains { $0.id == record.id && $0.owner == record.owner &&
            $0.state == .waiting && !$0.phone && $0.pcTarget == record.pcTarget }
    }
    func resume(_ record: AssistantJobRecord, api: LiveAPI?) {
        guard canResume(record, api: api) else { return }
        guard let api else { return }
        update(record.id, state: .running, "Henter status på den eksisterende opgave…")
        tasks[record.id] = Task {
            defer { tasks[record.id] = nil }
            do {
                if record.isVideo { try await followVideo(record, api: api) }
                else { try await followPC(record, api: api) }
            }
            catch { update(record.id, state: .waiting, "Status blev afbrudt. Jobbet er bevaret.") }
        }
    }
    func hide(_ record: AssistantJobRecord) {
        guard !record.active, record.state != .waiting else { return }
        guard records.contains(record), tasks[record.id] == nil, !deleting.contains(record.id),
              record.threadID == nil || (mediaFile(record) == nil &&
              (record.state != .completed || record.phone || record.pcRemoved == true)) else { return }
        let previous = records
        records.removeAll { $0.id == record.id }
        do { try persist() } catch { records = previous }
    }
}
enum AssistantJobError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

extension AssistantJobs {
    func startMedia(_ kind: ChatMediaKind, owner: UUID, thread: UUID, prompt: String, phone: Bool,
                    api: LiveAPI?, context: AssistantWorkingContext?) throws -> UUID {
        let text = prompt.lowercased()
        if phone && text.contains("på pc") || !phone && (text.contains("på iphone") || text.contains("på telefon")) {
            throw AssistantJobError.message("Vælg først den enhed, du nævner i beskeden. Intet er sendt.")
        }
        guard phone || api != nil else { throw AssistantJobError.message("Forbind PC’en først, eller vælg iPhone.") }
        if kind == .song {
            var id: UUID?
            let receipt = try startSong(owner: owner, original: prompt, context: context, api: api,
                                        thread: thread, onPhone: phone) { id = $0 }
            guard let id else { throw AssistantJobError.message(receipt) }
            return id
        }
        guard kind == .video else { throw APIError.input }
        let brief = try PhoneVideoPrompt.validate(prompt).get()
        if let existing = records.first(where: { $0.matches(brief, owner: owner, thread: thread, phone: phone, target: api?.queueTargetID, video: true) }) { return existing.id }
        guard !records.contains(where: \.active) else { throw AssistantJobError.message("Vent på den igangværende medieopgave.") }
        guard records.count < 100 else { throw AssistantJobError.message("Skjul afsluttede opgaver først.") }
        if phone {
            let studio = PhoneVideoStudio.shared
            guard !studio.busy else { throw AssistantJobError.message("Videostudiet er optaget.") }
            studio.refresh()
            guard FadedModelRegistry.chatVideo(preferred: studio.engine) != nil else { throw AssistantJobError.message("Hent en videomodel i Modelcenter først.") }
        }
        let job = AssistantJobRecord(id: UUID(), owner: owner, prompt: brief, phone: phone,
            pcTarget: phone ? nil : api?.queueTargetID, autoplay: false, created: .now,
            title: "Video fra chatten", threadID: thread, video: true)
        records.insert(job, at: 0)
        do { try persist() } catch { records.removeAll { $0.id == job.id }; throw error }
        tasks[job.id] = Task {
            defer { tasks[job.id] = nil }
            var submitted = false
            do {
                try Task.checkCancellation()
                if job.phone {
                    let studio = PhoneVideoStudio.shared
                    guard !studio.busy else { throw AssistantJobError.message("Videostudiet er optaget.") }
                    guard let selected = FadedModelRegistry.chatVideo(preferred: studio.engine) else {
                        throw AssistantJobError.message("Videomodellen blev fjernet. Hent den i Modelcenter.")
                    }
                    update(job.id, state: .running, "Laver video på iPhone med " + selected.title + "…")
                    localVideoID = job.id
                    let url: URL? = await withCheckedContinuation { continuation in
                        studio.generate(prompt: brief, length: studio.length, using: selected) { output in
                            self.localVideoID = nil
                            continuation.resume(returning: output)
                        }
                    }
                    guard let url else {
                        try Task.checkCancellation()
                        throw AssistantJobError.message(studio.notice ?? (studio.status.isEmpty ? "Videoen blev afbrudt. Prøv igen." : studio.status))
                    }
                    try await AssistantMediaCheck.media(at: url, video: true)
                    try completeVideo(job, file: url)
                } else if let api, let target = job.pcTarget {
                    let scope = PCBotToolScope(owner: owner, target: target)
                    try scope.require("studio_video_models", on: api.queueTargetID)
                    let catalog: PCStudioVideoCatalog = try await api.moduleJSON("studio-video", timeout: 45)
                    guard let mode = FadedModelRegistry.textVideoMode(catalog) else {
                        throw AssistantJobError.message("PC’en mangler en klar model til video fra tekst.")
                    }
                    let input = PCStudioVideoInput(id: job.id.uuidString.lowercased(), mode: mode.id, prompt: brief, photos: [], preview: nil)
                    let data = try JSONEncoder().encode(input)
                    try Task.checkCancellation()
                    try scope.require("studio_video_status", on: api.queueTargetID)
                    try scope.require("create_video", on: api.queueTargetID)
                    update(job.id, state: .running, "Sender videoopgaven til PC’en…")
                    submitted = true
                    let created: PCStudioVideoJob = try await api.moduleJSON("studio-video", upload: data, timeout: 80, maximumBytes: 8_000)
                    guard UUID(uuidString: created.id) == job.id else { throw APIError.malformed }
                    try await followVideo(job, api: api)
                }
            } catch {
                if submitted, let failure = error as? APIError, case .http(422, _) = failure {
                    update(job.id, state: .failed, "PC’en afviste videoopgaven. Tjek beskrivelsen og videomodellen.")
                } else if submitted { update(job.id, state: .waiting, "Hent status på den samme PC-opgave. Der sendes ingen ny bestilling.") }
                else if Task.isCancelled { update(job.id, state: .stopped, "Videoen blev stoppet.") }
                else { update(job.id, state: .failed, error.localizedDescription) }
            }
        }
        return job.id
    }

    private func followVideo(_ job: AssistantJobRecord, api: LiveAPI) async throws {
        guard job.isVideo, let target = job.pcTarget else { throw APIError.input }
        let scope = PCBotToolScope(owner: job.owner, target: target)
        let id = job.id.uuidString.lowercased()
        for _ in 0..<900 {
            try Task.checkCancellation()
            try scope.require("studio_video_status", on: api.queueTargetID)
            let result = try await api.studioVideo(id)
            try Task.checkCancellation()
            switch result.state {
            case .failed:
                update(job.id, state: .failed, result.statusTitle)
                return
            case .working:
                update(job.id, state: .running, result.statusTitle)
                try await Task.sleep(for: .seconds(4))
            case .ready:
                try scope.require("studio_video_status", on: api.queueTargetID)
                let tmp = try await api.studioVideoFile(id)
                defer { try? FileManager.default.removeItem(at: tmp) }
                try await AssistantMediaCheck.media(at: tmp, video: true)
                try scope.require("studio_video_status", on: api.queueTargetID)
                let root = PhoneVideoStudio.publicOutput
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                let destination = try LocalFileStore.safeWriteURL(root.appendingPathComponent(job.id.uuidString + ".mp4"), within: root)
                try FileManager.default.moveItem(at: tmp, to: destination)
                try completeVideo(job, file: destination)
                return
            }
        }
        update(job.id, state: .waiting, "Hent status for at følge videoen videre.")
    }

    private func completeVideo(_ job: AssistantJobRecord, file: URL) throws {
        guard let i = records.firstIndex(where: { $0.id == job.id && $0.isVideo }),
              LocalFileStore(root: PhoneVideoStudio.publicOutput).exists(file) else { throw APIError.malformed }
        records[i].videoName = file.lastPathComponent
        guard records[i].checkedVideoName != nil else { throw APIError.malformed }
        update(job.id, state: .completed, "Videoen er gemt på iPhone.")
    }

    func mediaFile(_ job: AssistantJobRecord) -> URL? {
        guard job.state == .completed, job.removed != true else { return nil }
        if job.isVideo {
            guard let name = job.checkedVideoName else { return nil }
            let root = PhoneVideoStudio.publicOutput
            let url = root.appendingPathComponent(name)
            return LocalFileStore(root: root).exists(url) ? url : nil
        }
        guard let track = job.trackID, track == SongLibrary.trackID(job.id),
              let url = SongLibrary().localURL(track),
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink == false else { return nil }
        return url
    }

    func deleteMedia(_ job: AssistantJobRecord, owner: UUID, thread: UUID) throws {
        let unavailable = AssistantJobError.message("Filen er i brug, ændret eller allerede slettet.")
        guard job.belongs(to: owner, thread: thread), let i = records.firstIndex(of: job),
              tasks[job.id] == nil, let url = mediaFile(job),
              !records.contains(where: { $0.id != job.id && $0.isVideo && $0.checkedVideoName == url.lastPathComponent })
        else { throw unavailable }
        if job.isVideo {
            let studio = PhoneVideoStudio.shared
            guard !studio.busy else { throw unavailable }
            try LocalFileStore(root: PhoneVideoStudio.publicOutput).delete(url)
            studio.refresh()
        } else if let track = job.trackID {
            let studio = PhoneSongStudio.shared
            guard !studio.busy, !SongStudioSession.shared.busy else { throw unavailable }
            if let song = studio.songs.first(where: { $0.id == job.id }) {
                guard studio.remove(song) else { throw unavailable }
            } else {
                MusicLibrary.shared.deleteDownload(.init(id: track, title: job.title, artist: "Skabt i FadedAI"))
                guard !SongLibrary().containsStoredFiles(job.id) else { throw unavailable }
            }
        }
        records[i].removed = true
        records[i].message = "Filen er slettet fra iPhone."
        try persist()
    }
}

extension AssistantJobs {
    func deleteRemoteMedia(_ job: AssistantJobRecord, owner: UUID, thread: UUID, api: LiveAPI) async throws {
        guard job.belongs(to: owner, thread: thread), records.contains(job), !job.phone,
              let target = job.pcTarget, target == api.queueTargetID, job.state == .completed,
              job.pcRemoved != true, tasks[job.id] == nil, deleting.insert(job.id).inserted else { throw APIError.input }
        defer { deleting.remove(job.id) }
        if job.isVideo {
            try PCBotToolScope(owner: owner, target: target).require("create_video", on: api.queueTargetID)
            try await api.removeStudioResult("studio-video", id: job.id.uuidString.lowercased())
        } else {
            let receipt = try await api.removeSong(job.id)
            guard receipt.cleanupPending != true, receipt.engineMayContinue != true else {
                throw AssistantJobError.message("PC’en er ikke færdig med oprydningen.")
            }
        }
        guard let i = records.firstIndex(where: { $0.id == job.id && $0.belongs(to: owner, thread: thread) }) else { return }
        records[i].pcRemoved = true
        try persist()
    }
}
