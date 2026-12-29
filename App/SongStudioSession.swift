import SwiftUI

// A screen can disappear while the same in-app job keeps its draft and progress.
@MainActor final class SongStudioSession: ObservableObject {
    struct PendingPCSubmission {
        let receipt: SongPCSubmissionReceipt
        let targetID: String
        let draft: SongDraft?
        var checked = false
        var lookupUnavailable = false
    }

    static let shared = SongStudioSession()
    @Published var revisionSource: SongJob?
    @Published var revisionInstruction = ""
    @Published var revisionAttempt: SongVersion?
    @Published var revisionOnPhone: Bool?
    @Published var showRevision = false
    @Published var autoRevision = false
    @Published var draftBeforeAssistantEdit: SongDraft?
    var appliedInitialID: UUID?
    var connectionID: String?
    @Published var onPhone = true
    @Published var draft = SongDraft()
    @Published var previous: SongDraft?
    @Published var catalog: SongStudioCatalog?
    @Published var favoriteID = ""
    @Published var sourceName = ""
    @Published var voiceName = ""
    @Published var phoneMusicURL: URL?
    @Published var phoneVoiceURL: URL?
    @Published var phoneStyleURL: URL?
    @Published var phoneStyleName = ""
    @Published var phoneMusicName = ""
    @Published var phoneVoiceName = ""
    @Published var phoneMusicSeconds: Double?
    // Keep alternative texts local to this device. They are never encoded in
    // SongDraft or uploaded as part of a different remix, but they ARE
    // persisted in UserDefaults (same small-data pattern as MusicRadioSession)
    // so the editor's history — switching choice and switching back restores
    // the earlier text — survives leaving and reopening the studio.
    private static let lyricDraftsKey = "fadedai.song-studio.lyric-drafts.v1"
    private var lyricDrafts: SongLyricDrafts
    @Published private(set) var importedLyrics: String?

    init() {
        lyricDrafts = SongLyricDrafts.restored(from: UserDefaults.standard.data(forKey: Self.lyricDraftsKey))
    }

    private func persistLyricDrafts() {
        if let data = lyricDrafts.persistedData() {
            UserDefaults.standard.set(data, forKey: Self.lyricDraftsKey)
        }
    }

    /// The only way the persisted lyric history is erased: an explicit user
    /// action (e.g. a future "Ryd tekstkladder" button in the view). Ordinary
    /// navigation and startEditing must never call this.
    func clearLyricDrafts() {
        lyricDrafts = SongLyricDrafts()
        UserDefaults.standard.removeObject(forKey: Self.lyricDraftsKey)
    }

    func startEditing(_ initial: SongDraft) {
        // Deliberately no lyricDrafts reset: opening the studio with a new
        // draft is ordinary navigation, not a request to forget the texts
        // the user kept per lyrics choice. importedLyrics only describes the
        // current import, so it still resets.
        importedLyrics = nil
        draft = initial
    }

    func chooseLyrics(_ choice: SongLyricsChoice, mode: SongMode = .remix) {
        var next = draft
        lyricDrafts.change(&next, mode: mode, choice: choice)
        draft = next
        persistLyricDrafts()
    }

    func receiveOriginalLyrics(_ text: String?) {
        importedLyrics = text
        var next = draft
        lyricDrafts.receive(text, in: &next)
        draft = next
        persistLyricDrafts()
    }
    @Published var busy = false
    @Published var notice: String?
    @Published var task: Task<Void, Never>?
    @Published var referenceSources: [AgentWebSources.Source] = []
    @Published var catalogRevision = 0
    @Published var lastPCUpdate: Date?
    @Published var pcStatusUnavailable = false
    @Published private var pendingPCSubmissions: [String: PendingPCSubmission] = [:]
    private let receipts = SongPCSubmissionReceipt.Store()
    private var recoveredPCJob: UUID?
    var pendingPCSubmission: PendingPCSubmission? {
        connectionID.flatMap { pendingPCSubmissions[$0] }
    }
    func hasPendingPCJob(_ id: UUID) -> Bool {
        pendingPCSubmissions.values.contains { $0.receipt.id == id }
    }
    private var pcPollInFlight = false
    func clearPhoneMusic() {
        SongReferenceAudio.discardPhoneCopy(phoneMusicURL)
        phoneMusicURL = nil; phoneMusicName = ""; phoneMusicSeconds = nil
        importedLyrics = nil
        draft.isolatedVocal = nil
        draft.source = nil; sourceName = ""
    }
    func clearPhoneVoice() {
        SongReferenceAudio.discardPhoneCopy(phoneVoiceURL)
        phoneVoiceURL = nil; phoneVoiceName = ""
        draft.voice = nil; voiceName = ""
    }
    /// Both routes share one owned file. The PC payload is a derived cache.
    func clearStyleReference() {
        SongReferenceAudio.discardPhoneCopy(phoneStyleURL)
        phoneStyleURL = nil; phoneStyleName = ""; draft.styleReference = nil
    }

    func preparePCReferences() async throws {
        if draft.source == nil, let url = phoneMusicURL {
            notice = "Klargør musikreferencen til PC’en…"
            let data = try await SongReferenceAudio.prepare(url, seconds: 180)
            try Task.checkCancellation()
            draft.source = data; sourceName = phoneMusicName
        }
        if draft.voice == nil, let url = phoneVoiceURL {
            notice = "Klargør stemmereferencen til PC’en…"
            let data = try await SongReferenceAudio.prepare(url, seconds: 30)
            try Task.checkCancellation()
            draft.voice = data; voiceName = phoneVoiceName
        }
        if draft.styleReference == nil, let url = phoneStyleURL {
            notice = "Klargør sang B som stilreference…"
            let data = try await SongReferenceAudio.prepare(url, seconds: 30)
            try Task.checkCancellation()
            draft.styleReference = data
        }
    }

    func connectCatalog(_ api: LiveAPI?) {
        guard !busy else { return }
        guard let target = api?.queueTargetID else {
            pcStatusUnavailable = true
            return
        }
        guard connectionID != target else { return }
        connectionID = target
        if pendingPCSubmissions[target] == nil, let receipt = receipts.read(for: target) {
            pendingPCSubmissions[target] = PendingPCSubmission(receipt: receipt, targetID: target, draft: nil)
        }
        catalog = nil; previous = nil; lastPCUpdate = nil; pcStatusUnavailable = false; recoveredPCJob = nil
        catalogRevision &+= 1
    }

    func acceptPCCatalog(_ updated: SongStudioCatalog, from api: LiveAPI) {
        guard connectionID == api.queueTargetID else { return }
        recordSongCompletions(updated.jobs, server: api.queueTargetID)
        catalog = updated; lastPCUpdate = .now; pcStatusUnavailable = false
        if let pending = pendingPCSubmission, updated.jobs.contains(where: { $0.id == pending.receipt.id }) {
            if draft.id == pending.receipt.id { previous = pending.draft }
            acknowledge(pending)
            notice = nil
        }
    }

    /// Only submissions acknowledged on this device are eligible. First
    /// catalog reads, old songs, failures and another PC's jobs stay silent.
    private func recordSongCompletions(_ jobs: [SongJob], server: String) {
        let defaults = UserDefaults.standard
        let key = AppStorageKeys.notificationsActive("song", server: server)
        let before = defaults.stringArray(forKey: key) ?? []
        var tracked = before
        if let id = pendingPCSubmission?.receipt.id, jobs.contains(where: { $0.id == id }),
           !tracked.contains(id.uuidString) {
            tracked.append(id.uuidString)
        }
        for job in jobs where job.finished && tracked.contains(job.id.uuidString) {
            tracked.removeAll { $0 == job.id.uuidString }
            guard job.state == "completed" else { continue }
            let id = job.id.uuidString
            Task { @MainActor in
                await JobNotifications.shared.completed(kind: "song", server: server, id: id,
                                                        title: "Din sang er klar på PC’en")
                FadedHaptics.success()
            }
        }
        if tracked != before { defaults.set(Array(tracked.suffix(100)), forKey: key) }
    }

    func fetchPCCatalog(_ api: LiveAPI, recheckUnavailable: Bool = false) async throws -> SongStudioCatalog {
        let revision = catalogRevision
        let updated = try await api.songStudio()
        guard connectionID == api.queueTargetID, revision == catalogRevision,
              let id = pendingPCSubmission?.receipt.id ?? recoveredPCJob,
              recheckUnavailable || pendingPCSubmission?.lookupUnavailable != true,
              !updated.jobs.contains(where: { $0.id == id }) else { return updated }
        // The catalog only shows the newest 100 jobs. A missing row is not a
        // receipt that the upload failed. Consult the exact ID before retry.
        let job: SongJob?
        do {
            job = try await api.findSongReceipt(id)
        } catch SongReceiptLookupError.unsupported {
            try Task.checkCancellation()
            guard connectionID == api.queueTargetID, revision == catalogRevision else { return updated }
            if var pending = pendingPCSubmission, pending.receipt.id == id {
                pending.lookupUnavailable = true
                pending.checked = false
                pendingPCSubmissions[api.queueTargetID] = pending
            }
            if recoveredPCJob == id { recoveredPCJob = nil }
            return updated
        }
        try Task.checkCancellation()
        guard connectionID == api.queueTargetID, revision == catalogRevision,
              (pendingPCSubmission?.receipt.id ?? recoveredPCJob) == id else { return updated }
        if let job, job.state != "removed" {
            recoveredPCJob = id
            return updated.including(job)
        }
        if var pending = pendingPCSubmission, pending.receipt.id == id {
            if job?.state == "removed" { acknowledge(pending) }
            else {
                pending.lookupUnavailable = false
                pending.checked = true
                pendingPCSubmissions[api.queueTargetID] = pending
            }
        }
        if recoveredPCJob == id { recoveredPCJob = nil }
        return updated
    }

    private func acknowledge(_ pending: PendingPCSubmission) {
        do { try receipts.save(nil, for: pending.targetID) }
        catch { AppDiagnostics.record(error) }
        pendingPCSubmissions[pending.targetID] = nil
    }

    func dismissUnreceivedSong() {
        guard let pending = pendingPCSubmission, pending.draft == nil, pending.checked, !pcStatusUnavailable else { return }
        do {
            try receipts.save(nil, for: pending.targetID)
            pendingPCSubmissions[pending.targetID] = nil
            notice = "Det gamle forsøg blev lukket. Du kan lave en ny sang."
        } catch { notice = "Kvitteringen kunne ikke fjernes. Prøv igen." }
    }

    /// Retry this exact payload and ID after an uncertain response. The PC stores
    /// a single job per ID and returns its existing receipt on a repeated request.
    func submitPCSong(_ input: SongDraft, to api: LiveAPI) async {
        if input.usesIsolatedVocal && catalog?.isolatedVocal != true {
            notice = "Opdatér PC-delen, før du bruger din egen vokal. Kladden er bevaret."
            return
        }
        if input.keepsBacking && catalog?.backingVocalRemix != true {
            notice = "PC’en mangler vokaladskillelse til din musik. Opdatér PC-delen, eller vælg iPhone."
            return
        }
        guard connectionID == api.queueTargetID else {
            notice = "Vælg din PC igen for at sende sangen. Kladden er bevaret."
            return
        }
        let pending = PendingPCSubmission(receipt: .init(id: input.id, title: input.title), targetID: api.queueTargetID, draft: input)
        do { try receipts.save(pending.receipt, for: pending.targetID) }
        catch {
            notice = "Appen kunne ikke gemme uploadkvitteringen. Kladden er bevaret. Prøv igen."
            AppDiagnostics.record(error)
            return
        }
        pendingPCSubmissions[pending.targetID] = pending
        notice = "Sender sangen til PC’en…"
        do {
            let result = try await api.createSong(input)
            guard result.id == input.id else { throw APIError.malformed }
            let accepted = (catalog ?? SongStudioCatalog(ready: true, voiceReference: true, jobs: [])).including(result)
            acceptPCCatalog(accepted, from: api)
            notice = result.notice
        } catch {
            if !Task.isCancelled, let failure = error as? APIError, !failure.ambiguous {
                acknowledge(pending)
                if case let .http(422, problem) = failure, let message = problem?.message, !message.isEmpty {
                    notice = message
                } else {
                    notice = AppErrorPresentation(error).title
                }
            } else {
                pcStatusUnavailable = true
                notice = nil
            }
            if !Task.isCancelled { AppDiagnostics.record(error) }
        }
    }

    /// Submit every version the draft asks for (SongDraft.versionCount).
    /// This is the one helper the view's fresh-create action should call for
    /// a PC song; the pending-retry path must keep calling submitPCSong, so a
    /// lost response retries the exact same job id. Versions go one at a
    /// time: the receipt store and pendingPCSubmissions hold a single
    /// outstanding submission per PC, so each version must be acknowledged —
    /// its job visible in the catalog — before the next is sent. Version 1
    /// keeps the draft's id untouched (the caller has already applied the
    /// needsNewPCJob rule to it); every later version is a genuinely new job
    /// and gets a fresh id. Version 1 keeps the user's title; later versions
    /// get a "· version N" suffix (the pattern SongRevisionChat uses with
    /// "· ny version"), with the title shortened so the total stays within
    /// the backend's 100 characters. The loop stops at the first version that
    /// is not acknowledged and keeps submitPCSong's own notice for that
    /// failure or uncertain response.
    func submitPCSongVersions(_ input: SongDraft, to api: LiveAPI) async {
        let count = min(max(input.versionCount, 1), 4)
        guard count > 1 else { await submitPCSong(input, to: api); return }
        var sent = 0
        for index in 0..<count {
            var version = input
            if index > 0 {
                version.id = UUID()
                let suffix = " · version \(index + 1)"
                version.title = String(input.title.prefix(100 - suffix.count)) + suffix
            }
            await submitPCSong(version, to: api)
            guard catalog?.jobs.contains(where: { $0.id == version.id }) == true else { break }
            sent += 1
        }
        if sent == count {
            notice = "\(count) versioner er sendt til PC’en."
        } else if sent > 0 {
            notice = "\(sent) af \(count) versioner blev sendt til PC’en. " + (notice ?? "Resten blev ikke sendt. Prøv igen.")
        }
    }

    func pollPC(_ api: LiveAPI) async {
        guard !busy, !pcPollInFlight, connectionID == api.queueTargetID else { return }
        pcPollInFlight = true
        defer { pcPollInFlight = false }
        let revision = catalogRevision
        do {
            let updated = try await fetchPCCatalog(api)
            guard !Task.isCancelled, !busy, revision == catalogRevision, connectionID == api.queueTargetID else { return }
            acceptPCCatalog(updated, from: api)
        } catch {
            // An old PC's failed response must not replace the status after a
            // connection change or a newer locally submitted song operation.
            if !Task.isCancelled, revision == catalogRevision, connectionID == api.queueTargetID {
                pcStatusUnavailable = true
            }
        }
    }
    var needsPCStatus: Bool {
        if catalog?.hasActiveJobs == true { return true }
        if let pending = pendingPCSubmission, pending.targetID == connectionID, !pending.checked, !pending.lookupUnavailable { return true }
        guard revisionOnPhone == false, let attempt = revisionAttempt,
              Date().timeIntervalSince(attempt.created) < 120 else { return false }
        return catalog?.jobs.contains(where: { $0.id == attempt.id }) != true
    }
    func handlePhase(_ phase: ScenePhase) {
        if phase != .active && (onPhone || revisionOnPhone == true) { task?.cancel() }
    }
}
