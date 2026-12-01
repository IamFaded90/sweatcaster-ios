#!/bin/sh
set -eu
mkdir -p /tmp/stem-check/Sources/MusicWorkbenchRuntime /tmp/stem-check/Tests/StemTests
cd /tmp/stem-check
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "StemChecks", targets: [
    .target(name: "MusicWorkbenchRuntime"),
    .testTarget(name: "StemTests", dependencies: ["MusicWorkbenchRuntime"])
], swiftLanguageModes: [.v5])
SWIFT
cp /src/Dependencies/MusicWorkbenchRuntime/Sources/MusicWorkbenchRuntime/StemQuality.swift Sources/MusicWorkbenchRuntime/
cp /src/Dependencies/MusicWorkbenchRuntime/Tests/StemCacheTests.swift Tests/StemTests/
swift test --disable-sandbox --scratch-path /tmp/stem-check-build
