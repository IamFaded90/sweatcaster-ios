#!/bin/sh
set -eu
check_dir=$(mktemp -d /tmp/faded-chat-reading.XXXXXX)
trap 'rm -rf "$check_dir"' EXIT
mkdir -p "$check_dir/Sources/SweatCaster" "$check_dir/Tests/ChatTests"
cd "$check_dir"
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "ChatReadingChecks", targets: [
    .target(name: "SweatCaster"),
    .testTarget(name: "ChatTests", dependencies: ["SweatCaster"])
], swiftLanguageModes: [.v5])
SWIFT
cp /src/App/ChatFollowState.swift Sources/SweatCaster/
cp /src/Tests/ChatFollowStateTests.swift Tests/ChatTests/
swift test --disable-sandbox
