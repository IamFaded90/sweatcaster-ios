import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Only LabEleven.swift is needed. The test target has no credentials, no
// Keychain and no network fallback. Audio payloads are format fixtures.
@main @MainActor enum LabElevenChecks {
    typealias API = LabEleven
    typealias Failure = LabElevenFailure
    static let key = "test-only-private-000000000"
    static let otherKey = "test-only-private-111111111"
    static let mp3 = Data("ID3fixture-01234".utf8)
    static let wav = Data("RIFF1234WAVEabcd".utf8)

    static func fail<T>(_ expected: Failure, _ operation: () async throws -> T) async {
        do {
            _ = try await operation()
            fatalError("Expected \(expected)")
        } catch {
            precondition((error as? Failure) == expected)
            precondition(!error.localizedDescription.contains(key) && !error.localizedDescription.contains(otherKey))
        }
    }

    static func reply(_ request: URLRequest, _ body: String, _ status: Int = 200) -> API.Reply {
        API.Reply(status: status, url: request.url, mime: "application/json", data: Data(body.utf8))
    }

    static func main() async throws {
        let owner = UUID(), other = UUID()
        var requests: [URLRequest] = []
        var mayRead = true
        let catalog = """
        {"voices":[
          {"voice_id":"realVoice","name":"Prøve","category":"cloned",
           "preview_url":"https://storage.googleapis.com/eleven-public-prod/thing/voices/previewAsset/preview.mp3"},
          {"voice_id":"design","category":"generated","preview_url":"https://example.net/voices/design/test.mp3"},
          {"voice_id":"invalidPreview","preview_url":"https://storage.googleapis.com/eleven-public-prod/other/voices/invalidPreview/../test.mp3"},
          {"voice_id":"invalidPreview","name":"Duplicate"},
          {"voice_id":"../../other"},
          {"voice_id":"notShared","preview_url":"http://storage.googleapis.com/eleven-public-prod/x/voices/notShared/clip.mp3"}
        ],"has_more":true,"next_page_token":"A+b/C=="}
        """
        API.mock = { request in
            requests.append(request)
            let url = request.url!
            precondition(url.scheme == "https")
            precondition(!url.absoluteString.contains(key) && !url.absoluteString.contains(otherKey))
            let header = request.value(forHTTPHeaderField: "xi-api-key")
            if url.host == "storage.googleapis.com" {
                precondition(header == nil && request.httpBody == nil)
                return .init(status: 200, url: url, mime: "audio/mpeg", data: mp3)
            }
            precondition(url.host == "api.elevenlabs.io" && [key, otherKey].contains(header ?? ""))
            switch url.path {
            case "/v2/voices":
                precondition(url.query!.contains("voice_type=personal"))
                if url.query!.contains("next_page_token=") {
                    let cursor = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                        .first { $0.name == "next_page_token" }?.value
                    precondition(cursor == "A+b/C==" && url.query!.contains("%2B"))
                    return reply(request, #"{"voices":[{"voice_id":"other"}],"has_more":false}"#)
                }
                return reply(request, catalog)
            case "/v1/voices/realVoice":
                return reply(request, """
                {"voice_id":"realVoice","category":"cloned","is_owner":\(mayRead),
                 "samples":[{"sample_id":"sample1","file_name":"Optagelse.wav","size_bytes":16},
                            {"sample_id":"../bad"},{"sample_id":"tooBig","size_bytes":20000001}]}
                """)
            case "/v1/voices/realVoice/samples/sample1/audio":
                return .init(status: 200, url: url, mime: "audio/wav", data: wav)
            case "/v1/history":
                precondition(url.query!.contains("source=TTS"))
                if url.query!.contains("start_after_history_item_id=audio1") {
                    return reply(request, #"{"history":[],"has_more":false}"#)
                }
                return reply(request, """
                {"history":[{"history_item_id":"audio1","voice_name":"Anden","date_unix":1770050000,"text":"ignored"}],
                 "has_more":true,"last_history_item_id":"audio1"}
                """)
            case "/v1/history/audio1/audio":
                return .init(status: 200, url: url, mime: "application/octet-stream", data: mp3)
            case "/v1/text-to-speech/realVoice":
                precondition(url.query == "output_format=mp3_44100_128" && request.httpMethod == "POST")
                let payload = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String:String]
                precondition(payload == ["text":"Min tekst.", "model_id":"eleven_multilingual_v2"])
                return .init(status: 200, url: url, mime: "audio/mpeg", data: mp3)
            default: fatalError("Unexpected route")
            }
        }

        precondition(!API.connected(owner: owner))
        await fail(.key) { try await API.voices(owner: owner, newKey: key + "\nunsafe") }
        precondition(requests.isEmpty)
        let first = try await API.voices(owner: owner, newKey: key)
        precondition(first.items.count == 4 && first.next != nil && API.connected(owner: owner))
        precondition(first.items.map(\.hasPreview) == [true, false, false, false])
        let selected = first.items[0]
        let next = try await API.voices(owner: owner, after: first.next)
        precondition(next.items.count == 1 && next.next == nil)
        let preview = try await API.preview(owner: owner, voice: selected)
        precondition(preview == mp3)
        await fail(.unavailable) { try await API.preview(owner: owner, voice: first.items[1]) }
        await fail(.original) { try await API.samples(owner: owner, voice: first.items[1]) }
        mayRead = false
        await fail(.original) { try await API.samples(owner: owner, voice: selected) }
        mayRead = true
        let originals = try await API.samples(owner: owner, voice: selected)
        precondition(originals.count == 1)
        let before = requests.count
        await fail(.original) { try await API.original(owner: owner, sample: originals[0], authorized: false) }
        precondition(requests.count == before)
        let source = try await API.original(owner: owner, sample: originals[0], authorized: true)
        precondition(source.ext == "wav" && source.data == wav)
        print("PASS ElevenLabs · personal pagination, public preview without key, owner and sample approval")

        let history = try await API.history(owner: owner)
        precondition(history.items.count == 1 && history.next != nil)
        let last = try await API.history(owner: owner, after: history.next)
        precondition(last.next == nil && last.items.isEmpty)
        let audio = try await API.download(owner: owner, item: history.items[0])
        precondition(audio == mp3)
        await fail(.sensitive) { try await API.audio(owner: owner, id: selected.id, text: key) }
        await fail(.size) { try await API.audio(owner: owner, id: selected.id, text: String(repeating: "A", count: 1001)) }
        await fail(.changed) { try await API.audio(owner: other, id: selected.id, text: "Min tekst.") }
        precondition(requests.allSatisfy { $0.httpMethod == "GET" })
        let spoken = try await API.audio(owner: owner, id: selected.id, text: "Min tekst.")
        precondition(spoken == mp3 && requests.filter { $0.httpMethod == "POST" }.count == 1)
        print("PASS ElevenLabs · speech archive, cursor, MP3, sensitive and oversized text, single POST")

        _ = try await API.voices(owner: other, newKey: otherKey)
        let originalMock = API.mock
        API.mock = { request in reply(request, key, 401) }
        await fail(.key) { try await API.voices(owner: owner, newKey: otherKey) }
        API.mock = { request in reply(request, #"{"voices":[{"voice_id":"../bad"}],"has_more":false}"#) }
        await fail(.invalid) { try await API.voices(owner: owner, newKey: otherKey) }
        API.mock = { request in
            withUnsafeCurrentTask { $0?.cancel() }
            return reply(request, catalog)
        }
        let cancelled = await Task { @MainActor in
            do { _ = try await API.voices(owner: owner, newKey: otherKey); return false }
            catch { return error is CancellationError }
        }.value
        precondition(cancelled)
        API.mock = originalMock
        _ = try await API.audio(owner: owner, id: selected.id, text: "Min tekst.")
        precondition(requests.last?.value(forHTTPHeaderField: "xi-api-key") == key)
        _ = try await API.voices(owner: owner, newKey: otherKey)
        await fail(.changed) { try await API.audio(owner: owner, id: selected.id, text: "Min tekst.") }
        await fail(.changed) { try await API.voices(owner: owner, after: first.next) }
        await fail(.changed) { try await API.download(owner: owner, item: history.items[0]) }
        await fail(.changed) { try await API.original(owner: owner, sample: originals[0], authorized: true) }
        let active = try await API.voices(owner: owner).items[0]
        API.mock = { request in
            try API.purge(owner: owner)
            return .init(status: 200, url: request.url, mime: "audio/mpeg", data: mp3)
        }
        await fail(.changed) { try await API.audio(owner: owner, id: active.id, text: "Min tekst.") }
        precondition(!API.connected(owner: owner) && API.connected(owner: other))
        await fail(.changed) { try await API.voices(owner: owner) }
        API.mock = { request in
            try API.purge(owner: owner)
            return reply(request, catalog)
        }
        await fail(.changed) { try await API.voices(owner: owner, newKey: key) }
        precondition(!API.connected(owner: owner))
        print("PASS ElevenLabs · revoke during playback and pairing, key rotation, failed replacement, bot isolation")

        API.mock = originalMock
        let final = try await API.voices(owner: owner, newKey: key).items[0]
        for (code, expected): (Int, Failure) in [(403,.denied), (404,.unavailable), (302,.invalid), (429,.quota)] {
            API.mock = { request in reply(request, key, code) }
            await fail(expected) { try await API.voices(owner: owner) }
        }
        API.mock = { _ in .init(status: 200, url: URL(string: "https://example.org"), mime: "audio/mpeg", data: mp3) }
        await fail(.invalid) { try await API.audio(owner: owner, id: final.id, text: "Min tekst.") }
        API.mock = { request in .init(status: 200, url: request.url, mime: "audio/mpeg", data: wav) }
        await fail(.audio) { try await API.audio(owner: owner, id: final.id, text: "Min tekst.") }
        API.mock = { request in reply(request, #"{"voices":[],"has_more":true}"#) }
        await fail(.invalid) { try await API.voices(owner: owner) }
        API.mock = { request in reply(request, #"""
        {"voices":[{"voice_id":"voice","name":"\u0074est-only-private-000000000",
            "preview_url":"https://storage.googleapis.com/eleven-public-prod/voices/voice/\u0074est-only-private-000000000.mp3"}],"has_more":false}
        """#) }
        let sanitized = try await API.voices(owner: owner).items[0]
        precondition(sanitized.name == "Min stemme" && !sanitized.hasPreview)
        API.mock = nil
        await fail(.network) { try await API.voices(owner: owner) }
        try API.purge(owner: owner)
        precondition(!API.connected(owner: owner))
        await fail(.changed) { try await API.audio(owner: owner, id: final.id, text: "Min tekst.") }
        try API.purge(owner: other)
        print("PASS ElevenLabs · error redaction, quota, redirect, damaged audio, missing cursor, offline")
    }
}
