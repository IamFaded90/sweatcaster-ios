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
cp /src/App/Qwen35HauhauCS.swift /src/App/Dolphin8B.swift /src/App/PhoneMemoryBudget.swift Sources/SweatCaster/
cp /src/Tests/LocalChatModelTests.swift Tests/ModelTests/
# Platform adapters only. Tests exercise production memory calculations with
# explicit budgets; a Linux runner cannot measure iOS process allowances.
cat > Sources/SweatCaster/Platform.swift <<'SWIFT'
struct GGUFPhoneModel { var memoryEstimateMiB: UInt64 }
enum LocalCompute { static var headroom: UInt64 { 0 } }
SWIFT
swift test --disable-sandbox
