import Foundation

struct SongRemoval: Decodable {
    let removed: Bool
    let engineMayContinue: Bool?
    let cleanupPending: Bool?
}

enum SongReceiptLookupError: Error { case unsupported }

extension LiveAPI {
    func songStudio() async throws -> SongStudioCatalog { try await moduleJSON("song-studio", timeout: 8) }
    func createSong(_ draft: SongDraft) async throws -> SongJob {
        guard draft.problem == nil else { throw APIError.input }
        var outgoing = draft
        outgoing.preserveRecordedVocal = draft.keepsRecordedVocal
        if outgoing.mode == .remix {
            outgoing.coverStrength = draft.effectiveCoverStrength
            outgoing.lyricsChoice = draft.lyricsChoice ?? .original
        }
        if draft.enhancePrompt { outgoing.prompt = SongPrompt.expanded(draft.prompt, instrumental: draft.instrumental) }
        return try await moduleJSON("song-studio/jobs/" + draft.id.uuidString.lowercased(),
            upload: JSONEncoder().encode(outgoing), timeout: 45)
    }
    func songJob(_ id: UUID) async throws -> SongJob {
        try await moduleJSON("song-studio/jobs/" + id.uuidString.lowercased())
    }
    func findSongReceipt(_ id: UUID) async throws -> SongJob? {
        do {
            let job: SongJob = try await moduleJSON("song-studio/jobs/" + id.uuidString.lowercased(), timeout: 8)
            guard job.id == id else { throw APIError.malformed }
            return job
        } catch APIError.http(404, let problem) where problem?.code == "SONG_JOB_MISSING" {
            return nil
        } catch APIError.http(422, let problem) where problem?.message == "Sangjobbet findes ikke." {
            return nil
        } catch APIError.http(404, _) {
            throw SongReceiptLookupError.unsupported
        }
    }
    func songAudio(_ id: UUID) async throws -> Data {
        struct Audio: Decodable { let audio: Data }
        let value: Audio = try await moduleJSON("song-studio/jobs/" + id.uuidString.lowercased() + "/audio", timeout: 100, maximumBytes: 94_000_000)
        return value.audio
    }
    func removeSong(_ id: UUID) async throws -> SongRemoval {
        let result: SongRemoval = try await moduleJSON("song-studio/jobs/" + id.uuidString.lowercased() + "/remove", upload: Data("{}".utf8))
        guard result.removed else { throw APIError.input }
        return result
    }
}
