#!/bin/sh
# Portable video, resource-accounting and local-deletion tests. No IPA build.
set -eu
check_dir=$(mktemp -d /tmp/faded-video.XXXXXX)
trap 'rm -rf "$check_dir"' EXIT
mkdir -p "$check_dir/Sources/SweatCaster" "$check_dir/Tests/VideoTests"
cd "$check_dir"
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "PhoneVideoChecks", targets: [
    .target(name: "SweatCaster"),
    .testTarget(name: "VideoTests", dependencies: ["SweatCaster"])
], swiftLanguageModes: [.v5])
SWIFT
cp /src/App/PhoneVideoMemory.swift Sources/SweatCaster/
cp /src/App/PhoneVideoModelStorage.swift Sources/SweatCaster/
cp /src/App/MusicWorkbenchFiles.swift /src/App/LibraryItemDeletion.swift Sources/SweatCaster/
cp /src/App/StudioVideoCamera.swift Sources/SweatCaster/
cp /src/Tests/PhoneVideoMemoryTests.swift Tests/VideoTests/
cp /src/Tests/PhoneVideoModelStorageTests.swift Tests/VideoTests/
cp /src/Tests/LocalDeletionTests.swift Tests/VideoTests/
swift test --disable-sandbox
