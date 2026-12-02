"""Regression fixtures for the installation failure in build 116."""
import json
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch

from fastwan_framework_metadata import framework_metadata, validate_metadata, validate_framework, validate_xcframework
import prepare_fastwan_native


# The seven keys emitted by build 116: this linked but MIInstaller rejected it.
LEGACY_METADATA = dict(CFBundleExecutable="FastWanNative", CFBundleIdentifier="dk.fadedai.fastwan.native",
                       CFBundleName="FastWanNative", CFBundlePackageType="FMWK", CFBundleVersion="1",
                       CFBundleShortVersionString="1.0", MinimumOSVersion="18.0")


class FrameworkMetadataTests(unittest.TestCase):
    def test_build116_plist_is_rejected_for_both_platforms(self):
        for sdk in ("iphoneos", "iphonesimulator"):
            with self.subTest(sdk=sdk), self.assertRaisesRegex(ValueError, "Info.plist"):
                validate_metadata(LEGACY_METADATA, sdk)

    def test_plist_roundtrip_declares_the_actual_sdk_and_platform(self):
        for sdk, name in [("iphoneos", "iPhoneOS"), ("iphonesimulator", "iPhoneSimulator")]:
            with self.subTest(sdk=sdk):
                metadata = plistlib.loads(plistlib.dumps(framework_metadata(sdk, "26.2")))
                self.assertEqual(metadata["CFBundleSupportedPlatforms"], [name])
                self.assertEqual(metadata["DTPlatformName"], sdk)
                self.assertEqual(metadata["DTSDKName"], sdk + "26.2")
                self.assertEqual(metadata["CFBundleInfoDictionaryVersion"], "6.0")
                self.assertEqual(metadata["MinimumOSVersion"], "18.0")
                validate_metadata(metadata, sdk)

    def test_missing_platform_keys_are_rejected_independently(self):
        for key in ("CFBundleSupportedPlatforms", "DTPlatformName", "CFBundleInfoDictionaryVersion", "DTSDKName"):
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, key):
                metadata = framework_metadata("iphoneos", "26.2")
                del metadata[key]
                validate_metadata(metadata, "iphoneos")

    def test_wrong_platform_and_mismatched_sdk_are_rejected(self):
        with self.assertRaisesRegex(ValueError, "CFBundleSupportedPlatforms"):
            validate_metadata(framework_metadata("iphonesimulator", "26.2"), "iphoneos")
        metadata = framework_metadata("iphoneos", "26.2")
        metadata["DTSDKName"] = "iphonesimulator26.2"
        with self.assertRaisesRegex(ValueError, "DTSDKName"):
            validate_metadata(metadata, "iphoneos")
        for sdk, version in [("macosx", "26.2"), ("iphoneos", ""), ("iphoneos", "invalid")]:
            with self.subTest(sdk=sdk, version=version), self.assertRaises(ValueError):
                framework_metadata(sdk, version)

    def test_framework_requires_nonempty_executable(self):
        with tempfile.TemporaryDirectory() as directory:
            framework = Path(directory)
            (framework / "Info.plist").write_bytes(plistlib.dumps(framework_metadata("iphoneos", "26.2")))
            with self.assertRaisesRegex(ValueError, "executable"):
                validate_framework(framework, "iphoneos")
            (framework / "FastWanNative").write_bytes(b"")
            with self.assertRaisesRegex(ValueError, "executable"):
                validate_framework(framework, "iphoneos")
            (framework / "FastWanNative").write_bytes(b"binary fixture")
            validate_framework(framework, "iphoneos")

    def test_build117_layout_is_rejected_despite_complete_metadata(self):
        for directory in ("Resources", "resources", "Contents", "Versions", "Support Files"):
            with self.subTest(directory=directory), tempfile.TemporaryDirectory() as temporary:
                framework = Path(temporary)
                (framework / "Info.plist").write_bytes(plistlib.dumps(framework_metadata("iphoneos", "26.2")))
                (framework / "FastWanNative").write_bytes(b"binary fixture")
                reserved = framework / directory
                reserved.mkdir()
                license_file = reserved / "sd-cpp-LICENSE"
                license_file.write_text("License content is preserved")
                with self.assertRaisesRegex(ValueError, "flat iOS framework layout"):
                    validate_framework(framework, "iphoneos")
                reserved.rename(framework / "Licenses")
                validate_framework(framework, "iphoneos")
                self.assertEqual((framework / "Licenses/sd-cpp-LICENSE").read_text(), "License content is preserved")

    def xcframework(self, root):
        items = []
        for sdk, architecture, variant in [("iphoneos", "arm64", None), ("iphonesimulator", "x86_64", "simulator")]:
            source = root / sdk / "FastWanNative.framework"
            source.mkdir(parents=True)
            (source / "Info.plist").write_bytes(plistlib.dumps(framework_metadata(sdk, "26.2")))
            (source / "FastWanNative").write_bytes(b"binary fixture")
            item = dict(LibraryIdentifier=sdk, LibraryPath="FastWanNative.framework",
                        SupportedPlatform="ios", SupportedArchitectures=[architecture])
            if variant:
                item["SupportedPlatformVariant"] = variant
            items.append(item)
        (root / "Info.plist").write_bytes(plistlib.dumps(dict(AvailableLibraries=items)))

    def test_cached_framework_is_validated_even_when_signature_matches(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory) / "FastWanNative.xcframework"
            self.xcframework(root)
            validate_xcframework(root)
            (root.parent / "fastwan-native.json").write_text(json.dumps({"signature": "cached"}))
            (root / "iphonesimulator/FastWanNative.framework/Info.plist").write_bytes(plistlib.dumps(LEGACY_METADATA))
            with patch.object(prepare_fastwan_native, "OUTPUT", root), \
                    patch.object(prepare_fastwan_native, "signature", return_value="cached"), \
                    patch("sys.argv", ["prepare_fastwan_native.py"]), \
                    self.assertRaisesRegex(ValueError, "Info.plist"):
                prepare_fastwan_native.main()

    def test_xcframework_cannot_drop_simulator_or_escape_bundle(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory) / "FastWanNative.xcframework"
            self.xcframework(root)
            info = plistlib.loads((root / "Info.plist").read_bytes())
            info["AvailableLibraries"].pop()
            (root / "Info.plist").write_bytes(plistlib.dumps(info))
            with self.assertRaisesRegex(ValueError, "device and simulator"):
                validate_xcframework(root)
            info["AvailableLibraries"][0]["LibraryIdentifier"] = "../outside"
            (root / "Info.plist").write_bytes(plistlib.dumps(info))
            with self.assertRaisesRegex(ValueError, "Invalid native framework slice"):
                validate_xcframework(root)


if __name__ == "__main__":
    unittest.main()
