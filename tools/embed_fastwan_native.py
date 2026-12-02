"""Embed the matching native XCFramework slice, including transitive SPM use."""
import argparse
import os
from pathlib import Path
import plistlib
import shutil
import subprocess

from fastwan_framework_metadata import validate_framework


def select(framework: Path, platform: str, architecture: str) -> Path:
    metadata = plistlib.loads((framework / "Info.plist").read_bytes())
    variant = "simulator" if platform == "iphonesimulator" else None
    for item in metadata["AvailableLibraries"]:
        if (item["SupportedPlatform"] == "ios" and item.get("SupportedPlatformVariant") == variant
                and architecture in item["SupportedArchitectures"]):
            source = (framework / item["LibraryIdentifier"] / item["LibraryPath"]).resolve()
            if not source.is_relative_to(framework.resolve()) or source.name != "FastWanNative.framework":
                raise ValueError("Invalid native framework slice")
            return source
    raise ValueError(f"No native FastWan slice for {platform}/{architecture}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--platform", required=True, choices=["iphoneos", "iphonesimulator"])
    parser.add_argument("--arch", required=True)
    args = parser.parse_args()
    framework = Path(__file__).resolve().parents[1] / "Dependencies/OfflineVideoRuntime/Frameworks/FastWanNative.xcframework"
    if not framework.exists():
        if os.environ.get("FADEDAI_REQUIRE_FASTWAN_NATIVE") == "1":
            raise SystemExit("Native FastWan framework was not prepared.")
        print("Native video not prepared; portable runtime remains unavailable.")
        return
    if not args.app.is_dir() or args.app.suffix != ".app":
        raise SystemExit("Expected the built app bundle, not another directory.")
    source = select(framework, args.platform, args.arch)
    validate_framework(source, args.platform)
    target = args.app / "Frameworks/FastWanNative.framework"
    if not target.resolve().is_relative_to(args.app.resolve()):
        raise ValueError("Framework destination escaped the app")
    shutil.copytree(source, target, dirs_exist_ok=True)
    validate_framework(target, args.platform)
    identity = os.environ.get("EXPANDED_CODE_SIGN_IDENTITY")
    if os.environ.get("CODE_SIGNING_ALLOWED") != "NO" and identity:
        subprocess.run(["codesign", "--force", "--sign", identity, "--preserve-metadata=identifier,flags", str(target)], check=True)
    print("Embedded native FastWan framework:", args.platform, args.arch)


if __name__ == "__main__":
    main()
