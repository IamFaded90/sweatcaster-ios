#!/bin/sh
# Portable model/storage tests only; AVFAudio and SwiftUI need the Apple suite.
set -eu
mkdir -p /tmp/song-check/Sources/SweatCaster /tmp/song-check/Tests/SongTests
cd /tmp/song-check
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "SongChecks", targets: [
    .target(name: "SweatCaster"),
    .testTarget(name: "SongTests", dependencies: ["SweatCaster"])
], swiftLanguageModes: [.v5])
SWIFT
cp /src/App/SongStudio.swift /src/App/SongPrompt.swift Sources/SweatCaster/
cp /src/Tests/SongStudioTests.swift Tests/SongTests/
# The unrelated playback model is substituted; song logic/tests are unchanged.
cat > Sources/SweatCaster/MusicTrack.swift <<'SWIFT'
struct MusicTrack {
    let id, title, artist: String
    var duration: Double? = nil
}
SWIFT
swift test --disable-sandbox --scratch-path /tmp/song-check-build
