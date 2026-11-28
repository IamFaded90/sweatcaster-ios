"""The pinned dependency fixes must survive clean checkouts and repeat installs."""
from pathlib import Path
import tempfile
import unittest

from prepare_arcade import patch_compatibility, replace_pinned


class ArcadeCompatibilityTests(unittest.TestCase):
    def test_clean_checkout_and_repeat_are_identical(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            skin = root / "Cores/DeltaCore/DeltaCore/Model/ControllerSkin.swift"
            project = root / "Cores/MelonDSDeltaCore/MelonDSDeltaCore.xcodeproj/project.pbxproj"
            skin.parent.mkdir(parents=True)
            project.parent.mkdir(parents=True)
            skin.write_text("let archive = try Archive(url: fileURL, accessMode: .read)\n")
            project.write_text('\t\t\t\tPRODUCT_NAME = MelonDS;\n' * 2)
            patch_compatibility(root)
            first = (skin.read_bytes(), project.read_bytes())
            patch_compatibility(root)
            self.assertEqual(first, (skin.read_bytes(), project.read_bytes()))
            self.assertIn("pathEncoding: nil", skin.read_text())
            self.assertEqual(project.read_text().count("[sdk=iphonesimulator*][arch=x86_64]"), 2)
            self.assertNotIn("[sdk=iphoneos", project.read_text())

    def test_changed_upstream_fails_without_writing(self):
        with tempfile.TemporaryDirectory() as directory:
            file = Path(directory) / "source"
            file.write_text("changed upstream")
            with self.assertRaises(RuntimeError):
                replace_pinned(file, "old", "new")
            self.assertEqual(file.read_text(), "changed upstream")

    def test_partial_patch_requires_review(self):
        with tempfile.TemporaryDirectory() as directory:
            file = Path(directory) / "source"
            file.write_text("new\nold\n")
            with self.assertRaises(RuntimeError):
                replace_pinned(file, "old", "new", count=2)


if __name__ == "__main__":
    unittest.main()
