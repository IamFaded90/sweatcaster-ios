#!/bin/sh
# Portable integration contracts. No IPA or Apple-platform build.
set -eu
check_dir=$(mktemp -d /tmp/faded-integration.XXXXXX)
trap 'rm -rf "$check_dir"' EXIT
mkdir -p "$check_dir/Sources/SweatCaster" "$check_dir/Tests/IntegrationTests"
cd "$check_dir"
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "IntegrationChecks", targets: [
    .target(name: "SweatCaster"),
    .testTarget(name: "IntegrationTests", dependencies: ["SweatCaster"])
], swiftLanguageModes: [.v5])
SWIFT
cp /src/App/AssistantWorkingContext.swift Sources/SweatCaster/
cp /src/App/AssistantToolCatalog.swift /src/App/AssistantToolLoop.swift Sources/SweatCaster/
# Exercise the exact catalogue used on iOS, without importing GRDB or downloading packages.
core=/src/Dependencies/PhoneAgentCore/Sources/PhoneAgentCore
{
    printf 'import Foundation\n'
    sed -n '/^public struct AgentToolSpec: Sendable {/,/^}/p' "$core/AgentRecord.swift"
    for owner in AgentSourceAccess AgentSharedDocumentSearch CardSaleEvidence AgentToolDiscovery; do
        printf 'public enum %s {\n' "$owner"
        sed -n '/^    public static let .* = AgentToolSpec(/p' "$core/$owner.swift"
        sed -n '/^    public static func asksAboutToolsOnly(/,/^    }/p' "$core/$owner.swift"
        printf '}\n'
    done
    printf 'public extension AgentToolSpec {\n'
    sed -n '/^    static let publicSearch = AgentToolSpec(/,/^    var receiptEligible:/p' "$core/AgentToolDiscovery.swift"
    printf '}\n'
    sed -n '/^public enum AgentToolCatalog {/,/^}/p' "$core/AgentToolDiscovery.swift"
} > Sources/SweatCaster/SharedToolCatalog.swift
printf 'import Foundation\n' > Sources/SweatCaster/PublicLookupEvidence.swift
sed -n '/^public enum PublicLookupEvidence/,/^public enum AgentIntent/ p' /src/Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentIntent.swift | sed '$d' >> Sources/SweatCaster/PublicLookupEvidence.swift
cp /src/App/AssistantSpecialistHandoff.swift Sources/SweatCaster/
cp /src/App/AssistantPreferenceSemantics.swift /src/App/AgentPersonalPreferences.swift /src/App/AgentReplyQuality.swift Sources/SweatCaster/
cp /src/App/AssistantRevisionIntent.swift /src/App/AgentWorkspace.swift /src/App/AgentWorkReview.swift Sources/SweatCaster/
cp /src/App/BrowserWork.swift Sources/SweatCaster/
cp /src/App/AssistantResultCheck.swift Sources/SweatCaster/
cp /src/App/AssistantCapabilities.swift Sources/SweatCaster/
cp /src/App/AssistantJobRecord.swift Sources/SweatCaster/
cp /src/App/AssistantScriptRequest.swift /src/App/LocalCode.swift Sources/SweatCaster/
cp /src/App/AssistantAudioMetrics.swift Sources/SweatCaster/
cp /src/App/AssistantVisualReport.swift Sources/SweatCaster/
cp /src/App/AssistantWatch.swift Sources/SweatCaster/
cp /src/App/AssistantToolEvidence.swift Sources/SweatCaster/
cp /src/App/AgentShortcutBridge.swift Sources/SweatCaster/
cp /src/App/AgentInternetPayload.swift /src/App/AgentPhoneMail.swift /src/App/AgentGmailCleanupModels.swift Sources/SweatCaster/
cp /src/Tests/AssistantWorkingContextTests.swift Tests/IntegrationTests/
cp /src/Tests/AssistantToolCatalogTests.swift /src/Tests/AssistantToolLoopTests.swift Tests/IntegrationTests/
cp /src/Tests/AssistantSpecialistHandoffTests.swift Tests/IntegrationTests/
cp /src/Tests/AssistantPreferenceTests.swift Tests/IntegrationTests/
cp /src/Tests/AssistantRevisionTests.swift Tests/IntegrationTests/
cp /src/Tests/AssistantResultCheckTests.swift Tests/IntegrationTests/
cp /src/Tests/AssistantCapabilitiesTests.swift Tests/IntegrationTests/
cp /src/Tests/AssistantJobTests.swift Tests/IntegrationTests/
cp /src/Tests/AssistantScriptTests.swift Tests/IntegrationTests/
cp /src/Tests/AssistantAudioMetricsTests.swift Tests/IntegrationTests/
cp /src/Tests/AssistantVisualReportTests.swift Tests/IntegrationTests/
cp /src/Tests/AssistantWatchTests.swift Tests/IntegrationTests/
cp /src/Tests/AgentWorkspaceTests.swift /src/Tests/AgentWorkReviewTests.swift Tests/IntegrationTests/
cp /src/Tests/BrowserWorkTests.swift Tests/IntegrationTests/
cp /src/Tests/AgentInternetTests.swift Tests/IntegrationTests/
swift test --disable-sandbox
