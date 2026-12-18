"""Run with python LabChecks/check_speech.py [--docker existing-offline-container].

Execute the actual Swift consent and playback flow using the Swift interpreter
and in-memory doubles. No app build, Keychain, microphone, audio or network.
"""
import argparse
from pathlib import Path
import subprocess


ROOT = Path(__file__).resolve().parents[1] / "EngineLab"


def source(stem):
    return (ROOT / f"Lab{stem}.swift").read_text(encoding="utf-8-sig")


def between(text, begin, end):
    start = text.index(begin)
    return text[start:text.index(end, start)]


DOUBLES = r"""
protocol ObservableObject {}
@propertyWrapper struct Published<T> { var wrappedValue: T }
struct LabBot {
    let id = UUID()
    var speech = LabVoiceSettings()
    var access = LabBotPermissions()
}
struct AgentRecord { let id: UUID; let answer: String }

@MainActor final class AVAudioSession {
    enum Category { case playback }
    enum Mode { case spokenAudio }
    enum Options { case notifyOthersOnDeactivation }
    static let session = AVAudioSession()
    static func sharedInstance() -> AVAudioSession { session }
    var active = false
    func setActive(_ value: Bool, options: Options? = nil) throws { active = value }
    func setCategory(_ category: Category, mode: Mode) throws {}
}
@MainActor final class AVAudioPlayer {
    static var played: [Data] = []
    let data: Data
    init(data: Data) throws { self.data = data }
    var duration: Double { data.isEmpty ? 0 : 1 }
    var rate: Float = 1
    var enableRate = false
    var isMeteringEnabled = false
    var isPlaying: Bool { false }
    func updateMeters() {}
    func averagePower(forChannel: Int) -> Float { -20 }
    func prepareToPlay() -> Bool { true }
    func play() -> Bool { Self.played.append(data); return true }
    func stop() {}
}
struct AVSpeechSynthesisVoice {
    init?(identifier: String) {}
    init?(language: String) {}
}
final class AVSpeechUtterance {
    let text: String
    var voice: AVSpeechSynthesisVoice?
    var pitchMultiplier: Float = 1
    init(string: String) { text = string }
}
enum LabSystemSpeechAudio {
    static func render(_ input: AVSpeechUtterance) async throws -> Data { Data(input.text.utf8) }
}
struct LabPicoPack {
    static let shared = LabPicoPack()
    static let pocket = LabPicoPack()
    func audio(_ v: LabVoiceSettings,text: String) async throws -> Data { Data(((v.choice.kind == .pico ? "pico " : "pocket ") + text).utf8) }
}
enum LabClone {
    static func audio(owner: UUID, id: String, text: String, language: String, style: String? = nil) async throws -> Data {
        Data(("clone " + text).utf8)
    }
}
enum LabSuper {
    static func audio(id: String, text: String, language: String) async throws -> Data {
        Data(("super " + text).utf8)
    }
}
"""

TEST = r"""
func check(_ result: Bool, _ why: String) {
    if !result { print("FAIL \(why)"); exit(1) }
}
@MainActor func test() async throws {
    let da = LabPronunciation.read("kl. 12 til 25,50 kr.", language:"da-DK")
    check(da.hasPrefix("klokken") && da.contains("kroner") && da.contains("øre"), "Danish money")
    check(LabPronunciation.read("$1.01",language:"en-US") == "one dollar and one cent", "US money")
    check(LabPronunciation.read("2026-02-31",language:"da-DK") == "2026-02-31", "invalid date")
    check(LabVoiceFilter.compare("One two","one").contains("Mulig"), "advisory")
    check(LabVoiceFilter.compare("One two","one two one two").contains("gentagelse"), "repetition")
    check(LabPronunciation.read("09:05",language:"en-US") == "nine oh five", "clock")
    check(LabPronunciation.read("2026-03-19",language:"en-US").contains("March"), "date")
    check(LabPronunciation.read("60.000 kr.",language:"da-DK") == LabPronunciation.read("60000 kr.",language:"da-DK"), "grouped price")
    check(LabPronunciation.read("$1,245.50",language:"en-US").contains("cents"), "US price")
    check(LabPronunciation.read("03/04/2026",language:"en-US").contains("March"), "US calendar")
    check(LabPronunciation.read("03/04/2026",language:"da-DK").contains("april"), "Danish calendar")
    check(LabPronunciation.read("12 34 56 78",language:"da-DK").contains("otte"), "phone")
    check(LabPronunciation.read("53%",language:"en-US").contains("percent"), "percent")
    let pcm = [Float](repeating:0.2,count:1100) + [Float](repeating:0,count:200)
    let trimmed = LabVoiceFilter.process(pcm,hz:100)
    check(trimmed.count == 1175 && trimmed[0] > pcm[0], "pause and gain")
    let legacy = LabVoiceSettings()
    let encoded = try JSONEncoder().encode(legacy)
    let decoded = try JSONDecoder().decode(LabVoiceSettings.self,from:encoded)
    check(decoded.style == nil, "old voice")
    print("PASS language, audio processing, advisory and settings")
    var bot = LabBot()
    let speech = LabSpeech()
    let item = AgentRecord(id: UUID(), answer: "[latter] Hej igen.")
    let mp3 = Data("ID3fixture-01234".utf8)
    var posted: [String] = []
    var reject = false
    LabEleven.mock = { request in
        let url = request.url!
        if url.path == "/v2/voices" {
            let body = #"{"voices":[{"voice_id":"voice1","name":"Demo"}],"has_more":false}"#
            return .init(status: 200, url: url, mime: "application/json", data: Data(body.utf8))
        }
        check(url.path == "/v1/text-to-speech/voice1" && request.httpMethod == "POST", "route")
        let info = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String:String]
        posted.append(info["text"] ?? "")
        return .init(status: reject ? 429 : 200, url: url, mime: "audio/mpeg", data: mp3)
    }
    let selected = try await LabEleven.voices(owner: bot.id, newKey: "test-only-private-000000000").items[0]
    bot.speech.select(LabVoiceChoice(kind: .eleven, id: selected.id, name: selected.name))
    bot.speech.automatic = true  // even a legacy invalid setting cannot bypass consent
    @MainActor func finish() async throws {
        for _ in 0..<200 where speech.active != nil { try await Task.sleep(nanoseconds: 1_000_000) }
        check(!AVAudioSession.session.active && !speech.playing && speech.active == nil, "release session")
    }
    @MainActor func ask(_ text: String = "  Ét forsøg  ", studio: Bool = false) {
        speech.request(id:item.id, bot:bot, text:text, voice:bot.speech, studio:studio)
    }
    speech.toggle(item, bot: bot, automatic: true)
    check(speech.consent == nil && speech.active == nil, "no automatic cloud consent")
    for text in ["  ", "password=hidden", "sk-123456789", String(repeating: "a", count: 1001)] {
        ask(text)
        check(speech.error != nil && speech.consent == nil, "unsafe request")
    }
    bot.access.cloud = false
    ask()
    check(speech.error != nil && speech.consent == nil, "cloud permission")
    bot.access.cloud = true
    bot.access.services = false
    ask()
    check(speech.error != nil && speech.consent == nil, "services permission")
    bot.access.services = true
    speech.toggle(item, bot: bot)
    let old = speech.consent!
    check(old.text == "Hej igen." && speech.active == nil && posted.isEmpty, "visible text before approval")
    ask()
    speech.approve(old, bot:bot, voice:bot.speech)
    check(speech.consent?.token != old.token && speech.consent != nil, "old sheet cannot approve")
    let stopped = speech.consent!
    speech.stop()
    speech.approve(stopped, bot:bot, voice:bot.speech)
    check(speech.active == nil && posted.isEmpty, "stopped sheet")
    for mode in 0...3 {
        ask()
        var target = bot
        var voice = bot.speech
        if mode == 0 { target = LabBot() }
        if mode == 1 { target.access.cloud = false }
        if mode == 2 { target.access.services = false }
        if mode == 3 { voice.rate = 1.1 }
        speech.approve(speech.consent!, bot:target, voice:voice)
        check(speech.error != nil && speech.active == nil && speech.consent == nil, "recheck \(mode)")
    }
    check(posted.isEmpty && AVAudioPlayer.played.isEmpty, "no outbound text before valid approval")
    print("PASS LabSpeech · no auto-cloud, secret filter, revoked permissions, stale and cancelled consent")

    ask(studio:true)
    let approved = speech.consent!
    speech.approve(approved, bot:bot, voice:bot.speech)
    speech.approve(approved, bot:bot, voice:bot.speech)
    try await finish()
    check(posted == ["Ét forsøg"] && AVAudioPlayer.played == [mp3], "one exact approved POST")
    check(speech.take?.audio == mp3 && speech.take?.id == item.id && speech.error == nil, "studio take")
    speech.replay(mp3, id:item.id, owner:bot.id)
    try await finish()
    check(posted.count == 1 && AVAudioPlayer.played == [mp3,mp3], "local replay")
    reject = true
    ask("Prøv")
    speech.approve(speech.consent!, bot:bot, voice:bot.speech)
    try await finish()
    check(speech.error != nil && posted.count == 2 && AVAudioPlayer.played.count == 2, "quota, no retry")
    ask()
    try LabEleven.purge(owner:bot.id)
    speech.approve(speech.consent!, bot:bot, voice:bot.speech)
    try await finish()
    check(speech.error != nil && posted.count == 2 && AVAudioPlayer.played.count == 2, "key removed")
    print("PASS LabSpeech · one approved POST, replay, quota failure and key removal")

    LabEleven.mock = nil
    bot.access.cloud = false
    bot.access.services = false
    for kind in [LabVoiceChoice.Kind.system, .clone, .supertonic, .pico, .pocket] {
        bot.speech.select(LabVoiceChoice(kind:kind, id:"offline", name:"Offline"))
        speech.toggle(item, bot:bot, automatic:true)
        try await finish()
        check(speech.error == nil && speech.consent == nil, "offline \(kind)")
    }
    check(AVAudioPlayer.played.suffix(5) == ["Hej igen.", "clone Hej igen.", "super Hej igen.", "pico Hej igen.", "pocket Hej igen."].map { Data($0.utf8) },
          "all local routes")
    let long = String(repeating:"Lang tekst. ", count:40)
    ask(long, studio:true)
    check(speech.error != nil && speech.active == nil, "single studio clip")
    ask(long)
    try await finish()
    check(speech.error == nil && AVAudioPlayer.played.count > 6, "segmented chat speech")
    print("PASS LabSpeech · offline Apple/clone/Supertonic/Pico/Pocket dispatch and segmented chat with audio doubles")
}
try await test()
"""


def probe():
    speech, work = source("Speech"), source("BotWork")
    return "\n".join([
        source("Voice"), source("Eleven"),
        between(work, "struct LabBotPermissions:", "\n}"), "}",
        "enum LabSkill {", between(work, "static func containsSecret(", "\n    var markdown:"), "}",
        DOUBLES,
        between(speech, "struct LabVoiceRequest:", "struct LabSpeakingPortrait:"),
        between(speech, "@MainActor final class LabSpeech:", "struct LabVoiceConsent:"),
        speech[speech.index("enum LabSpeechText {"):], TEST,
    ])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--docker", help="already running Swift container")
    args = parser.parse_args()
    prefix = ["docker", "exec", "-i", args.docker] if args.docker else []
    command = [*prefix, "swift", "-swift-version", "5", "-D", "LAB_ELEVEN_CHECKS", "-"]
    subprocess.run(command, input=probe().encode(), check=True, timeout=90)
