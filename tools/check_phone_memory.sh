#!/bin/sh
# Run the existing persistence/retrieval tests without an Apple SDK or network.
set -eu
mkdir -p /tmp/phone-memory/Sources/SweatCaster /tmp/phone-memory/Tests/MemoryTests
cd /tmp/phone-memory
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "PhoneMemoryChecks", targets: [
    .target(name: "SweatCaster"),
    .testTarget(name: "MemoryTests", dependencies: ["SweatCaster"])
], swiftLanguageModes: [.v5])
SWIFT
cp /src/App/AgentMemory.swift Sources/SweatCaster/
cp /src/Tests/AgentMemoryTests.swift Tests/MemoryTests/
# AgentMemory only uses this unrelated workspace error type. Its implementation
# and the XCTest source are copied unchanged from production/the native suite.
cat > Sources/SweatCaster/WorkspaceError.swift <<'SWIFT'
enum AgentWorkspace { enum Failure: Error { case invalid, full } }
SWIFT
swift test --disable-sandbox --scratch-path /tmp/phone-memory-build
