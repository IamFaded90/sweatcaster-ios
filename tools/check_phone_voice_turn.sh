#!/bin/sh
# Local, offline Swift/XCTest probe of the actual meter gate, speech-only
# formatting, chunk limits and deadline policy. No Apple SDK or app target.
# From a read-only Linux container mounting the repo: sh check_phone_voice_turn.sh /src
set -eu
root=$(cd "$1" && pwd)
tmp=$(mktemp -d /tmp/faded-voice.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir -p Tests/VoiceTests
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "AudioTest", targets: [.testTarget(name: "VoiceTests")], swiftLanguageModes: [.v5])
SWIFT

file=Tests/VoiceTests/Turn.swift
{
    cat "$root/App/AgentVoiceSilence.swift"
    sed -n '/^enum PCSpeechPassages {/,/^@MainActor final class ChristelPlayer/{ /^@MainActor final class ChristelPlayer/!p; }' "$root/App/ChristelSpeech.swift"
    sed '/@testable/d' "$root/Tests/AgentVoiceSilenceTests.swift"
    sed -n '/^final class AgentVoiceContractTests/,/^    func testLumiTiming/{ /^    func testLumiTiming/!p; }' "$root/Tests/AgentVoiceContractTests.swift"
    echo "}"
} | tr -d '\r' > "$file"
grep -q 'func testQuietRoomAndHeadset' "$file"
grep -q 'func testSpeechReadsContent' "$file"
grep -q 'func testFirstSoundAndStalls' "$file"
swift test --disable-sandbox -j 3
