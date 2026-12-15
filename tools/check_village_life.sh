#!/bin/sh
# Linux only. From the repo root:
# docker run --rm --pull=never --network none -v "${PWD}:/src:ro" -w /src swift:6.2.1-bookworm bash -c 'tr -d "\r" < tools/check_village_life.sh | sh'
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

# Normalize only temporary test inputs, including Windows checkouts with mixed line endings.
swift_source() {
    tr -d '\r' < "$1"
}

# Same task projection and state/owner fields as the app. No GRDB, executors or network.
agent="$root/Dependencies/PhoneAgentCore/Sources/PhoneAgentCore"
swift_source "$agent/AgentWorkProjection.swift" > "$core/AgentWorkProjection.swift"
{
    echo 'import Foundation'
    swift_source "$agent/AgentRecord.swift" | sed -n '/^public struct AgentRecord:/,/^}/{
        /^public struct AgentRecord:/p
        /^    public enum State:/p
        /^    public let id: UUID/,/^    public var context: String/p
        /^    public let instructions: String/,/^    public var message =/p
        /^    public var revision: Int?/p
        /^    public init(id: UUID = UUID(), owner:/,/^    }/p
        /^}/p
    }'
} > "$core/AgentRecord.swift"
grep -q 'public var revision: Int?' "$core/AgentRecord.swift"

# Keep the entire scene and simulation logic. Only Apple's observation wrappers,
# the shared app singleton and unrelated user-interface code are out of scope.
swift_source "$root/tools/village_checks/LinuxSupport.swift" > "$app/LinuxSupport.swift"
for name in VillageModels VillageLifeSimulator SimulationEngine BotMood BotActivity BotSimulationState VillageStageGeometry VillageStageMap VillageChronicle; do
    if [ "$name" = VillageChronicle ] && [ ! -f "$root/App/$name.swift" ]; then continue; fi
    swift_source "$root/App/$name.swift" | sed -e '/^import SwiftUI/d' -e '/^import Combine/d' \
        -e '/^    func tint(_ palette:/,/^    }/d' > "$app/$name.swift"
done
swift_source "$root/App/VillageOfficeView.swift" | sed '/^import SwiftUI/d; /^@MainActor struct VillageOfficeView:/,$d' > "$app/VillageHistory.swift"
{
    echo 'import Foundation'
    swift_source "$root/App/V2Models.swift" | sed -n '/^struct V2Hub:/,/^}/p'
    swift_source "$root/App/APIModels.swift" | sed -n '/^struct VillageBotJobActivity:/,/^}/p'
    echo 'struct BotComputerJob {'
    swift_source "$root/App/BotComputerAPI.swift" | sed -n '/^struct BotComputerJob:/,/^}/ { /^    enum State:/,/^    }/p; }'
    echo '}'
    echo 'enum AppStorageKeys {'
    swift_source "$root/App/AppStorageKeys.swift" | sed -n '/static let villageEverInitialized =/p; /static let villageSimulation =/p'
    echo '}'
    swift_source "$root/App/VillageCharacterCatalog.swift" | sed -n '/^enum VillageCharacterCatalog {/,/^}/p'
    swift_source "$root/App/VillageMapLayout.swift" | sed -n '/^enum VillageMapLayout {/,/^}/p'
    swift_source "$root/App/VillageBotModels.swift" | sed -n '/^struct VillageBot:/,/^}/ { /^    private var playbackVoice:/,/^    private enum CodingKeys:/ { /^    private enum CodingKeys:/!d; }; p; }'
} > "$app/Models.swift"

# Exclude two unrelated online/voice checks and Round 6's shortcut and app-storage fixtures.
# XCTest on Linux needs async discovery for @MainActor methods, even synchronous ones.
swift_source "$root/Tests/VillageLifeContractTests.swift" | sed '/^    @MainActor[[:space:]]*$/ { N; s/[[:space:]]*\n    / /; }
    /func testGrokTemplatesOnlyOpenOfficialHTTPSLinks/,/^    }/d
    /func testChristelReadsUserTextAsText/,/^    }/d' > "$tests/VillageLifeContractTests.swift"
swift_source "$root/Tests/LivingVillageRound6Tests.swift" | sed '/^    func testHarperShortcut/,/^    func testTwentyFourHourEnergyCycle/{ /^    func testTwentyFourHourEnergyCycle/!d; }; /^    private struct Fixture/,/^}/ { /^}/!d; }' \
    > "$tests/LivingVillageRound6Tests.swift"
swift_source "$root/Tests/VillageStageGeometryTests.swift" > "$tests/VillageStageGeometryTests.swift"
if [ -f "$root/Tests/VillageChronicleTests.swift" ]; then
    swift_source "$root/Tests/VillageChronicleTests.swift" > "$tests/VillageChronicleTests.swift"
fi
for file in "$tests"/*.swift; do
    sed -E -i '/func test[[:alnum:]_]+\(\) async/!s/(func test[[:alnum:]_]+\(\))/\1 async/' "$file"
    grep -q 'func test' "$file"
done
grep -q 'testMemorialSurvivesReload' "$tests/VillageLifeContractTests.swift"
grep -q 'testPhoneWorkUsesStableOwner' "$tests/VillageLifeContractTests.swift"
grep -q 'testBackgroundFreezesWithoutCatchUp' "$tests/LivingVillageRound6Tests.swift"
grep -q 'testSocialEventsCountEachBotOnce' "$tests/LivingVillageRound6Tests.swift"
grep -q 'testUnreadableSnapshotSurvivesDismissal' "$tests/LivingVillageRound6Tests.swift"
grep -q 'testLongJobListDoesNotReplay' "$tests/LivingVillageRound6Tests.swift"
TZ=UTC swift test --disable-sandbox -j 4
