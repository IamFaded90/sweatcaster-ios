#!/bin/sh
# Existing model tests only: navigation, village persistence and music choices.
# Does not build an IPA or replace testing the SwiftUI screens on an iPhone.
set -eu
check_dir=$(mktemp -d /tmp/faded-tabs.XXXXXX)
trap 'rm -rf "$check_dir"' EXIT
mkdir -p "$check_dir/Sources/SweatCaster" "$check_dir/Tests/TabTests"
cd "$check_dir"
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "TabChecks", targets: [
    .target(name: "SweatCaster"),
    .testTarget(name: "TabTests", dependencies: ["SweatCaster"])
], swiftLanguageModes: [.v5])
SWIFT
cp /src/App/NavigationWheelLoop.swift /src/App/VillageStoryTypes.swift \
   /src/App/VillageStageMap.swift /src/App/SpeechLipCue.swift \
   /src/App/MusicMix.swift /src/App/MusicTrack.swift /src/App/EveningPlan.swift /src/App/BrowserWork.swift Sources/SweatCaster/
cp /src/Tests/NavigationWheelLoopTests.swift /src/Tests/VillageStoryTests.swift \
   /src/Tests/MusicMixTests.swift /src/Tests/BrowserWorkTests.swift Tests/TabTests/
VILLAGE_MAP_PATH=/src/App/Assets/Village/layout/village.tmj swift test --disable-sandbox
