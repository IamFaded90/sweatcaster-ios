#!/bin/sh
# Test the real motion policy/clock without an Apple SDK or an IPA build.
set -eu
check_dir=$(mktemp -d /tmp/faded-appearance.XXXXXX)
trap 'rm -rf "$check_dir"' EXIT
mkdir -p "$check_dir/Sources/CastBrowserFeature" "$check_dir/Tests/MotionTests"
cd "$check_dir"
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "AppearanceChecks", targets: [
    .target(name: "CastBrowserFeature"),
    .testTarget(name: "MotionTests", dependencies: ["CastBrowserFeature"])
], swiftLanguageModes: [.v5])
SWIFT
cp /src/Dependencies/CastBrowser/Sources/CastBrowserFeature/BlueSmokeMotion.swift Sources/CastBrowserFeature/
cp /src/Dependencies/CastBrowser/Tests/CastBrowserFeatureTests/BlueSmokeMotionTests.swift Tests/MotionTests/
swift test --disable-sandbox
