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
# Use the production camera, zone IDs and layout for VillageStageTests.
# Strip only the SwiftUI import and the views that follow VillageMapLayout.
tr -d '\r' < /src/App/VillageModels.swift | sed '/^import SwiftUI$/d' > Sources/SweatCaster/VillageModels.swift
{
    echo 'import Foundation'
    tr -d '\r' < /src/App/VillageMapLayout.swift | sed -n '/^enum VillageMapLayout {/,/^}/p'
} > Sources/SweatCaster/VillageMapLayout.swift
cp /src/App/VillageStageGeometry.swift Sources/SweatCaster/
cp /src/App/DayPlan.swift /src/App/NavigationWheelLoop.swift /src/App/LegacyVillageGameData.swift \
   /src/App/VillageStageMap.swift /src/App/SpeechLipCue.swift \
   /src/App/MusicMix.swift /src/App/MusicTrack.swift /src/App/EveningPlan.swift /src/App/BrowserWork.swift Sources/SweatCaster/
cp /src/Tests/DayPlanTests.swift /src/Tests/NavigationWheelLoopTests.swift /src/Tests/VillageStageTests.swift \
   /src/Tests/MusicMixTests.swift /src/Tests/BrowserWorkTests.swift Tests/TabTests/
VILLAGE_MAP_PATH=/src/App/Assets/Village/layout/village.tmj swift test --disable-sandbox
