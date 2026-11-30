#!/bin/sh
# Persistent playback state only. AVPlayer and gestures need the iOS test host.
set -eu
check_dir=$(mktemp -d /tmp/faded-music.XXXXXX)
trap 'rm -rf "$check_dir"' EXIT
mkdir -p "$check_dir/Sources/SweatCaster" "$check_dir/Tests/MusicTests"
cd "$check_dir"
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "MusicChecks", targets: [
    .target(name: "SweatCaster"),
    .testTarget(name: "MusicTests", dependencies: ["SweatCaster"])
], swiftLanguageModes: [.v5])
SWIFT
cp /src/App/MusicTrack.swift /src/App/MusicPlaybackSnapshot.swift Sources/SweatCaster/
cp /src/Tests/MusicPlaybackSnapshotTests.swift Tests/MusicTests/
swift test --disable-sandbox
