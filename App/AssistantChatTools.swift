import Foundation

extension ChatView {
    func sharedToolbox(original: String, source: ReplySource) -> AssistantToolRuntime {
        var actions: Set<AssistantToolCatalog.ID> = [.song]
        if openImageStudio != nil { actions.insert(.images) }
        return AssistantToolRuntime(original: original, context: AssistantContextStore.shared.current,
            botID: preferenceOwnerID, api: source == .phone ? nil : api as? LiveAPI,
            actions: actions, mediaOnPC: source == .pc, automaticWorkspaceReads: source == .phone) { action, input in
                switch action {
                case .song:
                    guard !SongStudioSession.shared.busy, !PhoneSongStudio.shared.busy else { return false }
                    SongStudioSession.shared.draft.prompt = String(input.prefix(1_500))
                    showSongStudio = true
                case .images:
                    guard let openImageStudio else { return false }
                    openImageStudio(input)
                default: return false
                }
                return true
            }
    }
}
