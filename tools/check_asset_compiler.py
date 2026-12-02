"""Exercise the real app asset catalog before paying for the full dependency build."""
import argparse
from pathlib import Path
import sys

from run_xcode import run


def asset_command(platform, output):
    return ["xcrun", "--sdk", platform, "actool", "App/Assets.xcassets",
            "--compile", str(output), "--output-format", "human-readable-text",
            "--notices", "--warnings", "--app-icon", "AppIcon", "--compress-pngs",
            "--enable-on-demand-resources", "YES", "--development-region", "da",
            "--target-device", "iphone", "--target-device", "ipad",
            "--minimum-deployment-target", "18.0", "--platform", platform,
            "--output-partial-info-plist", str(output / "partial.plist")]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--platform", choices=("iphoneos", "iphonesimulator"), required=True)
    parser.add_argument("--directory", type=Path, required=True)
    args = parser.parse_args()
    output = args.directory / "compiled-assets"
    output.mkdir(parents=True, exist_ok=True)
    # This catalog compiled in 38 seconds on build 116; 10 minutes is ample margin.
    return run(asset_command(args.platform, output), args.directory / "assets.log",
               args.directory / "diagnostics", timeout=600, quiet_seconds=300)


if __name__ == "__main__":
    sys.exit(main())
