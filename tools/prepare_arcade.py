"""Fetch the exact Delta sources used by Arkade; this does not compile or sign anything.

Run before opening the Xcode project on a fresh checkout. Engine code stays in an
ignored dependency directory; the pinned upstream commit pins every submodule too.
"""
from pathlib import Path
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / "Dependencies/Delta"
REVISION = "8d768919b1fb6bf99ec2899b6e8e0146a8268637"
CORES = ["DeltaCore", "GBCDeltaCore", "GBADeltaCore", "NESDeltaCore", "SNESDeltaCore", "N64DeltaCore", "MelonDSDeltaCore"]

def replace_pinned(path, original, replacement, count=1):
    """Apply a narrowly scoped, repeatable compatibility patch to pinned sources."""
    text = path.read_text(encoding="utf-8")
    if text.count(replacement) == count and original not in text.replace(replacement, ""):
        return
    if text.count(original) != count or replacement in text:
        raise RuntimeError(f"Dependency changed; review compatibility patch: {path}")
    path.write_text(text.replace(original, replacement), encoding="utf-8", newline="\n")

def patch_compatibility(root=DEST):
    # DrawThings also builds a module named ZIPFoundation (with an older API).
    # Namespace Delta's dynamic copy so Xcode cannot import the other module or
    # link two libraries exporting the same Swift symbols.
    zip_project = root / "Cores/DeltaCore/External/ZIPFoundation/ZIPFoundation.xcodeproj/project.pbxproj"
    replace_pinned(zip_project, 'PRODUCT_MODULE_NAME = "$(TARGET_NAME:c99extidentifier)";',
                   'PRODUCT_MODULE_NAME = ArcadeZIPFoundation;', count=2)
    replace_pinned(zip_project, 'PRODUCT_NAME = "$(TARGET_NAME:c99extidentifier)";',
                   'PRODUCT_NAME = ArcadeZIPFoundation;', count=2)
    # ZIPFoundation exposes its in-memory Archive initializer in Swift 5 mode.
    # Office document imports use it to avoid staging their contents on disk.
    replace_pinned(zip_project, 'SWIFT_VERSION = 4.0;', 'SWIFT_VERSION = 5.0;', count=2)
    replace_pinned(zip_project, 'path = ZIPFoundation.framework;', 'path = ArcadeZIPFoundation.framework;')
    replace_pinned(root / "Cores/DeltaCore/DeltaCore.xcodeproj/project.pbxproj",
                   'path = ZIPFoundation.framework;', 'path = ArcadeZIPFoundation.framework;')
    replace_pinned(root / "Cores/DeltaCore/DeltaCore/Model/ControllerSkin.swift",
                   'import ZIPFoundation', 'import ArcadeZIPFoundation')
    # ZIPFoundation also exposes a deprecated failable initializer with two
    # arguments. Name the throwing initializer's third argument explicitly.
    replace_pinned(root / "Cores/DeltaCore/DeltaCore/Model/ControllerSkin.swift",
                   "try Archive(url: fileURL, accessMode: .read)",
                   "try Archive(url: fileURL, accessMode: .read, pathEncoding: nil)")
    # Upstream has JIT disabled and uses its interpreter, but still compiles the
    # ARM64 JIT sources unconditionally. They cannot assemble on Intel CI. Keep
    # the real DS interpreter/framework in tests; leave iPhone/ARM64 unchanged.
    replace_pinned(root / "Cores/MelonDSDeltaCore/MelonDSDeltaCore.xcodeproj/project.pbxproj",
                   '\t\t\t\tPRODUCT_NAME = MelonDS;\n',
                   '\t\t\t\t"EXCLUDED_SOURCE_FILE_NAMES[sdk=iphonesimulator*][arch=x86_64]" = "ARMJIT*.cpp ARMJIT*.S ARM_InstrInfo.cpp Arm64Emitter.cpp";\n'
                   '\t\t\t\tPRODUCT_NAME = MelonDS;\n', count=2)

def git(*args, cwd=DEST):
    command = ["git", "-c", "core.longpaths=true", "-c",
                    "url.https://github.com/.insteadOf=git@github.com:", "-c",
                    "url.https://git.code.sf.net/.insteadOf=git://git.code.sf.net/", *args]
    for delay in (5, 15, 45, None):
        result = subprocess.run(command, cwd=cwd, stderr=subprocess.PIPE)
        sys.stderr.write(result.stderr.decode(errors="replace"))
        if result.returncode == 0:
            return
        if delay is None or b"could not resolve host" not in result.stderr.lower():
            result.check_returncode()
        print(f"DNS failure during git {args[0]}; retrying in {delay}s", flush=True)
        time.sleep(delay)

def main():
    if not (DEST / ".git").exists():
        if DEST.exists():
            raise SystemExit("Dependencies/Delta already exists without git metadata; refusing to overwrite it.")
        git("clone", "--no-checkout", "--filter=blob:none", "https://github.com/rileytestut/Delta.git", str(DEST), cwd=ROOT)
    # A detached checkout makes the dependency independent of the moving upstream branch.
    git("fetch", "--depth=1", "origin", REVISION)
    git("checkout", "--detach", REVISION)
    git("submodule", "update", "--init", "--depth", "1", "--recursive", *["Cores/" + name for name in CORES])
    patch_compatibility()
    print("Delta dependencies ready at", REVISION)

if __name__ == "__main__":
    main()
