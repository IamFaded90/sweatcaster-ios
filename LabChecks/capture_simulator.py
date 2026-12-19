"""Capture the currently visible FadedAI Test screen on a booted iOS simulator."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("device", help="Simulator UDID")
    parser.add_argument("bundle", help="Installed FadedAI Test bundle identifier")
    parser.add_argument("output", type=Path, help="New PNG screenshot path")
    args = parser.parse_args()
    if not shutil.which("xcrun"):
        parser.error("Capture requires Xcode and a booted iOS simulator.")
    if args.output.exists() or args.output.suffix.lower() != ".png":
        parser.error("Choose a new PNG file.")
    command = ["xcrun", "simctl"]
    inventory = json.loads(subprocess.check_output(command + ["list", "devices", "booted", "-j"]))
    if not any(d["udid"] == args.device for runtime, devices in inventory["devices"].items()
               if ".iOS-" in runtime for d in devices):
        parser.error("The selected iOS simulator is not booted.")
    subprocess.run(command + ["get_app_container", args.device, args.bundle], check=True,
                   stdout=subprocess.DEVNULL)
    input("Bring FadedAI Test to the foreground and open the intended screen. Press Enter to capture.")
    subprocess.run(command + ["io", args.device, "screenshot", str(args.output)], check=True)
    if args.output.read_bytes()[:8] != b"\x89PNG\r\n\x1a\n":
        sys.exit("Simulator did not produce a PNG.")


if __name__ == "__main__":
    main()
