"""Quiesce compilers owned by one DerivedData directory before archiving its cache."""
import argparse
import os
from pathlib import Path
import shlex
import signal
import subprocess
import sys
import time


COMPILERS = {"xcodebuild", "swiftc", "swift-frontend", "clang", "clang++", "ld",
             "actool", "ibtool", "metal", "metallib"}


def owned_workers(output, derived_data):
    root = str(derived_data).rstrip("/")
    if not root.startswith("/") or root.count("/") < 3:
        raise ValueError("An absolute, specific DerivedData directory is required")
    found = set()
    for line in output.splitlines():
        try:
            words = shlex.split(line)
            pid = int(words[0])
        except (ValueError, IndexError):
            continue
        if pid <= 1 or pid == os.getpid() or len(words) < 2 or Path(words[1]).name not in COMPILERS:
            continue
        # Flags such as -fmodule-map-file=/path also belong to this build.
        values = [word.split("=", 1)[-1] for word in words[2:]]
        if any(value == root or value.startswith(root + "/") for value in values):
            found.add(pid)
    return found


def process_list():
    # Inspect privately; never print command arguments, which may contain secrets.
    return subprocess.check_output(["ps", "-axo", "pid=,command="], text=True, timeout=10)


def quiesce(derived_data, *, listing=process_list, kill=os.kill, pause=time.sleep,
            clock=time.monotonic, grace=8, force_grace=3):
    def workers():
        return owned_workers(listing(), derived_data)

    initial = workers()
    if not initial:
        return 0
    for sig, duration in ((signal.SIGTERM, grace), (signal.SIGKILL, force_grace)):
        remaining = workers()
        if not remaining:
            return len(initial)
        for pid in remaining:
            try:
                kill(pid, sig)
            except ProcessLookupError:
                pass
        deadline = clock() + duration
        while clock() < deadline:
            if not workers():
                return len(initial)
            pause(0.25)
    if workers():
        raise RuntimeError("Build workers are still writing; compilation cache must not be saved")
    return len(initial)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--derived-data", required=True, type=Path)
    args = parser.parse_args()
    if sys.platform != "darwin":
        parser.error("This cleanup is only for the macOS Xcode runner")
    count = quiesce(args.derived_data.resolve())
    print(f"DerivedData is quiet; stopped {count} remaining build workers.")


if __name__ == "__main__":
    main()
