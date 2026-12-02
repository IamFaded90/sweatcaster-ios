"""Installable metadata for the device and simulator FastWan frameworks."""
from pathlib import Path
import plistlib
import re

PLATFORMS = {"iphoneos": "iPhoneOS", "iphonesimulator": "iPhoneSimulator"}
RESERVED_LAYOUT_DIRECTORIES = {"resources", "contents", "versions", "support files"}


def validate_flat_layout(directories):
    # CFBundle classifies Resources/Contents/Support Files before looking up the
    # plist. Reading the plist directly cannot detect this installation failure.
    for name in directories:
        if name.casefold() in RESERVED_LAYOUT_DIRECTORIES:
            raise ValueError(f"FastWanNative must use a flat iOS framework layout, not {name}/")


def framework_metadata(sdk, sdk_version):
    if sdk not in PLATFORMS or not re.fullmatch(r"\d+(?:\.\d+){0,2}", sdk_version):
        raise ValueError("Invalid native framework SDK")
    return dict(
        CFBundleDevelopmentRegion="en", CFBundleExecutable="FastWanNative",
        CFBundleIdentifier="dk.fadedai.fastwan.native", CFBundleInfoDictionaryVersion="6.0",
        CFBundleName="FastWanNative", CFBundlePackageType="FMWK", CFBundleVersion="1",
        CFBundleShortVersionString="1.0", MinimumOSVersion="18.0",
        CFBundleSupportedPlatforms=[PLATFORMS[sdk]], DTPlatformName=sdk,
        DTPlatformVersion=sdk_version, DTSDKName=sdk + sdk_version,
    )


def validate_metadata(metadata, sdk):
    if sdk not in PLATFORMS or not isinstance(metadata, dict):
        raise ValueError("Invalid FastWanNative Info.plist or platform")
    expected = {
        "CFBundleExecutable": "FastWanNative", "CFBundleIdentifier": "dk.fadedai.fastwan.native",
        "CFBundleInfoDictionaryVersion": "6.0", "CFBundlePackageType": "FMWK",
        "CFBundleSupportedPlatforms": [PLATFORMS[sdk]], "DTPlatformName": sdk,
    }
    for key, value in expected.items():
        if metadata.get(key) != value:
            raise ValueError(f"FastWanNative Info.plist: missing or invalid {key} for {sdk}")
    for key in ("CFBundleVersion", "CFBundleShortVersionString", "MinimumOSVersion", "DTPlatformVersion"):
        if not isinstance(metadata.get(key), str) or not re.fullmatch(r"\d+(?:\.\d+){0,2}", metadata[key]):
            raise ValueError(f"FastWanNative Info.plist: missing or invalid {key}")
    if metadata.get("DTSDKName") != sdk + metadata["DTPlatformVersion"]:
        raise ValueError("FastWanNative Info.plist: DTSDKName does not match the target SDK")


def validate_framework(framework: Path, sdk):
    validate_flat_layout(child.name for child in framework.iterdir() if child.is_dir() or child.is_symlink())
    validate_metadata(plistlib.loads((framework / "Info.plist").read_bytes()), sdk)
    binary = framework / "FastWanNative"
    if not binary.is_file() or binary.stat().st_size == 0:
        raise ValueError("FastWanNative framework executable is missing or empty")


def validate_xcframework(framework: Path):
    metadata = plistlib.loads((framework / "Info.plist").read_bytes())
    platforms = set()
    for item in metadata["AvailableLibraries"]:
        variant = item.get("SupportedPlatformVariant")
        if item["SupportedPlatform"] != "ios" or variant not in (None, "simulator"):
            raise ValueError("Unexpected FastWanNative XCFramework platform")
        sdk = "iphonesimulator" if variant == "simulator" else "iphoneos"
        source = (framework / item["LibraryIdentifier"] / item["LibraryPath"]).resolve()
        if not source.is_relative_to(framework.resolve()) or source.name != "FastWanNative.framework":
            raise ValueError("Invalid native framework slice")
        validate_framework(source, sdk)
        platforms.add(sdk)
    if platforms != set(PLATFORMS):
        raise ValueError("FastWanNative XCFramework must contain device and simulator slices")
