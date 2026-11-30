#!/bin/sh
# Portable model metadata/prompt tests; no IPA or Apple platform build.
set -eu
check_dir=$(mktemp -d /tmp/faded-models.XXXXXX)
trap 'rm -rf "$check_dir"' EXIT
mkdir -p "$check_dir/Sources/SweatCaster" "$check_dir/Tests/ModelTests"
cd "$check_dir"
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "ModelChecks", targets: [
    .target(name: "SweatCaster"),
    .testTarget(name: "ModelTests", dependencies: ["SweatCaster"])
], swiftLanguageModes: [.v5])
SWIFT
cp /src/App/Qwen35HauhauCS.swift /src/App/Dolphin8B.swift Sources/SweatCaster/
cp /src/Tests/LocalChatModelTests.swift Tests/ModelTests/
swift test --disable-sandbox
