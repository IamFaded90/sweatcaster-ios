"""Reproduce the native FastWan XCFramework before Swift package resolution.

Compiles a native library only, never an app/IPA, and never pushes anything.
Source/model pins and the port are kept separate from existing image engines.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import shutil
import subprocess
import urllib.request
import zipfile

from patch_fastwan_native import patch
from fastwan_framework_metadata import framework_metadata, validate_framework, validate_xcframework

ROOT = Path(__file__).resolve().parents[1]
PIN = "9caad4d6c59f46615c21962fc349d67877c9213d"
GGML_PIN = "704429213520894e6ed9afb88003d8dc60c685f6"
OUTPUT = ROOT / "Dependencies/OfflineVideoRuntime/Frameworks/FastWanNative.xcframework"


def signature(with_vace_probe=False):
    digest = hashlib.sha256((PIN + GGML_PIN + platform.machine()).encode())
    paths = [Path(__file__), ROOT / "tools/patch_fastwan_native.py",
             ROOT / "tools/fastwan_framework_metadata.py"]
    paths += sorted((ROOT / "Dependencies/FastWanNative").glob("*"))
    paths += sorted((ROOT / "Dependencies/FastWanKernels/Sources/CFastWan").rglob("*"))
    if with_vace_probe:
        digest.update(b"vace-probe")
        probe = ROOT / "tools/wan_vace_preprocess"
        paths += [probe / name for name in (
            "apply_sd_cpp_experiment.py", "anchor_guide.hpp", "sd_cpp_conditioning.hpp",
        )]
    for file in paths:
        if file.is_file():
            digest.update(str(file.relative_to(ROOT)).encode())
            digest.update(file.read_bytes())
    return digest.hexdigest()


def fetch(repo, pin, target, cache):
    if target.exists():
        raise RuntimeError(f"Refusing to overwrite an existing source directory: {target}")
    archive = cache / f"{repo.split('/')[-1]}-{pin}.zip"
    if not archive.exists():
        request = urllib.request.Request(f"https://codeload.github.com/{repo}/zip/{pin}",
                                         headers={"User-Agent": "FadedAI-native-video"})
        with urllib.request.urlopen(request, timeout=120) as response, archive.open("wb") as file:
            shutil.copyfileobj(response, file, 1024 * 1024)
    with zipfile.ZipFile(archive) as source:
        for item in source.infolist():
            parts = Path(item.filename).parts[1:]
            if not parts or item.is_dir():
                continue
            destination = target.joinpath(*parts).resolve()
            if not destination.is_relative_to(target.resolve()):
                raise ValueError("Unsafe native archive path")
            destination.parent.mkdir(parents=True, exist_ok=True)
            with source.open(item) as file, destination.open("wb") as out:
                shutil.copyfileobj(file, out)


def run(command, **kwargs):
    subprocess.run([str(x) for x in command], check=True, **kwargs)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sources-only", action="store_true")
    parser.add_argument("--with-vace-probe", action="store_true",
                        default=os.environ.get("FADEDAI_WITH_VACE_PROBE") == "1",
                        help="Include the opt-in reference-video device probe in the native framework.")
    args = parser.parse_args()
    stamp = signature(args.with_vace_probe)
    receipt = OUTPUT.parent / "fastwan-native.json"
    if OUTPUT.exists() and receipt.exists() and json.loads(receipt.read_text()).get("signature") == stamp:
        validate_xcframework(OUTPUT)
        print("Pinned FastWan native framework already prepared.")
        return
    work = ROOT / ".build/native-fastwan" / stamp[:16]
    cache = ROOT / ".build/native-fastwan/archives"
    work.mkdir(parents=True, exist_ok=True); cache.mkdir(parents=True, exist_ok=True)
    source = work / "sd-cpp"
    if not (work / "source-ready.json").exists():
        if source.exists():
            raise RuntimeError("Incomplete native sources. Use a new work folder; do not silently reuse a partial patch.")
        fetch("haplollc/stable-diffusion.cpp", PIN, source, cache)
        fetch("haplollc/ggml", GGML_PIN, source / "ggml", cache)
        patch(source)
        if args.with_vace_probe:
            from wan_vace_preprocess.apply_sd_cpp_experiment import patch as patch_vace
            patch_vace(source)
        (work / "source-ready.json").write_text(json.dumps({"signature": stamp}) + "\n")
    if args.sources_only:
        print(source)
        return
    if platform.system() != "Darwin":
        raise SystemExit("Apple's SDK is required for XCFramework compilation. Sources are ready; no IPA was started.")
    cmake = shutil.which("cmake")
    if not cmake:
        raise SystemExit("Install CMake before preparing the native video framework.")
    generator = "Ninja" if shutil.which("ninja") else "Unix Makefiles"
    packages = []
    cpp_flags = "-DGGMLMetalClass=FadedFastWanMetalClass"
    if args.with_vace_probe:
        cpp_flags += " -DFADEDAI_VACE_PROBE=1"
    for sdk, architecture, variant in [("iphoneos", "arm64", "device"),
                                        ("iphonesimulator", platform.machine(), "simulator")]:
        build = work / variant
        sysroot = subprocess.check_output(["xcrun", "--sdk", sdk, "--show-sdk-path"], text=True).strip()
        sdk_version = subprocess.check_output(["xcrun", "--sdk", sdk, "--show-sdk-version"], text=True).strip()
        run([cmake, "-S", source, "-B", build, "-G", generator,
             "-DCMAKE_SYSTEM_NAME=iOS", f"-DCMAKE_OSX_SYSROOT={sysroot}",
             f"-DCMAKE_OSX_ARCHITECTURES={architecture}", "-DCMAKE_OSX_DEPLOYMENT_TARGET=18.0",
             "-DCMAKE_BUILD_TYPE=Release", "-DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY",
             "-DCMAKE_C_VISIBILITY_PRESET=hidden", "-DCMAKE_CXX_VISIBILITY_PRESET=hidden",
             "-DCMAKE_VISIBILITY_INLINES_HIDDEN=ON",
             "-DCMAKE_C_FLAGS=-DGGMLMetalClass=FadedFastWanMetalClass",
             f"-DCMAKE_CXX_FLAGS={cpp_flags}",
             "-DCMAKE_OBJC_FLAGS=-DGGMLMetalClass=FadedFastWanMetalClass",
             "-DCMAKE_OBJCXX_FLAGS=-DGGMLMetalClass=FadedFastWanMetalClass",
             "-DSD_BUILD_EXAMPLES=OFF", "-DSD_BUILD_SHARED_LIBS=ON", "-DSD_BUILD_SHARED_GGML_LIB=OFF",
             "-DSD_WEBP=OFF", "-DSD_WEBM=OFF", "-DGGML_NATIVE=OFF", "-DGGML_OPENMP=OFF", "-DGGML_CPU_KLEIDIAI=OFF",
             f"-DSD_METAL={'ON' if sdk == 'iphoneos' else 'OFF'}", "-DGGML_METAL_EMBED_LIBRARY=ON"])
        # Bound peak compiler RAM on hosted Intel runners.
        run([cmake, "--build", build, "--target", "stable-diffusion", "-j", "2"])
        framework = build / "FastWanNative.framework"
        (framework / "Headers").mkdir(parents=True, exist_ok=True)
        (framework / "Modules").mkdir(exist_ok=True)
        binary = framework / "FastWanNative"
        shutil.copyfile(build / "bin/libstable-diffusion.dylib", binary)
        run(["install_name_tool", "-id", "@rpath/FastWanNative.framework/FastWanNative", binary])
        symbols = subprocess.check_output(["nm", "-gU", binary], text=True)
        exports = {line.split()[-1] for line in symbols.splitlines() if line.strip()}
        for symbol in ["_fw_video_generate", "_fw_job_cancel", "_fw_video_prepare", "_fw_vace_probe_version", "_fw_vace_probe"]:
            if symbol not in exports:
                raise RuntimeError(f"Native video entry point missing: {symbol}")
        shutil.copyfile(ROOT / "Dependencies/FastWanNative/fastwan_engine.h", framework / "Headers/fastwan_engine.h")
        (framework / "Modules/module.modulemap").write_text('framework module FastWanNative {\n umbrella header "fastwan_engine.h"\n export *\n}\n')
        # The installer requires platform metadata even when linking succeeded.
        metadata = framework_metadata(sdk, sdk_version)
        (framework / "Info.plist").write_bytes(plistlib.dumps(metadata))
        validate_framework(framework, sdk)
        # Preserve upstream notices in every binary distribution.
        # iOS frameworks are flat. A top-level Resources directory makes CFBundle
        # look for Resources/Info.plist instead of our root Info.plist.
        notices = framework / "Licenses"; notices.mkdir(exist_ok=True)
        for name, file in [("sd-cpp-LICENSE", source / "LICENSE"), ("ggml-LICENSE", source / "ggml/LICENSE"),
                            ("FastVideo-LICENSE", ROOT / "Dependencies/FastWanKernels/LICENSE")]:
            if not file.exists():
                raise RuntimeError(f"Missing native dependency license: {file}")
            shutil.copyfile(file, notices / name)
        packages += ["-framework", str(framework)]
    temporary = work / "FastWanNative.xcframework"
    if temporary.exists():
        # Target is a fixed child of the signature-scoped native work folder.
        assert temporary.resolve().is_relative_to(work.resolve())
        shutil.rmtree(temporary)
    run(["xcodebuild", "-create-xcframework", *packages, "-output", temporary])
    validate_xcframework(temporary)
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    if OUTPUT.exists():
        assert OUTPUT.resolve().is_relative_to((ROOT / "Dependencies/OfflineVideoRuntime/Frameworks").resolve())
        shutil.rmtree(OUTPUT)
    shutil.copytree(temporary, OUTPUT)
    receipt.write_text(json.dumps({"signature": stamp, "sd_cpp": PIN, "ggml": GGML_PIN,
                                   "vace_probe": args.with_vace_probe}, indent=2) + "\n")
    print("Native FastWan framework prepared. No app/IPA was built or pushed.")


if __name__ == "__main__":
    main()
