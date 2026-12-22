"""Check the local Test target and list pending inputs without staging or building.

python LabChecks/check_ready.py [--manifest] [--docker <running-offline-swift-container>]
The two supplementary probes require Swift in the specified container or --native.
Use check_agent.sh separately with existing GRDB and core test objects.
"""
import argparse
import hashlib
import json
import plistlib
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LAB = ROOT / "EngineLab"
PROJECT = ROOT / "FadedEngine.xcodeproj"
WF = ".github/workflows/engine-lab.yml"
SHARED = ("GGUFPhoneRuntime", "Dolphin8B", "Qwen35HauhauCS", "PhoneMemoryBudget",
          "GGUFModelDownloads", "ModelTransferPolicy")
SUPPORT = ("docs/OffGridToolRouter-LICENSE.txt", "tools/inspect_ipa_memory.py",
           "tools/package_memory_request.py")
ALLOWED = ("EngineLab/", "LabChecks/", "Dependencies/ClonedVoiceRuntime/",
           "Dependencies/PhoneAgentCore/", "FadedEngine.xcodeproj/")
EXACT = {WF, *SUPPORT, *("App/" + name + ".swift" for name in SHARED)}
SKIP = {".build", "xcuserdata", "__pycache__", "DerivedData"}
BANNED = {".gguf", ".ipa", ".wav", ".m4a", ".mp3", ".pem", ".key", ".p12",
          ".mlmodelc", ".mlpackage", ".safetensors", ".mobileprovision", ".env"}


def require(condition, reason):
    if not condition:
        raise SystemExit("FAIL " + reason)


def git(*args):
    return subprocess.check_output(["git", "--no-optional-locks", *args], cwd=ROOT).decode("utf-8")


def paths(*args):
    return set(filter(None, git(*args, "-z").split("\0")))


def relevant(path):
    return path.startswith(ALLOWED) or path in EXACT


def validate():
    workflow = (ROOT / WF).read_text(encoding="utf-8")
    pbx = (PROJECT / "project.pbxproj").read_text(encoding="utf-8")
    tracked = paths("ls-files")
    new = paths("ls-files", "--others", "--exclude-standard")
    available = tracked | new
    changed = paths("diff", "--name-only", "HEAD") | new
    pending = sorted(s for s in changed if relevant(s))
    files = [p for p in LAB.glob("*.swift")]
    files += [ROOT / "App" / (name + ".swift") for name in SHARED]
    for path in files:
        name = path.relative_to(ROOT).as_posix()
        require(path.is_file() and name in available, "missing or ignored " + name)
        require(pbx.count('path = "' + name + '"') == 1, "regenerate project for " + name)
    resources = next((line for line in pbx.splitlines() if 'isa = "PBXResourcesBuildPhase"' in line), "")
    for package in ("EngineLab/Assets.xcassets", "EngineLab/Mascot"):
        ref = next((line.split()[0] for line in pbx.splitlines() if f'path = "{package}"' in line), None)
        item = next((line.split()[0] for line in pbx.splitlines() if f'fileRef = "{ref}"' in line), None)
        require(ref and item and f'"{item}"' in resources, "missing iOS resources " + package)
    for folder in (LAB, ROOT / "Dependencies/PhoneAgentCore", ROOT / "Dependencies/ClonedVoiceRuntime"):
        for path in folder.rglob("*"):
            if not path.is_file() or SKIP.intersection(path.relative_to(folder).parts):
                continue
            if path.suffix.lower() not in {".swift", ".plist", ".json", ".resolved", ".tsv", ".entitlements",
                                           ".png", ".jpg", ".jpeg", ".webp", ".svg", ".mp4"}:
                continue
            name = path.relative_to(ROOT).as_posix()
            require(name in available, "ignored build input " + name)
    sparse = workflow.split("sparse-checkout: |", 1)[1].split("sparse-checkout-cone-mode:", 1)[0].split()
    for path in (*SUPPORT, "EngineLab", "Dependencies/PhoneAgentCore", "Dependencies/ClonedVoiceRuntime",
                 *("App/" + name + ".swift" for name in SHARED)):
        require(path in sparse and (ROOT / path).exists(), "sparse input " + path)
    for value in ("com.kellyvv.phoneclaw", "FadedAI Test", "NSSpeechRecognitionUsageDescription",
                  "NSMicrophoneUsageDescription"):
        require(value in pbx and value in workflow, "project or workflow missing " + value)
    require("FadedAI-Test-AltStore.ipa" in workflow and "--require-memory-request" in workflow,
            "missing AltStore/RAM check")
    require("com.apple.developer.kernel.increased-memory-limit" in
            plistlib.loads((LAB / "Engine.entitlements").read_bytes()), "RAM entitlement")
    ET.parse(PROJECT / "xcshareddata/xcschemes/FadedEngine.xcscheme")
    lock = PROJECT / "project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    pins = json.loads(lock.read_bytes())["pins"]
    voice_pins = json.loads((ROOT / "Dependencies/ClonedVoiceRuntime/Package.resolved").read_bytes())["pins"]
    require(all(pin in pins for pin in voice_pins), "voice pins differ")
    require(len(pins) == len({p["identity"] for p in pins}) == len(voice_pins) + 2, "pin count")
    soup = next(p for p in pins if p["identity"] == "swiftsoup")
    require(soup["state"]["revision"] in pbx and soup["location"] in pbx, "SwiftSoup reference")
    manifest = (ROOT / "Dependencies/PhoneAgentCore/Package.swift").read_text(encoding="utf-8")
    grdb = next(p for p in pins if p["identity"] == "grdb.swift")
    require(grdb["state"]["revision"] in manifest and all(
        re.fullmatch("[a-f0-9]{40}", p["state"]["revision"]) for p in pins), "pin mismatch")
    for name in pending:
        path = ROOT / name
        require(not path.is_symlink() and path.is_file(), "missing or symlink " + name)
        require(not SKIP.intersection(path.parts) and path.suffix.lower() not in BANNED
                and not path.name.startswith(".env") and path.stat().st_size < 8_000_000,
                "review unexpected file " + name)
        if path.suffix in {".swift", ".md", ".py", ".sh", ".yml"}:
            require(not re.search(rb"(?m)^(?:<<<<<<< |>>>>>>> |=======\r?$)", path.read_bytes()),
                    "conflict marker " + name)
    print(f"PASS {len(files)} Swift sources, {len(pins)} pins, sparse inputs, test ID, speech and RAM settings")
    print(f"Pending mobile/test files {len(pending)} including {len(new.intersection(pending))} new. "
          f"Outside mobile scope {len(changed.difference(pending))}.")
    return pending


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", action="store_true")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--docker")
    group.add_argument("--native", action="store_true")
    args = parser.parse_args()
    pending = validate()
    if args.docker or args.native:
        for name in ("check_device_logic.py", "check_speech.py"):
            options = ["--docker", args.docker] if args.docker else []
            subprocess.run([sys.executable, "LabChecks/" + name, *options], cwd=ROOT, check=True)
    if args.manifest:
        report = {"base": git("rev-parse", "HEAD").strip(), "branch": git("branch", "--show-current").strip(),
                  "sha256": {p: hashlib.sha256((ROOT / p).read_bytes()).hexdigest() for p in pending}}
        out = ROOT / ".build/engine-lab/pending-mobile.json"
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        print("Manifest", out.relative_to(ROOT).as_posix())


if __name__ == "__main__":
    main()
