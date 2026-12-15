#!/bin/sh
# Isolated Swift tests of production selection, tokenization and WAV framing.
# No iOS app, hardware model, microphone, personal profile or network required.
set -eu
cd "$1"
src="Dependencies/SpeakerRuntime/Sources/FadedAISpeakerRuntime"
{
    echo 'import Foundation'
    sed -n '/^public enum NativeVoicePack:/,/^    struct Asset:/{ /^    struct Asset:/!p; }' "$src/VoicePack.swift"
    cat <<'SWIFT'
    var voices: [String] { ["F1", "alba", "ida", "en_us_Zoey", "characters_Fairy Godmother"] }
}
enum NativeSpeech {
    enum Failure: Error { case audio, language, unavailable, americanVoice }
}
enum LocalComputeError: Error { case lowMemory }
SWIFT
    sed -n '/^enum VoiceWave {/,/^}/p' "$src/NativeSpeech.swift"
    sed -n '/^struct DownloadedAgentVoice:/,/^}/p' App/AgentVoiceDownload.swift |
        sed -e '/static var all:/c\    static var all: [Self] { presets }' \
            -e '/static var playable:/d' -e '/if let cloneID.*ClonedVoice.Store/d'
    sed -n '/^enum SpeechRegion {/,/^}/p' App/OfflineStudioTypes.swift
    sed -n '/^enum PhoneVoiceRoute {/,/^}/p' App/AgentVoiceDownload.swift
    cat "$src/PlapreText.swift"
    cat <<'SWIFT'
let engines = Set(NativeVoicePack.allCases)
func resolve(_ code: String, _ lang: String, _ free: UInt64 = 1900, _ packs: Set<NativeVoicePack> = engines, _ original: Bool = false) -> String? {
    guard let voice = DownloadedAgentVoice.selected(code) else { return nil }
    return try? PhoneVoiceRoute.choose(voice, language: lang, available: packs,
                                      original: original, freeMiB: free).id
}
precondition(SpeechRegion.matches("en-US", language: "en-US"))
precondition(SpeechRegion.matches("en_US", language: "en-GB"))
precondition(!SpeechRegion.matches("en-GB", language: "en-US"))
precondition(!SpeechRegion.matches("en-AU", language: "en"))
precondition(SpeechRegion.matches("da-DK", language: "da-DK"))
precondition(resolve("voice.auto","en-US", 2200, [.pocket,.supertonic], true) == nil)
precondition(resolve("native.pocket.alba","en-US") == "native.pocket.alba")
precondition(resolve("voice.auto","en-US") == "native.phonon.en_us_Zoey")
precondition(resolve("voice.fast","en-GB") == "native.phonon.en_us_Zoey")
precondition(resolve("voice.natural","en-US") == "native.phonon.en_us_Zoey")
precondition(resolve("voice.natural","da-DK") == "native.plapre.ida")
precondition(resolve("voice.natural","da-DK", 900) == "native.supertonic.F1")
precondition(resolve("native.plapre.ida","da-DK", 900) == nil)
precondition(resolve("native.plapre.ida","en-US") == nil)
precondition(resolve("voice.auto","da-DK", 2000, [.phonon]) == nil)
precondition(resolve("voice.auto","da-DK", 2000, [], true) == "supertonic3-F1")
precondition(resolve("voice.auto","en-US", 350) == nil)
precondition(resolve("native.pocket.alba","en-GB", 1900, [.plapre]) == nil)
precondition(resolve("native.phonon.characters_Fairy Godmother","en-US") == "native.phonon.characters_Fairy Godmother")
precondition(DownloadedAgentVoice.selected("native.phonon.../bad") == nil)
let wave = try VoiceWave.encode([-1, 0, 0.6, 1], rate: 24000)
precondition(wave.count == 52 && wave.prefix(4) == Data("RIFF".utf8))
precondition((try? VoiceWave.encode([Float.nan], rate: 24000)) == nil)
precondition((try? VoiceWave.encode([], rate: 24000)) == nil)
print("PASS native voices: 20 routes and 3 WAV checks")
let path = ".build/voice-src/pl-tokenizer.json"
if FileManager.default.fileExists(atPath: path) {
    let bpe = try PlapreText(Data(contentsOf:URL(fileURLWithPath:path)))
    let first = try bpe.encode("Hej, mit navn er Daniel.")
    let second = try bpe.encode("Åh, blåbær og grønne øer i Nordjylland!")
    precondition(first == [0,8000,39,563,12,1942,2489,207,1796,69,194,14,8001])
    precondition(second == [0,8000,3829,68,12,1016,747,266,198,2411,7090,191,4717,3411,1,8001])
    print("PASS Plapre Pico: 2 sequences compared to upstream tokenizer")
} else { print("SKIP Plapre tokenizer fixture absent") }
SWIFT
} | tr -d '\r' | swift -swift-version 5 -
