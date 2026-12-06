import SwiftUI

enum AssistantArtifactDestination: Identifiable {
    case song, clip(GamingClip, String, GamingClip?), project(CreativeProject)
    var id: String {
        switch self { case .song: "song"; case .clip(let clip, _, _): clip.id.uuidString
        case .project(let project): project.id.uuidString }
    }
}

struct AssistantArtifactEditor: View {
    let destination: AssistantArtifactDestination
    let api: LiveAPI?
    let model: String
    var body: some View {
        switch destination {
        case .song: SongStudioView(api: api)
        case .clip(let clip, let instruction, let comparison): GamingClipChat(clip: clip, initialInstruction: instruction, comparisonClip: comparison)
        case .project(let project):
            let bot = VillageBot.list(from: MigratedAppData.shared.villageBots).first { $0.id == project.botID }
                ?? VillageBot(id: project.botID, name: "Projektagent")
            CreativeProjectView(bot: bot, model: model, initial: project)
        }
    }
}

@MainActor enum AssistantMediaRevision {
    static func prepare(_ context: AssistantWorkingContext, intent: AssistantRevisionIntent, onPhone: Bool) async throws -> AssistantArtifactDestination? {
        switch context.kind {
        case .song:
            let session = SongStudioSession.shared
            guard !session.busy, !PhoneSongStudio.shared.busy,
                  var id = UUID(uuidString: String(context.id.dropFirst(5))) else { throw AgentWorkspace.Failure.invalid }
            if intent == .previous {
                if let version = SongVersion.Store().read(id) { id = version.parent }
                else if session.draft.id == id, let previous = session.draftBeforeAssistantEdit {
                    session.draft = previous; session.draftBeforeAssistantEdit = nil
                    session.showRevision = false
                    AssistantContextStore.shared.publish(session.assistantContext)
                    return .song
                } else { throw AgentWorkspace.Failure.missing }
            }
            let stored = SongLibrary().storedJob(SongLibrary.trackID(id))
            let parent = SongVersion.Store().read(id).flatMap { SongLibrary().storedJob(SongLibrary.trackID($0.parent)) }
            let songs = PhoneSongStudio.shared.songs + (session.catalog?.jobs ?? []) + [stored, parent].compactMap { $0 }
            if let song = songs.first(where: { $0.id == id && $0.state == "completed" }) {
                session.onPhone = onPhone
                if intent == .compare {
                    guard let version = SongVersion.Store().read(id), let parent = songs.first(where: { $0.id == version.parent && $0.state == "completed" }) else { throw AgentWorkspace.Failure.missing }
                    session.chooseRevision(parent); session.revisionAttempt = version
                } else { session.chooseRevision(song) }
                if case .edit(let instruction) = intent {
                    session.revisionInstruction = instruction; session.autoRevision = true
                }
                AssistantContextStore.shared.publish(session.assistantContext)
                return .song
            }
            if session.draft.id == id, case .edit(let instruction) = intent {
                session.draftBeforeAssistantEdit = session.draft
                session.draft.prompt = String((session.draft.prompt + "\nØnsket ændring: " + instruction).prefix(1_500))
                session.onPhone = onPhone; session.showRevision = false
                return .song
            }
            throw AgentWorkspace.Failure.missing
        case .clip:
            let clips = try await GamingClipStorage.shared.load()
            guard let id = UUID(uuidString: String(context.id.dropFirst(5))),
                  var clip = clips.first(where: { $0.id == id }) else { throw AgentWorkspace.Failure.missing }
            if intent == .previous { clip = try await GamingClipStorage.shared.restorePrevious(id) }
            let instruction: String
            if case .edit(let text) = intent { instruction = text } else { instruction = "" }
            var comparison: GamingClip?
            if intent == .compare {
                comparison = clip.parentID.flatMap { parent in clips.first { $0.id == parent } }
                if comparison == nil, clip.edited != nil { comparison = clip }
                guard comparison != nil else { throw AgentWorkspace.Failure.missing }
            }
            return .clip(clip, instruction, comparison)
        case .project:
            guard let id = UUID(uuidString: String(context.id.dropFirst(8))),
                  var project = try CreativeProject.Store().list().first(where: { $0.id == id && context.available(to: $0.botID) }) else { throw AgentWorkspace.Failure.missing }
            if case .edit(let instruction) = intent { project.brief = String((project.brief + "\nØnsket ændring: " + instruction).prefix(2_000)) }
            return .project(project)
        default: return nil
        }
    }
}
