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
cp /src/App/LocalComputeQueue.swift Sources/SweatCaster/
cp /src/Tests/LocalComputeQueueTests.swift Tests/ModelTests/
cp /src/Tests/LocalChatModelTests.swift /src/Tests/XXSStreamGuardTests.swift Tests/ModelTests/
cp /src/Tests/StudioMaskGeometryTests.swift Tests/ModelTests/
# Compile the production Foundation-only cache, token counters and image geometry.
{
  printf 'import Foundation\n'
  sed -n '/^final class PhonePromptCache:/,/^enum GGUFPhoneRuntime {/p' /src/App/GGUFPhoneRuntime.swift | sed '$d'
  sed -n '/^enum StudioPhotoGeometry {/,/^struct StudioPhotoInput:/p' /src/App/OfflineStudioTypes.swift | sed '$d'
} > Sources/SweatCaster/ResourceChecks.swift
# Platform adapters only. Tests exercise production memory calculations with
# explicit budgets; a Linux runner cannot measure iOS process allowances.
cat > Sources/SweatCaster/Platform.swift <<'SWIFT'
struct GGUFPhoneModel { var memoryEstimateMiB: UInt64 }
enum LocalCompute { static var headroom: UInt64 { 0 } }
SWIFT
swift test --disable-sandbox
