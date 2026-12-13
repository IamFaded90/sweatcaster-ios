"""The pinned dependency fixes must survive clean checkouts and repeat installs."""
from pathlib import Path
import tempfile
import unittest
import subprocess
from unittest.mock import patch
from prepare_arcade import git

from prepare_arcade import patch_compatibility, replace_pinned


class ArcadeCompatibilityTests(unittest.TestCase):
    @patch("prepare_arcade.time.sleep")
    @patch("prepare_arcade.subprocess.run")
    def test_dns_retry(self, run, sleep):
        dns = subprocess.CompletedProcess([], 128, stderr=b"Could not resolve host: github.com")
        run.side_effect = [dns, subprocess.CompletedProcess([], 0, stderr=b"")]
        git("fetch", "origin", "pinned")
        sleep.assert_called_once_with(5)
        self.assertEqual(run.call_args_list[0], run.call_args_list[1])
        run.side_effect = [dns] * 4
        with self.assertRaises(subprocess.CalledProcessError):
            git("fetch")
        self.assertEqual(run.call_count, 6)
        run.side_effect = [subprocess.CompletedProcess([], 128, stderr=b"invalid revision")]
        with self.assertRaises(subprocess.CalledProcessError):
            git("checkout")
        self.assertEqual(run.call_count, 7)

    def test_clean_checkout_and_repeat_are_identical(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            skin = root / "Cores/DeltaCore/DeltaCore/Model/ControllerSkin.swift"
            project = root / "Cores/MelonDSDeltaCore/MelonDSDeltaCore.xcodeproj/project.pbxproj"
            zip_project = root / "Cores/DeltaCore/External/ZIPFoundation/ZIPFoundation.xcodeproj/project.pbxproj"
            delta_project = root / "Cores/DeltaCore/DeltaCore.xcodeproj/project.pbxproj"
            skin.parent.mkdir(parents=True)
            project.parent.mkdir(parents=True)
            zip_project.parent.mkdir(parents=True)
            delta_project.parent.mkdir(parents=True)
            skin.write_text("import ZIPFoundation\nlet archive = try Archive(url: fileURL, accessMode: .read)\n")
            project.write_text('\t\t\t\tPRODUCT_NAME = MelonDS;\n' * 2)
            zip_project.write_text(('PRODUCT_MODULE_NAME = "$(TARGET_NAME:c99extidentifier)";\n'
                                    'PRODUCT_NAME = "$(TARGET_NAME:c99extidentifier)";\n'
                                    'SWIFT_VERSION = 4.0;\n') * 2 + 'path = ZIPFoundation.framework;\n')
            delta_project.write_text('path = ZIPFoundation.framework;\n')
            patch_compatibility(root)
            files = [skin, project, zip_project, delta_project]
            first = [file.read_bytes() for file in files]
            patch_compatibility(root)
            self.assertEqual(first, [file.read_bytes() for file in files])
            self.assertIn("pathEncoding: nil", skin.read_text())
            self.assertIn("import ArcadeZIPFoundation", skin.read_text())
            self.assertEqual(zip_project.read_text().count('PRODUCT_MODULE_NAME = ArcadeZIPFoundation;'), 2)
            self.assertEqual(zip_project.read_text().count('PRODUCT_NAME = ArcadeZIPFoundation;'), 2)
            self.assertEqual(zip_project.read_text().count('SWIFT_VERSION = 5.0;'), 2)
            self.assertNotIn('SWIFT_VERSION = 4.0;', zip_project.read_text())
            self.assertIn('path = ArcadeZIPFoundation.framework;', delta_project.read_text())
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
