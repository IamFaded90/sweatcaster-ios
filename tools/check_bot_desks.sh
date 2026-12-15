#!/bin/sh
# Portable tests of actual Swift journals, receipt handling and asset removal.
# Only transport, desktop image rendering, village UI and the package root are
# substituted. No account, external request or iOS build is involved.
set -eu
cd "$1"
tmp=$(mktemp -d)
trap 'rm -f "$tmp/inputs.swift" "$tmp/pc.swift" "$tmp/desk-test"; rmdir "$tmp"' EXIT
sed -n '1p;/^enum AssistantWorkspaceToolInput/,/^}/p' App/AssistantToolCatalog.swift > "$tmp/inputs.swift"
{
    echo 'import Foundation'
    echo '#if canImport(FoundationNetworking)'
    echo 'import FoundationNetworking'
    echo '#endif'
    cat App/BotComputerAPI.swift
    echo
    sed '/^import /{/^import Observation/!d;}' App/BotComputerStore.swift
    echo
    echo 'actor InterruptedInstall {'
    echo 'let directory: URL; var activeRun: UUID?; var installing = false'
    echo 'init(_ directory: URL, _ id: UUID) { self.directory = directory; self.activeRun = id }'
    sed -n '/^    private func interrupted(/,/^    private func verified(/p' App/PhoneLinuxAssets.swift | sed '$d'
    sed -n '/^    func release(/,/^    }/p' App/PhoneLinuxAssets.swift
    sed -n '/^    func remove()/,$p' App/PhoneLinuxAssets.swift
    echo
    # Real PC workflow with a thin replacement for SwiftUI state.
    echo 'extension RunnerProbe {'
    sed -n '/^    func stopComputer(/,/^    }/p' App/AgentWorkspaceRunner.swift
    sed -n '/^    private func computer(/,/^    }/p' App/AgentWorkspaceRunner.swift | sed 's/private func computer/func computer/'
    sed -n '/^    private func accept(/,/^    }/p' App/AgentWorkspaceRunner.swift
    echo '}'
} | tr -d '\r' > "$tmp/pc.swift"
swiftc -swift-version 6 -parse-as-library App/AgentWorkspace.swift App/AgentWorkReview.swift \
    App/BrowserWork.swift App/AssistantResultCheck.swift App/LocalCode.swift \
    "$tmp/inputs.swift" "$tmp/pc.swift" tools/BotDeskChecks.swift -o "$tmp/desk-test"
"$tmp/desk-test"
