#!/bin/sh
# Runs Foundation/GRDB tests only. Does not build an IPA or start CI.
set -eu
root=${1:-/src}
dir=$(mktemp -d /tmp/phone-agent.XXXXXX)
trap 'rm -rf "$dir"' EXIT
cp -R "$root/Dependencies/PhoneAgentCore/." "$dir/"
# Network-free check against the exact GRDB revision used by the app.
vendor="$root/.build/agent-vendors/GRDB.swift"
test "$(git -c safe.directory="$vendor" -C "$vendor" rev-parse HEAD)" = 18497b68fdbb3a09528d260a0a0e1e7e61c8c53d
sed -i 's|.package(url: "https://github.com/groue/GRDB.swift.git", revision: "18497b68fdbb3a09528d260a0a0e1e7e61c8c53d")|.package(path: "'"$vendor"'")|' "$dir/Package.swift"
mkdir -p "$dir/mcp/Sources" "$dir/Tests/MCPTransportChecks"
cp -R "$root/.build/agent-vendors/mcp-swift/Sources/MCP" "$dir/mcp/Sources/"
# Only exclude SDK conformance executables, docs plugin and Apple-only EventSource
# from this Linux harness. The actual MCP client/transport source is unchanged.
cat > "$dir/mcp/Package.swift" <<SWIFT
// swift-tools-version: 6.1
import PackageDescription
let package = Package(name: "mcp", products: [.library(name: "MCP", targets: ["MCP"])], dependencies: [
 .package(path: "$root/.build/agent-vendors/swift-system"), .package(path: "$root/.build/agent-vendors/swift-log")
], targets: [.target(name: "MCP", dependencies: [.product(name: "SystemPackage", package: "swift-system"), .product(name: "Logging", package: "swift-log")])])
SWIFT
cat > "$dir/Package.swift" <<SWIFT
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "PhoneAgentCore", dependencies: [.package(path: "$vendor"), .package(path: "mcp"), .package(path: "$root/.build/agent-vendors/swift-log")], targets: [
 .target(name: "PhoneAgentCore", dependencies: [.product(name: "GRDB", package: "GRDB.swift")], resources: [.copy("DanishExpressions.tsv")]),
 .executableTarget(name: "PhoneAgentEval", dependencies: ["PhoneAgentCore", .product(name: "MCP", package: "mcp"), .product(name: "Logging", package: "swift-log")], swiftSettings: [.define("WORKSPACE_FILES_EVAL")]),
 .testTarget(name: "PhoneAgentCoreTests", dependencies: ["PhoneAgentCore"]),
 .testTarget(name: "MCPTransportChecks", dependencies: ["PhoneAgentCore", .product(name: "MCP", package: "mcp"), .product(name: "Logging", package: "swift-log")])
], swiftLanguageModes: [.v5])
SWIFT
cp "$root/App/PhoneAgentMCP.swift" "$root/tools/phone_agent_checks/MCPTests.swift" "$dir/Tests/MCPTransportChecks/"
cp "$root/App/AssistantWatch.swift" "$root/tools/phone_agent_checks/ParcelTests.swift" "$dir/Tests/MCPTransportChecks/"
cp "$root/tools/phone_agent_checks/TaskCombinationTests.swift" "$dir/Tests/MCPTransportChecks/"
cp "$root/App/AgentSkillLibrary.swift" "$root/Tests/AgentSkillLibraryTests.swift" "$dir/Tests/MCPTransportChecks/"
cp "$root/App/AssistantPages.swift" "$root/App/AssistantPageTools.swift" "$root/Tests/AssistantPagesTests.swift" "$dir/Tests/MCPTransportChecks/"
cp "$root/App/AgentPersonalPreferences.swift" "$root/App/AssistantPreferenceSemantics.swift" "$root/App/AgentReplyQuality.swift" "$dir/Tests/MCPTransportChecks/"
cp "$root/App/PhoneAgentMCP.swift" "$dir/Sources/PhoneAgentEval/"
cp "$root/tools/phone_agent_checks/ProbeWorkspace.swift" "$dir/Sources/PhoneAgentEval/"
for source in AgentWorkspace AgentWorkReview BrowserWork AssistantResultCheck AssistantToolCatalog AssistantWorkingContext AssistantToolLoop AssistantScriptRequest AssistantWatch LocalCode; do
    cp "$root/App/$source.swift" "$dir/Sources/PhoneAgentEval/"
done
cd "$dir"
# Debian's SQLite lacks Apple's snapshot API. GRDB's documented custom-SQLite
# compilation branch keeps real SQLite/transactions while disabling that unused API.
swift test --disable-sandbox -j 4 -Xswiftc -DGRDBCUSTOMSQLITE
if test -n "${PHONE_AGENT_EVAL_OUTPUT:-}"; then
    cp -R .build/debug/PhoneAgentCore_PhoneAgentCore.resources "$PHONE_AGENT_EVAL_OUTPUT/"
    cp .build/debug/PhoneAgentEval "$PHONE_AGENT_EVAL_OUTPUT"
    ldd .build/debug/PhoneAgentEval | awk '/\/usr\/lib\/swift/ { print $3 }' | while read -r lib; do cp "$lib" "$PHONE_AGENT_EVAL_OUTPUT/"; done
fi
