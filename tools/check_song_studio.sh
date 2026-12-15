#!/bin/sh
# Portable model/storage tests only; AVFAudio and SwiftUI need the Apple suite.
set -eu
mkdir -p /tmp/song-check/Sources/SweatCaster /tmp/song-check/Tests/SongTests
mkdir -p /tmp/song-check/Sources/OfflineSongRuntime /tmp/song-check/Tests/ReferenceTests
cd /tmp/song-check
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "SongChecks", targets: [
    .target(name: "SweatCaster"),
    .testTarget(name: "SongTests", dependencies: ["SweatCaster"]),
    .target(name: "OfflineSongRuntime"),
    .testTarget(name: "ReferenceTests", dependencies: ["OfflineSongRuntime"])
], swiftLanguageModes: [.v5])
SWIFT
cp /src/App/SongStudio.swift /src/App/SongPrompt.swift /src/App/SongRevision.swift Sources/SweatCaster/
cp /src/Tests/SongStudioTests.swift /src/Tests/SongRevisionTests.swift Tests/SongTests/
cp /src/App/YouTubeSongLink.swift Sources/SweatCaster/
cp /src/Tests/YouTubeSongLinkTests.swift Tests/SongTests/
cp /src/Dependencies/OfflineSongRuntime/Sources/OfflineSongRuntime/ACEReferenceContainer.swift /src/Dependencies/OfflineSongRuntime/Sources/OfflineSongRuntime/ACEReferenceScratch.swift Sources/OfflineSongRuntime/
cp /src/Dependencies/OfflineSongRuntime/Tests/OfflineSongRuntimeTests/ReferenceContainerTests.swift Tests/ReferenceTests/
# The unrelated playback model is substituted; song logic/tests are unchanged.
cat > Sources/SweatCaster/MusicTrack.swift <<'SWIFT'
struct MusicTrack {
    let id, title, artist: String
    var duration: Double? = nil
}
SWIFT
swift test --disable-sandbox --scratch-path /tmp/song-check-build
