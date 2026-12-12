#!/bin/sh
# Real production protocol/catalog/loop; only the Apple UI/transport is excluded.
# No iOS app build, dependency download, network or live account access.
set -eu
dir=$(mktemp -d /tmp/faded-chat-reply.XXXXXX)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/Sources/SweatCaster" "$dir/Tests/ChatTests"
cd "$dir"
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "ChatReplyChecks", targets: [
 .target(name: "SweatCaster"), .testTarget(name: "ChatTests", dependencies: ["SweatCaster"])
], swiftLanguageModes: [.v5])
SWIFT
for name in AssistantToolLoop AssistantToolCatalog AssistantWorkingContext AssistantScriptRequest AssistantWatch LocalCode AgentModelContract; do
 cp "/src/App/$name.swift" Sources/SweatCaster/
done
cp /src/Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentCalculator.swift Sources/SweatCaster/
# Extract unchanged Foundation-only definitions from mixed SwiftUI source files.
printf 'import Foundation\n' > Sources/SweatCaster/Protocol.swift
sed -n '/^public enum AgentContinuation {/,/^    \/\/\/ Resolve common/ p' /src/Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentContinuation.swift | sed '/^    public enum Relation:/d;$d' >> Sources/SweatCaster/Protocol.swift
printf '}\n' >> Sources/SweatCaster/Protocol.swift
sed -n '/^public enum AgentChatIntent/,/^public enum AgentIntent/ p' /src/Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentIntent.swift | sed '$d' >> Sources/SweatCaster/Protocol.swift
sed -n '/^enum AgentLocalTool {/,/^struct AgentWebSources/ p' /src/App/AgentConversationTools.swift | sed '$d' >> Sources/SweatCaster/Protocol.swift
sed -n '/^extension AgentLocalTool {/,$p' /src/App/AgentReplyDriver.swift >> Sources/SweatCaster/Protocol.swift
sed -n '/^enum ModelJSON {/,/^enum WorkspacePatch/ p' /src/App/RuntimeSupport.swift | sed '$d' >> Sources/SweatCaster/Protocol.swift
printf '\nenum AgentReplyDriver {\n' >> Sources/SweatCaster/Protocol.swift
sed -n '/^    static func conversationReply/,/^    private func request/ p' /src/App/AgentReplyDriver.swift | sed '$d' >> Sources/SweatCaster/Protocol.swift
printf '}\n' >> Sources/SweatCaster/Protocol.swift
cp /src/Tests/ChatReplyTests.swift /src/Tests/AssistantToolLoopTests.swift /src/Tests/AssistantToolCatalogTests.swift Tests/ChatTests/
swift test --disable-sandbox -j 1 -Xswiftc -disable-batch-mode
