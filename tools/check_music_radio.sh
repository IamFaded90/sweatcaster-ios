#!/bin/sh
# Foundation-only radio/discovery checks; audio and SwiftUI require the iOS test host.
set -eu
check_dir=$(mktemp -d /tmp/faded-radio.XXXXXX)
trap 'rm -rf "$check_dir"' EXIT
mkdir -p "$check_dir/Sources/SweatCaster" "$check_dir/Tests/MusicTests"
cd "$check_dir"
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "MusicRadioChecks", targets: [
    .target(name: "SweatCaster"),
    .testTarget(name: "MusicTests", dependencies: ["SweatCaster"])
], swiftLanguageModes: [.v5])
SWIFT
cp /src/App/MusicTrack.swift /src/App/MusicRadioPlan.swift /src/App/MusicRadioCatalog.swift Sources/SweatCaster/
cp /src/Tests/MusicRadioTests.swift Tests/MusicTests/
swift test --disable-sandbox
