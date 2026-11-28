import SwiftUI

// A screen can disappear while the same in-app job keeps its draft and progress.
@MainActor final class SongStudioSession: ObservableObject {
    static let shared = SongStudioSession()
    @Published var revisionSource: SongJob?
    @Published var revisionInstruction = ""
    @Published var revisionAttempt: SongVersion?
    @Published var revisionOnPhone: Bool?
    @Published var showRevision = false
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
    @Published var phoneMusicName = ""
    @Published var phoneVoiceName = ""
    @Published var busy = false
    @Published var notice: String?
    @Published var task: Task<Void, Never>?
    @Published var referenceSources: [AgentWebSources.Source] = []
    @Published var catalogRevision = 0
    @Published var lastPCUpdate: Date?
    @Published var pcStatusUnavailable = false
    private var pcPollInFlight = false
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
