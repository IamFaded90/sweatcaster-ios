"""Exercise the real app asset catalog before paying for the full dependency build."""
import argparse
from pathlib import Path
import plistlib
import re
import shutil
import sys

from run_xcode import run


CATALOG_FILES = {
    "Assets.car": b"BOMStore",
    "AppIcon60x60@2x.png": b"\x89PNG\r\n\x1a\n",
    "AppIcon76x76@2x~ipad.png": b"\x89PNG\r\n\x1a\n",
}
ICON_FILES = {
    "CFBundleIcons": ["AppIcon60x60"],
    "CFBundleIcons~ipad": ["AppIcon60x60", "AppIcon76x76"],
}


def asset_command(platform, output):
    return ["xcrun", "--sdk", platform, "actool", "App/Assets.xcassets",
            "--compile", str(output), "--output-format", "human-readable-text",
            "--notices", "--warnings", "--app-icon", "AppIcon", "--compress-pngs",
            "--enable-on-demand-resources", "YES", "--development-region", "da",
            "--target-device", "iphone", "--target-device", "ipad",
            "--minimum-deployment-target", "18.0", "--platform", platform,
            "--output-partial-info-plist", str(output / "partial.plist")]


def compiled_icon_metadata(output):
    for name, signature in CATALOG_FILES.items():
        with (output / name).open("rb") as stream:
            if stream.read(len(signature)) != signature or not stream.read(1):
                raise ValueError(f"Invalid precompiled asset: {name}")
    document = plistlib.loads((output / "partial.plist").read_bytes())
    return validate_primary_icons(document)


def validate_primary_icons(document):
    expected = {key: {"CFBundlePrimaryIcon": {"CFBundleIconFiles": files, "CFBundleIconName": "AppIcon"}}
                for key, files in ICON_FILES.items()}
    if not isinstance(document, dict) or any(document.get(key) != value for key, value in expected.items()):
        raise ValueError("The compiled catalog must contain the expected iPhone and iPad icon metadata.")
    return expected


def exclude_app_catalog(project, output):
    compiled_icon_metadata(output)
    text = project.read_bytes().decode("utf-8")
    # Resolve the reference chain inside the app's resource phase only.
    prefix = r"^\s*([A-F0-9]{24}) = \{ isa = "
    catalog, = re.findall(prefix + r"PBXFileReference; [^\r\n]*?\bpath = Assets\.xcassets;", text, re.M)
    item, = re.findall(prefix + rf"PBXBuildFile; fileRef = {catalog};", text, re.M)
    target_phases, = re.findall(r"^\s*[A-F0-9]{24} = \{ isa = PBXNativeTarget; name = SweatCaster;"
                                r" productName = FadedAI;[^\r\n]*?\bbuildPhases = \(([^)]*)\);", text, re.M)
    phases = {phase.strip() for phase in target_phases.split(",")}
    matches = [(phase, files) for phase, files in re.findall(
        prefix + r"PBXResourcesBuildPhase; [^\r\n]*?\bfiles = \(([^)]*)\);", text, re.M)
        if item in {file.strip() for file in files.split(",")}]
    if len(matches) != 1 or matches[0][0] not in phases:
        raise ValueError("Could not identify the unique app asset resource entry.")
    _, files = matches[0]
    updated = re.sub(rf"\b{item},\s*|,\s*{item}\s*$|^\s*{item}\s*$", "", files, count=1)
    if updated == files:
        raise ValueError("The app asset resource entry could not be removed.")
    old_list = f"files = ({files});"
    if text.count(old_list) != 1:
        raise ValueError("The app resource phase contents were ambiguous.")
    project.write_bytes(text.replace(old_list, f"files = ({updated});", 1).encode("utf-8"))


def install_app_catalog(app, output):
    icons = compiled_icon_metadata(output)
    bundle_info = app / "Info.plist"
    original = bundle_info.read_bytes()
    document = plistlib.loads(original)
    if document.get("CFBundleIdentifier") != "dk.sweatcaster.ios" or (app / "_CodeSignature").exists():
        raise ValueError("Expected the unsigned FadedAI app bundle.")
    for name in CATALOG_FILES:
        shutil.copyfile(output / name, app / name)
    document.update(icons)
    style = plistlib.FMT_BINARY if original.startswith(b"bplist") else plistlib.FMT_XML
    bundle_info.write_bytes(plistlib.dumps(document, fmt=style, sort_keys=False))
    print("Installed the compiled app catalog and both icon sets.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--platform", choices=("iphoneos", "iphonesimulator"), required=True)
    parser.add_argument("--directory", type=Path, required=True)
    actions = parser.add_mutually_exclusive_group()
    actions.add_argument("--exclude-from-project", type=Path)
    actions.add_argument("--install-in-app", type=Path)
    args = parser.parse_args()
    output = args.directory / "compiled-assets"
    if (args.exclude_from_project or args.install_in_app) and args.platform != "iphoneos":
        parser.error("Precompiled catalog packaging is only used for iPhone device builds.")
    if args.exclude_from_project:
        exclude_app_catalog(args.exclude_from_project, output)
        return 0
    if args.install_in_app:
        install_app_catalog(args.install_in_app, output)
        return 0
    output.mkdir(parents=True, exist_ok=True)
    # This catalog compiled in 38 seconds on build 116; 10 minutes is ample margin.
    result = run(asset_command(args.platform, output), args.directory / "assets.log",
                 args.directory / "diagnostics", timeout=600, quiet_seconds=300)
    if result == 0 and args.platform == "iphoneos":
        compiled_icon_metadata(output)
    return result


if __name__ == "__main__":
    sys.exit(main())
