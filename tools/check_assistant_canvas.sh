#!/bin/sh
# Standalone workspace check. No app, simulator, user files or network required.
set -eu
cd "${1:-$(dirname "$0")/..}"
dir=$(mktemp -d)
trap 'rm -f "$dir/inputs.swift" "$dir/canvas-test"; rmdir "$dir"' EXIT
sed -n '1p;/^enum AssistantWorkspaceToolInput/,/^}/p' App/AssistantToolCatalog.swift > "$dir/inputs.swift"
swiftc App/AgentWorkspace.swift App/AgentWorkReview.swift App/BrowserWork.swift \
    App/AssistantResultCheck.swift "$dir/inputs.swift" tools/AssistantCanvasChecks.swift -o "$dir/canvas-test"
"$dir/canvas-test"
