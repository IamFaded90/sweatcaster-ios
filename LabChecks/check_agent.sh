#!/bin/bash
# Tests only. Use existing offline Swift PhoneAgentCore and GRDB test objects.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" != "--voices" ]]; then
    : "${GRDB_SQLITE:?path to GRDBSQLite}" "${GRDB_DEBUG:?directory containing Modules and GRDB.build}"
    : "${TEST_CORE:?directory containing PhoneAgentCore.swiftmodule and PhoneAgentCore.o}"
fi
tmp="$(mktemp -d)"
trap 'rm -f -- "$tmp/"*; rmdir -- "$tmp"' EXIT
flags=(-parse-as-library -swift-version 5 -I "${TEST_CORE:-.}" -I "${GRDB_SQLITE:-.}" -I "${GRDB_DEBUG:-.}/Modules")
common=(EngineLab/Lab{Directory,BotWork,ReceiptTable,ReadCheckpoint,Speech,Voice,HumanStyle,Services,ServiceAccess,MCP,ServiceOAuth,Connections,Session,Web,Cloud,CloudAPI}.swift EngineLab/LabCatalog*.swift)
chat=(EngineLab/Lab{Chat,Reminders,Policy,PDF}.swift LabChecks/LabFixture.swift App/{Qwen35HauhauCS,PhoneMemoryBudget,Dolphin8B}.swift)
probe() {
    local check=$1
    shift
    swiftc "${flags[@]}" -D LAB_SERVICE_TESTS -D LAB_CLOUD_CHECKS -D LAB_BOT_CHECKS -D LAB_CHAT_FIXTURE \
      "${common[@]}" "$@" "LabChecks/$check.swift" "$TEST_CORE/PhoneAgentCore.o" "$GRDB_DEBUG"/GRDB.build/*.swift.o -lsqlite3 -o "$tmp/$check"
    "$tmp/$check"
}
if [[ "${1:-}" == "--router" ]]; then
    probe LabRouterProbe -D LAB_ROUTER_PROBE
    exit 0
fi
voiceprobe() {
    local check=$1
    shift
    swiftc -parse-as-library -swift-version 5 "$@" "LabChecks/$check.swift" -o "$tmp/$check"
    "$tmp/$check"
}
voiceprobe LabListeningChecks EngineLab/LabListening.swift
voiceprobe LabWeatherChecks EngineLab/LabPrecipitation.swift
voiceprobe LabRecipeChecks EngineLab/LabRecipe.swift
voiceprobe LabEventCursorChecks EngineLab/LabEventCursor.swift
voiceprobe LabTextWorkflowChecks EngineLab/LabTextWorkflow.swift
voiceprobe LabTestProgressChecks EngineLab/LabTestProgress.swift
voiceprobe LabMetricsChecks EngineLab/LabTestProgress.swift EngineLab/LabMetrics.swift
voiceprobe LabDiagnosticChecks EngineLab/LabTestProgress.swift EngineLab/LabMetrics.swift EngineLab/LabDiagnosticReport.swift
voiceprobe LabVoiceChecks -D LAB_VOICE_GATE_CHECKS EngineLab/LabVoice{,Gate}.swift
voiceprobe LabCloneChecks EngineLab/LabCloneStore.swift
voiceprobe LabElevenChecks EngineLab/LabEleven.swift
voiceprobe LabSuperChecks -D LAB_SUPER_CORE EngineLab/LabSuperPack.swift \
    EngineLab/SuperRuntime/Sources/LabSuperRuntime/Supertonic3{Constants,Error,UnicodeProcessor,TextChunker,LatentSampler}.swift
swiftc -frontend -parse -target arm64-apple-ios18.0 EngineLab/SuperRuntime/Sources/LabSuperRuntime/*.swift \
    Dependencies/ClonedVoiceRuntime/Sources/FadedAICloneRuntime/*.swift
if [[ "${1:-}" == "--voices" ]]; then
    swiftc -frontend -parse -target arm64-apple-ios18.0 EngineLab/*.swift
    exit 0
fi
probe LabHealthChecks EngineLab/LabHealthProbe.swift
probe LabBotWorkChecks
probe LabServiceChecks
probe LabSessionChecks
probe LabChatAccessChecks "${chat[@]}"
probe LabChatCloudChecks "${chat[@]}"
probe LabCloudChecks
probe LabComputerChecks EngineLab/LabComputerPairing.swift
swiftc -frontend -parse -target arm64-apple-ios18.0 EngineLab/*.swift
