import Foundation

extension SongStudioSession {
    var assistantContext: AssistantWorkingContext {
        if showRevision, let song = revisionAttempt.flatMap({ attempt in
            (PhoneSongStudio.shared.songs + (catalog?.jobs ?? [])).first { $0.id == attempt.id && $0.state == "completed" }
        }) ?? revisionSource {
            return .init(id: "song:" + song.id.uuidString, kind: .song, title: song.title, fields: [
                .init(name: "style", value: song.prompt), .init(name: "lyrics", value: song.lyrics),
                .init(name: "duration", value: String(song.seconds)), .init(name: "mode", value: "revision")])
        }
        return .init(id: "song:" + draft.id.uuidString, kind: .song, title: draft.title, fields: [
            .init(name: "style", value: draft.prompt), .init(name: "lyrics", value: draft.lyrics),
            .init(name: "duration", value: String(draft.seconds)), .init(name: "mode", value: draft.mode.rawValue),
            .init(name: "reference", value: draft.favorite)])
    }
}
