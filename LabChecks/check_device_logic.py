"""Run python LabChecks/check_device_logic.py [--docker faded-k12-test].

Interpret three Swift checks together, directly from the working tree. Only
Foundation and the Swift standard library are required. No package resolution,
model downloads, app build, network calls or persistent test fixtures. The
optional container must already be running with Swift available.

The probe uses production declarations, including the private model-card
decoder, but omits platform entry points. It does not exercise a live transfer,
background URLSession, Keychain, camera, Vision OCR, PDFKit, rendered portraits,
audio synchronization, frame rate or device memory.
"""
import argparse
from pathlib import Path
import subprocess


ROOT = Path(__file__).resolve().parents[1]


def source(path):
    return (ROOT / path).read_text(encoding="utf-8-sig")


def between(text, begin, end):
    """Fail loudly if a production boundary has moved."""
    start = text.index(begin)
    return text[start:text.index(end, start)]


def probe():
    downloads = source("EngineLab/LabDownloads.swift")
    runtime = source("App/GGUFPhoneRuntime.swift")
    hub = source("App/GGUFModelDownloads.swift")
    records = source("Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentRecord.swift")
    tests = ["LabDownloadChecks", "LabImageInputChecks", "LabHumanChecks"]
    # Keep the original declarations, minus UIKit lifecycle, disk access,
    # inference engine, API calls and credential handling. Nothing is mocked.
    code = [
        "import Foundation",
        between(records, "public enum PhoneAgentError:", "\n}"), "}",
        source("App/ModelTransferPolicy.swift"),
        source("App/Qwen35HauhauCS.swift"),
        source("App/Dolphin8B.swift"),
        between(downloads, "enum CloudModelKey {", "extension Notification.Name"),
        between(downloads, "@MainActor enum LabDownloads {", "    static let shared:"),
        between(downloads, "    static let xxs =", "\n}"), "}",
        # The model here needs only its static name, path and size policies.
        "struct GGUFPhoneModel {",
        between(runtime, "    static let prefix =", "    static let root ="),
        between(runtime, "    static func validFileName(", "    static func put("), "}",
        between(hub, "enum GGUFHub {", "    private final class NoRedirect:"),
        between(hub, "    private static let origin =", "    private static let session:"),
        between(hub, "    private static func repoComponents(", "    static func search("),
        between(hub, "    private static func modelDetail(", "    private static func json<"),
        between(hub, "    static func permittedHost(", "\n}"), "}",
        between(source("EngineLab/LabPDF.swift"), "enum LabPDF {", "    #if canImport(PDFKit)"), "}",
        between(source("EngineLab/LabImageInput.swift"), "enum LabImageLimits {", "#if canImport(UIKit)"),
        between(source("EngineLab/LabDirectory.swift"), "enum LabLook:", "\n}"), "}",
        source("EngineLab/LabHumanStyle.swift"),
        source("EngineLab/LabHumanPose.swift"),
    ]
    for name in tests:
        original = source(f"LabChecks/{name}.swift")
        # The Swift interpreter takes top-level calls instead of three @main types.
        if original.count(f"@main struct {name} ") != 1:
            raise ValueError(f"{name} entry point changed")
        code.append(original.replace(f"@main struct {name} ", f"struct {name} ", 1))
    code.append("try await MainActor.run {")
    code.extend(f"    try {name}.main()" for name in tests)
    code.append("}")
    return "\n".join(code)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--docker", help="already running offline Swift container")
    args = parser.parse_args()
    prefix = ["docker", "exec", "-i", args.docker] if args.docker else []
    command = [*prefix, "swift", "-swift-version", "5", "-D", "LAB_DEVICE_CHECKS", "-"]
    subprocess.run(command, input=probe().encode("utf-8"), check=True, timeout=90)
