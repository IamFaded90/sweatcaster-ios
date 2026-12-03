"""Compile the production PC hint selection without the app's expensive dependencies.

This covers optional-result typing and status priority on macOS and Linux Swift.
It does not replace building the SwiftUI view with the iOS SDK.
"""
from pathlib import Path
import argparse
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--swiftc", default="swiftc")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    source = (root / "App/ChatModelRouting.swift").read_text(encoding="utf-8")
    start = source.index("        let pcHint: String?")
    end = source.index("        return ChatModelSelectionButton(", start)
    getter = "    var pcModelHint: String? {\n" + source[start:end] + "        return pcHint\n    }"
    harness = """
struct HintContext {
    var api: Int? = 1
    var modelsLoading = false
    var pcEngineOffline = false
    var pcEngineOfflineMessage = "Motor stoppet"
    var legacyChat = false
    var modelsError: String?
GETTER
}
func expect(_ value: String?, _ expected: String?, _ label: String) {
    precondition(value == expected, label)
}
var state = HintContext()
expect(state.pcModelHint, nil, "Ready catalog must not display an error")
state.modelsError = "Kunne ikke hente modeller"
expect(state.pcModelHint, state.modelsError, "Error must survive")
state.legacyChat = true
expect(state.pcModelHint, "Auto bruger PC’ens standardmodel (v1).", "Legacy model routing")
state.pcEngineOffline = true
expect(state.pcModelHint, "Motor stoppet", "Offline engine beats legacy hint")
state.modelsLoading = true
expect(state.pcModelHint, "Henter PC’ens modeller…", "Refresh beats stale error")
state.api = nil
expect(state.pcModelHint, "PC’en er offline.", "Disconnected beats stale refresh")
state = HintContext()
expect(state.pcModelHint, nil, "Reconnection clears the old status")
print("PC model hint: Swift type-check and 7 state checks passed")
""".replace("GETTER", getter)
    with tempfile.TemporaryDirectory(prefix="faded-chat-hint-") as temporary:
        folder = Path(temporary)
        code = folder / "main.swift"
        code.write_text(harness, encoding="utf-8")
        binary = folder / "hint-check"
        subprocess.run([args.swiftc, "-swift-version", "5", str(code), "-o", str(binary)], check=True)
        subprocess.run([str(binary)], check=True)


if __name__ == "__main__":
    main()
