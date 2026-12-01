import plistlib
from pathlib import Path
import tempfile
import unittest
from embed_fastwan_native import select


class NativeFrameworkTests(unittest.TestCase):
    def test_device_and_simulator_slices_cannot_be_confused(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            items = [
                dict(LibraryIdentifier="device", LibraryPath="FastWanNative.framework", SupportedPlatform="ios",
                     SupportedArchitectures=["arm64"]),
                dict(LibraryIdentifier="sim", LibraryPath="FastWanNative.framework", SupportedPlatform="ios",
                     SupportedArchitectures=["x86_64"], SupportedPlatformVariant="simulator")
            ]
            (root / "Info.plist").write_bytes(plistlib.dumps(dict(AvailableLibraries=items)))
            self.assertEqual(select(root, "iphoneos", "arm64"), root / "device/FastWanNative.framework")
            self.assertEqual(select(root, "iphonesimulator", "x86_64"), root / "sim/FastWanNative.framework")
            with self.assertRaises(ValueError):
                select(root, "iphoneos", "x86_64")
            items[0]["LibraryIdentifier"] = "../outside"
            (root / "Info.plist").write_bytes(plistlib.dumps(dict(AvailableLibraries=items)))
            with self.assertRaises(ValueError):
                select(root, "iphoneos", "arm64")


if __name__ == "__main__":
    unittest.main()
