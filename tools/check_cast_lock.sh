#!/bin/sh
# Exercise the real decision code and background lease. No network, Cast device or app target.
set -eu
root=$(cd "${1:-/src}" && pwd)
tmp=$(mktemp -d /tmp/faded-cast.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir -p Sources/CastBrowserFeature Tests/CastChecks
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "CastChecks", targets: [
    .target(name: "CastBrowserFeature"),
    .testTarget(name: "CastChecks", dependencies: ["CastBrowserFeature"])
], swiftLanguageModes: [.v5])
SWIFT
cast="$root/Dependencies/CastBrowser"
cp "$cast/Sources/CastBrowserFeature/CastMediaRoute.swift" "$cast/Sources/CastBrowserFeature/CastBackgroundMode.swift" "$cast/Sources/CastBrowserFeature/FadedBackgroundWork.swift" "$cast/Sources/CastBrowserFeature/CastTransferMeter.swift" Sources/CastBrowserFeature/
cp "$cast/Tests/CastBrowserFeatureTests/CastLockTests.swift" Tests/CastChecks/
swift test --disable-sandbox -j 4
