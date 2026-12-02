"""Key compiled Xcode caches and preserve mtimes only for unchanged tracked inputs."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess


INPUT_ROOTS = ("App", "Shared", "Widgets", "ShareExtension", "BroadcastExtension",
               "Tests", "Dependencies", "SweatCaster.xcodeproj")


def digest(path):
    hasher = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            hasher.update(chunk)
    return hasher.hexdigest()


def tracked_inputs(root):
    output = subprocess.check_output(["git", "ls-files", "-z", "--", *INPUT_ROOTS], cwd=root)
    return [Path(name) for name in output.decode("utf-8").split("\0") if name]


def snapshot(root, manifest, paths):
    files = {}
    for relative in paths:
        path = root / relative
        if path.is_file() and not path.is_symlink():
            stat = path.stat()
            files[relative.as_posix()] = {"sha256": digest(path), "mtime_ns": stat.st_mtime_ns,
                                          "mode": stat.st_mode}
    manifest.parent.mkdir(parents=True, exist_ok=True)
    manifest.write_text(json.dumps({"version": 1, "files": files}), encoding="utf-8")
    return len(files)


def restore(root, manifest, paths):
    if not manifest.is_file():
        return 0
    try:
        document = json.loads(manifest.read_text(encoding="utf-8"))
        if not isinstance(document, dict) or document.get("version") != 1:
            return 0
        files = document["files"]
        if not isinstance(files, dict):
            return 0
    except (OSError, ValueError, KeyError):
        return 0
    restored = 0
    # Iterate trusted git paths, never arbitrary paths from the cached manifest.
    for relative in paths:
        path = root / relative
        row = files.get(relative.as_posix())
        if not isinstance(row, dict) or not path.is_file() or path.is_symlink():
            continue
        mtime = row.get("mtime_ns")
        if type(mtime) is not int:
            continue
        try:
            stat = path.stat()
            if (row.get("mode") == stat.st_mode and 0 < mtime <= stat.st_mtime_ns
                    and digest(path) == row.get("sha256")):
                os.utime(path, ns=(stat.st_atime_ns, mtime))
                restored += 1
        except (OSError, OverflowError):
            continue
    return restored


def cache_key(root, packages, platform, environment, toolchain):
    state = packages / "workspace-state.json"
    # Resolve first. A missing dependency graph must not select a broad stale cache.
    resolved = json.loads(state.read_text(encoding="utf-8"))
    hasher = hashlib.sha256()
    identity = {"platform": platform, "toolchain": toolchain,
                "image": environment.get("ImageVersion", "unknown"),
                "host_arch": environment.get("RUNNER_ARCH", "unknown"),
                "simulator_mode": environment.get("FADEDAI_INTEL_SIMULATOR_TESTS", "0"),
                "workspace": str(root.resolve()), "packages": str(packages.resolve()),
                "resolved": resolved}
    hasher.update(json.dumps(identity, sort_keys=True).encode("utf-8"))
    # Package manifests, local native sources, project flags and the CI invocation
    # belong to the key. App edits may reuse dependencies but are rebuilt by Xcode.
    paths = [p for p in tracked_inputs(root) if p.parts[0] in ("Dependencies", "SweatCaster.xcodeproj")]
    paths += [Path(".github/workflows/build.yml"), Path("tools/xcode_cache.py"),
              Path("tools/prepare_arcade.py"),
              Path("tools/prepare_fastwan_native.py"), Path("tools/patch_fastwan_native.py"),
              Path("tools/fastwan_framework_metadata.py"), Path("tools/embed_fastwan_native.py")]
    for relative in sorted(set(paths)):
        path = root / relative
        if path.is_file():
            hasher.update(relative.as_posix().encode("utf-8"))
            hasher.update(digest(path).encode("ascii"))
    return f"xcode-products-v1-{platform}-{hasher.hexdigest()[:32]}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("key", "restore", "snapshot"))
    parser.add_argument("--root", type=Path, default=Path.cwd())
    parser.add_argument("--derived-data", type=Path)
    parser.add_argument("--packages", type=Path)
    parser.add_argument("--platform", choices=("iphoneos", "iphonesimulator"))
    args = parser.parse_args()
    if args.action == "key":
        if args.packages is None or args.platform is None:
            parser.error("key requires --packages and --platform")
        toolchain = subprocess.check_output(["xcodebuild", "-version"], text=True)
        toolchain += subprocess.check_output(["xcrun", "--sdk", args.platform, "--show-sdk-build-version"], text=True)
        prefix = cache_key(args.root, args.packages, args.platform, os.environ, toolchain)
        print(f"Compiled cache prefix: {prefix}")
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
            output.write(f"prefix={prefix}\n")
    else:
        if args.derived_data is None:
            parser.error("restore/snapshot requires --derived-data")
        manifest = args.derived_data / "fadedai-inputs.json"
        operation = restore if args.action == "restore" else snapshot
        count = operation(args.root, manifest, tracked_inputs(args.root))
        print(f"{args.action}: {count} tracked build inputs")


if __name__ == "__main__":
    main()
