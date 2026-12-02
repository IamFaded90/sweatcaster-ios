"""Install and load the native framework in a tiny simulator app before the full build."""
import argparse
import json
import os
from pathlib import Path
import platform
import plistlib
import shutil
import subprocess
import tempfile

from embed_fastwan_native import select
from fastwan_framework_metadata import validate_xcframework

ROOT = Path(__file__).resolve().parents[1]
IDENTIFIER = "dk.fadedai.native-install-probe"
MARKER = "FADEDAI_NATIVE_INSTALL_OK"
BOOT_TIMEOUT = 600
COMPILE_TIMEOUT = 300
SOURCE = r'''
#import <UIKit/UIKit.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
@interface NativeInstallProbe : UIResponder <UIApplicationDelegate>
@end
@implementation NativeInstallProbe
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    NSString *path = [[[NSBundle mainBundle] privateFrameworksPath] stringByAppendingPathComponent:@"FastWanNative.framework"];
    NSBundle *bundle = [NSBundle bundleWithPath:path];
    if (![bundle.bundleIdentifier isEqualToString:@"dk.fadedai.fastwan.native"]) {
        fprintf(stderr, "Native framework metadata is unreadable\n"); exit(2);
    }
    void *handle = dlopen(bundle.executablePath.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
    if (!handle) { fprintf(stderr, "Native framework load failed: %s\n", dlerror()); exit(3); }
    if (!dlsym(handle, "fw_video_generate") || !dlsym(handle, "fw_job_cancel")) {
        fprintf(stderr, "Native framework entry points are missing\n"); exit(4);
    }
    puts("FADEDAI_NATIVE_INSTALL_OK"); fflush(stdout);
    dispatch_async(dispatch_get_main_queue(), ^{ exit(0); });
    return YES;
}
@end
int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"NativeInstallProbe"); }
}
'''


def run(command, timeout=90, quiet=False):
    command = [str(value) for value in command]
    print("Running:", " ".join(command), flush=True)
    try:
        result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                text=True, timeout=timeout)
    except subprocess.TimeoutExpired as error:
        output = error.stdout or b""
        print(output.decode(errors="replace") if isinstance(output, bytes) else output, flush=True)
        raise
    if not quiet or result.returncode:
        print(result.stdout, flush=True)
    result.check_returncode()
    return result.stdout.strip()


def simulator():
    devices = json.loads(run(["xcrun", "simctl", "list", "devices", "available", "-j"], quiet=True))
    candidates = devices["devices"].get("com.apple.CoreSimulator.SimRuntime.iOS-26-2", [])
    device = next((item for item in candidates if item["name"] == "iPhone 17 Pro Max" and item.get("isAvailable")), None)
    if device is None:
        raise RuntimeError("iPhone 17 Pro Max with iOS 26.2 is missing from the runner")
    return device


def start_simulator(device):
    # Booted can still mean first-boot migration is running. bootstatus below is
    # the readiness barrier; do not restart a simulator that is already booting.
    if device.get("state") not in ("Booted", "Booting"):
        run(["xcrun", "simctl", "boot", device["udid"]])


def install_and_load(device, app):
    udid = device["udid"]
    start_simulator(device)
    try:
        run(["xcrun", "simctl", "bootstatus", udid, "-b"], timeout=BOOT_TIMEOUT)
    except subprocess.TimeoutExpired as error:
        raise RuntimeError(
            "Simulator startup did not finish within 10 minutes; native installation has not run."
        ) from error
    try:
        run(["xcrun", "simctl", "install", udid, app])
        output = run(["xcrun", "simctl", "launch", "--console", "--terminate-running-process", udid, IDENTIFIER], timeout=60)
        if MARKER not in output:
            raise RuntimeError("Native framework probe did not confirm successful loading")
    finally:
        # Only the probe's bundle is removed, never FadedAI or another app.
        try:
            subprocess.run(["xcrun", "simctl", "uninstall", udid, IDENTIFIER],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)
        except subprocess.TimeoutExpired:
            print("Warning: Timed out uninstalling the temporary native install probe.", flush=True)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--boot-only", action="store_true", help="Start first-boot migration while native dependencies compile")
    args = parser.parse_args(argv)
    if platform.system() != "Darwin":
        raise SystemExit("The installation probe requires Apple's SDK and simulator.")
    device = simulator()
    if args.boot_only:
        start_simulator(device)
        print("Simulator startup requested; readiness will be checked before native installation.", flush=True)
        return
    native = ROOT / "Dependencies/OfflineVideoRuntime/Frameworks/FastWanNative.xcframework"
    validate_xcframework(native)
    architecture = platform.machine()
    source = select(native, "iphonesimulator", architecture)
    with tempfile.TemporaryDirectory(prefix="FadedAI-NativeInstall-", dir=os.environ.get("RUNNER_TEMP")) as temporary:
        work = Path(temporary)
        # Foundation's real bundle lookup detects a misplaced Resources folder
        # even though directly decoding root/Info.plist succeeds.
        checker = work / "BundleChecks"
        run(["swiftc", ROOT / "tools/fastwan_bundle_checks.swift", "-o", checker], timeout=COMPILE_TIMEOUT)
        run([checker, *sorted(native.glob("*/*.framework"))])
        app = work / "NativeInstallProbe.app"
        embedded = app / "Frameworks/FastWanNative.framework"
        shutil.copytree(source, embedded)
        (app / "Info.plist").write_bytes(plistlib.dumps(dict(
            CFBundleExecutable="NativeInstallProbe", CFBundleIdentifier=IDENTIFIER,
            CFBundleName="NativeInstallProbe", CFBundlePackageType="APPL",
            CFBundleVersion="1", CFBundleShortVersionString="1.0", CFBundleInfoDictionaryVersion="6.0",
            CFBundleSupportedPlatforms=["iPhoneSimulator"], DTPlatformName="iphonesimulator",
            MinimumOSVersion="18.0", UIDeviceFamily=[1, 2], LSRequiresIPhoneOS=True, UILaunchScreen={},
        ), fmt=plistlib.FMT_BINARY))
        code = work / "main.m"
        code.write_text(SOURCE, encoding="utf-8")
        sdk = run(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], quiet=True)
        run(["xcrun", "--sdk", "iphonesimulator", "clang", "-target", f"{architecture}-apple-ios18.0-simulator",
             "-isysroot", sdk, "-fobjc-arc", "-framework", "UIKit", "-framework", "Foundation",
             code, "-Wl,-rpath,@executable_path/Frameworks", "-o", app / "NativeInstallProbe"],
            timeout=COMPILE_TIMEOUT)
        run(["codesign", "--force", "--sign", "-", embedded])
        run(["codesign", "--force", "--sign", "-", app])
        install_and_load(device, app)
    print("Native framework installed and loaded successfully; full app compilation may proceed.")


if __name__ == "__main__":
    main()
