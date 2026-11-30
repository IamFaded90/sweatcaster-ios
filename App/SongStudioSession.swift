import SwiftUI

// A screen can disappear while the same in-app job keeps its draft and progress.
@MainActor final class SongStudioSession: ObservableObject {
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
    @Published var originalLyrics: String?
    @Published var busy = false
    @Published var notice: String?
    @Published var task: Task<Void, Never>?
    @Published var referenceSources: [AgentWebSources.Source] = []
    @Published var catalogRevision = 0
    @Published var lastPCUpdate: Date?
    @Published var pcStatusUnavailable = false
    private var pcPollInFlight = false
    func clearPhoneMusic() {
        SongReferenceAudio.discardPhoneCopy(phoneMusicURL)
        phoneMusicURL = nil; phoneMusicName = ""; phoneMusicSeconds = nil
        originalLyrics = nil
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
    func pollPC(_ api: LiveAPI) async {
        guard !busy, !pcPollInFlight, connectionID == api.queueTargetID else { return }
        pcPollInFlight = true
        defer { pcPollInFlight = false }
        let revision = catalogRevision
        do {
            let updated = try await api.songStudio()
            guard !Task.isCancelled, !busy, revision == catalogRevision, connectionID == api.queueTargetID else { return }
            catalog = updated; lastPCUpdate = .now; pcStatusUnavailable = false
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
        guard revisionOnPhone == false, let attempt = revisionAttempt,
              Date().timeIntervalSince(attempt.created) < 120 else { return false }
        return catalog?.jobs.contains(where: { $0.id == attempt.id }) != true
    }
    func handlePhase(_ phase: ScenePhase) {
        if phase != .active && (onPhone || revisionOnPhone == true) { task?.cancel() }
    }
}
