#!/bin/sh
# Geometry runs on Linux. UIKit interaction tests require the iOS test host.
set -eu
check_dir=$(mktemp -d /tmp/faded-keyboard.XXXXXX)
trap 'rm -rf "$check_dir"' EXIT
mkdir -p "$check_dir/Sources/SweatCaster" "$check_dir/Tests/KeyboardTests"
cd "$check_dir"
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "KeyboardChecks", targets: [
    .target(name: "SweatCaster"),
    .testTarget(name: "KeyboardTests", dependencies: ["SweatCaster"])
], swiftLanguageModes: [.v5])
SWIFT
cp /src/App/KeyboardDismissPlacement.swift Sources/SweatCaster/
cp /src/Tests/KeyboardDismissPlacementTests.swift Tests/KeyboardTests/
swift test --disable-sandbox
