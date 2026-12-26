"""Dependency fixtures for the IPA validator; no SDK or signing account needed."""
from contextlib import redirect_stdout
import io
import plistlib
import struct
import unittest
from unittest.mock import patch
import zipfile

import verify_ipa
from fastwan_framework_metadata import framework_metadata
from test_fastwan_framework_metadata import LEGACY_METADATA


def macho(rpaths=(), dependencies=()):
    commands = [struct.pack("<6I", 0x32, 24, 2, 0x120000, 0x120000, 0)]
    for command, offset, values in [(0x8000001C, 12, rpaths), (0xC, 24, dependencies)]:
        for value in values:
            name = value.encode() + b"\0"
            size = (offset + len(name) + 7) // 8 * 8
            body = struct.pack("<3I", command, size, offset) + bytes(offset - 12) + name
            commands.append(body.ljust(size, b"\0"))
    return struct.pack("<8I", 0xFEEDFACF, 0x0100000C, 0, 2, len(commands), sum(map(len, commands)), 0, 0) + b"".join(commands)


def fixture(dependency, rpaths=("/usr/lib/swift",), minimum_os="18.0", native_info=None, native_notices="Licenses"):
    buffer = io.BytesIO()
    root = verify_ipa.ROOT
    with zipfile.ZipFile(buffer, "w") as archive:
        archive.writestr(root + "Info.plist", plistlib.dumps({
            "CFBundleIdentifier": "dk.example.app", "CFBundleVersion": "103",
            "CFBundleExecutable": "FadedAI", "MinimumOSVersion": minimum_os,
        }))
        archive.writestr(root + "FadedAI", macho(["@executable_path/Frameworks"], ["@rpath/Test.framework/Test"]))
        archive.writestr(root + "Frameworks/Test.framework/Test", macho(rpaths, [dependency]))
        if native_info is not None:
            native = root + "Frameworks/FastWanNative.framework/"
            archive.writestr(native + "Info.plist", plistlib.dumps(native_info))
            archive.writestr(native + "FastWanNative", macho())
            archive.writestr(native + native_notices + "/sd-cpp-LICENSE", b"Upstream license")
        for product, point in [("FadedAIWidgets", "com.apple.widgetkit-extension"),
                               ("FadedAIShare", "com.apple.share-services"),
                               ("FadedAIBroadcast", "com.apple.broadcast-services-upload")]:
            folder = root + f"PlugIns/{product}.appex/"
            archive.writestr(folder + "Info.plist", plistlib.dumps({
                "CFBundleIdentifier": "dk.example.app." + product, "CFBundleVersion": "103",
                "CFBundleExecutable": product, "NSExtension": {"NSExtensionPointIdentifier": point},
            }))
            archive.writestr(folder + product, macho())
    buffer.seek(0)
    return buffer


class MuseResourceTests(unittest.TestCase):
    def test_artwork_must_exist_in_the_exact_subfolder(self):
        for missing in ("muse-dark.png", "muse-tools.png", "youngYN/portraet.webp"):
            for wrong_path in (True, False):
                with self.subTest(asset=missing, wrong_path=wrong_path), zipfile.ZipFile(io.BytesIO(), "w") as archive:
                    for asset in (*verify_ipa.MUSE_SHEETS, *verify_ipa.MUSE_PORTRAITS):
                        if asset == missing and wrong_path:
                            archive.writestr(verify_ipa.ROOT + asset, b"fixture")
                        else:
                            archive.writestr(verify_ipa.ROOT + "Mascots/" + asset, b"" if asset == missing else b"fixture")
                    with self.assertRaisesRegex(ValueError, "Muse resource"):
                        verify_ipa.verify_muse_resources(archive, set(archive.namelist()))


class VillageResourceTests(unittest.TestCase):
    def test_map_is_required_even_when_the_rest_of_the_bundle_exists(self):
        path = verify_ipa.ROOT + "Village/layout/village.tmj"
        for contents in (None, b"", b'{"layers":[]}'):
            with self.subTest(contents=contents), zipfile.ZipFile(io.BytesIO(), "w") as archive:
                if contents is not None:
                    archive.writestr(path, contents)
                for asset in (*verify_ipa.MUSE_SHEETS, *verify_ipa.MUSE_PORTRAITS):
                    archive.writestr(verify_ipa.ROOT + "Mascots/" + asset, b"fixture")
                for other in verify_ipa.VILLAGE_REQUIRED:
                    name = verify_ipa.ROOT + "Village/" + other
                    if name != path:
                        archive.writestr(name, b"fixture")
                archive.writestr(verify_ipa.ROOT + "CastBrowserFeature.bundle/AdBlockingRules.json",
                                 b'[{"action":{},"trigger":{}}]')
                with patch.object(verify_ipa, "VILLAGE_FOLDERS", ()):
                    if contents:
                        verify_ipa.verify_resources(archive, set(archive.namelist()))
                    else:
                        with self.assertRaisesRegex(ValueError, "layout/village.tmj"):
                            verify_ipa.verify_resources(archive, set(archive.namelist()))


class VerifyIPADependencyTests(unittest.TestCase):
    def verify(self, **kwargs):
        with zipfile.ZipFile(fixture(**kwargs)) as archive, patch.object(verify_ipa, "verify_resources"), redirect_stdout(io.StringIO()):
            verify_ipa.verify(archive)

    def test_system_swift_runtime_rpaths_are_valid_for_ios18(self):
        for library in ["libswiftCore.dylib", "libswift_Concurrency.dylib"]:
            with self.subTest(library=library):
                self.verify(dependency="@rpath/" + library)

    def test_missing_app_framework_is_still_rejected(self):
        for framework in ["OfflineSongRuntime", "whisper"]:
            with self.subTest(framework=framework), self.assertRaisesRegex(ValueError, "cannot load"):
                self.verify(dependency=f"@rpath/{framework}.framework/{framework}")

    def test_unknown_swift_library_cannot_masquerade_as_system_runtime(self):
        with self.assertRaisesRegex(ValueError, "cannot load"):
            self.verify(dependency="@rpath/libswiftNotShipped.dylib")

    def test_system_library_must_have_a_matching_rpath(self):
        with self.assertRaisesRegex(ValueError, "cannot load"):
            self.verify(dependency="@rpath/libswiftCore.dylib", rpaths=["/tmp"])

    def test_os_must_actually_provide_the_requested_runtime(self):
        for library, minimum in [("libswiftCore.dylib", "12.1"), ("libswift_Concurrency.dylib", "14.0")]:
            with self.subTest(library=library), self.assertRaisesRegex(ValueError, "cannot load"):
                self.verify(dependency="@rpath/" + library, minimum_os=minimum)

    def test_missing_or_invalid_minimum_os_does_not_bypass_validation(self):
        for minimum in ["", "unknown"]:
            with self.subTest(minimum=minimum), self.assertRaisesRegex(ValueError, "cannot load"):
                self.verify(dependency="@rpath/libswiftCore.dylib", minimum_os=minimum)

    def test_installable_native_framework_plist_is_required_in_final_ipa(self):
        self.verify(dependency="@rpath/libswiftCore.dylib", native_info=framework_metadata("iphoneos", "26.2"))
        for metadata in [LEGACY_METADATA, framework_metadata("iphonesimulator", "26.2")]:
            with self.subTest(metadata=metadata), self.assertRaisesRegex(ValueError, "FastWanNative Info.plist"):
                self.verify(dependency="@rpath/libswiftCore.dylib", native_info=metadata)

    def test_final_ipa_rejects_build117_reserved_resources_folder(self):
        with self.assertRaisesRegex(ValueError, "flat iOS framework layout"):
            self.verify(dependency="@rpath/libswiftCore.dylib", native_info=framework_metadata("iphoneos", "26.2"),
                        native_notices="Resources")


if __name__ == "__main__":
    unittest.main()
