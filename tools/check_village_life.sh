#!/bin/sh
# Linux only. From the repo root:
# docker run --rm --network none -v "${PWD}:/src:ro" swift:6.2.1-bookworm sh /src/tools/check_village_life.sh
# This temporary Foundation/XCTest package never reads the iOS project or runs an app.
set -eu
root=$(cd "${1:-/src}" && pwd)
tmp=$(mktemp -d /tmp/village-life.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
app=Sources/SweatCaster
core=Sources/PhoneAgentCore
tests=Tests/LifeTests
mkdir -p "$app" "$core" "$tests"
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "VillageChecks", targets: [
    .target(name: "PhoneAgentCore"),
    .target(name: "SweatCaster", dependencies: ["PhoneAgentCore"]),
    .testTarget(name: "LifeTests", dependencies: ["SweatCaster", "PhoneAgentCore"])
], swiftLanguageModes: [.v5])
SWIFT

# Same task projection and state/owner fields as the app. No GRDB, executors or network.
agent="$root/Dependencies/PhoneAgentCore/Sources/PhoneAgentCore"
cp "$agent/AgentWorkProjection.swift" "$core/"
{
    echo 'import Foundation'
    sed -n '/^public struct AgentRecord:/,/^}/{
        /^public struct AgentRecord:/p
        /^    public enum State:/p
        /^    public let id: UUID/,/^    public var context: String/p
        /^    public let instructions: String/,/^    public var message =/p
        /^    public init(id: UUID = UUID(), owner:/,/^    }/p
        /^}/p
    }' "$agent/AgentRecord.swift"
} > "$core/AgentRecord.swift"

# Keep the entire scene and simulation logic. Only Apple's observation wrappers,
# the shared app singleton and unrelated user-interface code are out of scope.
cp "$root/tools/village_checks/LinuxSupport.swift" "$app/"
for name in VillageModels VillageLifeSimulator SimulationEngine BotMood BotActivity BotSimulationState VillageStageGeometry VillageStageMap VillageChronicle; do
    if [ "$name" = VillageChronicle ] && [ ! -f "$root/App/$name.swift" ]; then continue; fi
    sed -e '/^import SwiftUI/d' -e '/^import Combine/d' -e '/^    func tint(_ palette:/,/^    }/d' \
        "$root/App/$name.swift" > "$app/$name.swift"
done
sed '/^import SwiftUI/d; /^@MainActor struct VillageOfficeView:/,$d' "$root/App/VillageOfficeView.swift" > "$app/VillageHistory.swift"
{
    echo 'import Foundation'
    sed -n '/^struct V2Hub:/,/^}/p' "$root/App/V2Models.swift"
    sed -n '/^struct VillageBotJobActivity:/,/^}/p' "$root/App/APIModels.swift"
    echo 'struct BotComputerJob {'
    sed -n '/^struct BotComputerJob:/,/^}/ { /^    enum State:/,/^    }/p; }' "$root/App/BotComputerAPI.swift"
    echo '}'
    echo 'enum AppStorageKeys {'
    sed -n '/static let villageEverInitialized =/p; /static let villageSimulation =/p' "$root/App/AppStorageKeys.swift"
    echo '}'
    sed -n '/^enum VillageCharacterCatalog {/,/^}/p' "$root/App/VillageCharacterCatalog.swift"
    sed -n '/^enum VillageMapLayout {/,/^}/p' "$root/App/VillageMapLayout.swift"
    sed -n '/^struct VillageBot:/,/^}/ { /^    private var playbackVoice:/,/^    private enum CodingKeys:/ { /^    private enum CodingKeys:/!d; }; p; }' \
        "$root/App/VillageBotModels.swift"
} > "$app/Models.swift"

# Exclude two unrelated online/voice checks and Round 6's shortcut and app-storage fixtures.
# XCTest on Linux needs async discovery for @MainActor methods, even synchronous ones.
sed '/^    @MainActor[[:space:]]*$/ { N; s/[[:space:]]*\n    / /; }
    /func testGrokTemplatesOnlyOpenOfficialHTTPSLinks/,/^    }/d
    /func testChristelReadsUserTextAsText/,/^    }/d' \
    "$root/Tests/VillageLifeContractTests.swift" > "$tests/VillageLifeContractTests.swift"
sed '/^    func testHarperShortcut/,/^    func testTwentyFourHourEnergyCycle/{ /^    func testTwentyFourHourEnergyCycle/!d; }; /^    private struct Fixture/,/^}/ { /^}/!d; }' \
    "$root/Tests/LivingVillageRound6Tests.swift" > "$tests/LivingVillageRound6Tests.swift"
cp "$root/Tests/VillageStageGeometryTests.swift" "$tests/"
if [ -f "$root/Tests/VillageChronicleTests.swift" ]; then
    cp "$root/Tests/VillageChronicleTests.swift" "$tests/"
fi
for file in "$tests"/*.swift; do
    sed -E -i '/func test[[:alnum:]_]+\(\) async/!s/(func test[[:alnum:]_]+\(\))/\1 async/' "$file"
    grep -q 'func test' "$file"
done
grep -q 'testMemorialSurvivesReload' "$tests/VillageLifeContractTests.swift"
grep -q 'testPhoneWorkUsesStableOwner' "$tests/VillageLifeContractTests.swift"
grep -q 'testBackgroundFreezesWithoutCatchUp' "$tests/LivingVillageRound6Tests.swift"
grep -q 'testSocialEventsCountEachBotOnce' "$tests/LivingVillageRound6Tests.swift"
TZ=UTC swift test --disable-sandbox -j 4
