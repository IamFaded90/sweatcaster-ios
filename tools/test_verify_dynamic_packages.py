from pathlib import Path
import tempfile
import unittest

from verify_dynamic_packages import verify_dynamic_packages, verify_test_dynamic_links


class DynamicPackageEmbeddingTests(unittest.TestCase):
    def fixture(self, root, *, embedded=True, destination=10, dynamic=True):
        package = Path(root) / "Dependencies/Song"
        package.mkdir(parents=True)
        kind = "dynamic" if dynamic else "static"
        (package / "Package.swift").write_text(
            f'products: [.library(name: "Song", type: .{kind}, targets: ["Song"])]', encoding="utf-8")
        ids = [f"{number:024X}" for number in range(1, 7)]
        package_id, product_id, link_id, copy_id, link_phase, copy_phase = ids
        rows = {
            package_id: 'isa = XCLocalSwiftPackageReference; relativePath = Dependencies/Song;',
            product_id: f'isa = XCSwiftPackageProductDependency; package = {package_id}; productName = Song;',
            link_id: f'isa = PBXBuildFile; productRef = {product_id};',
            copy_id: f'isa = PBXBuildFile; productRef = {product_id};',
            link_phase: f'isa = PBXFrameworksBuildPhase; files = ({link_id});',
            copy_phase: f'isa = PBXCopyFilesBuildPhase; dstSubfolderSpec = {destination}; files = ({copy_id});',
        }
        phases = f"{link_phase}, {copy_phase}" if embedded else link_phase
        target = f'buildPhases = ({phases}); packageProductDependencies = ({product_id});'
        return rows, target

    def test_linking_without_embedding_catches_build101_failure(self):
        with tempfile.TemporaryDirectory() as root:
            rows, target = self.fixture(root, embedded=False)
            with self.assertRaisesRegex(AssertionError, "not embedded.*Song"):
                verify_dynamic_packages(root, rows, target)

    def test_framework_must_be_in_frameworks_not_extensions(self):
        with tempfile.TemporaryDirectory() as root:
            rows, target = self.fixture(root, destination=13)
            with self.assertRaisesRegex(AssertionError, "not embedded"):
                verify_dynamic_packages(root, rows, target)

    def test_embedded_dynamic_library_passes(self):
        with tempfile.TemporaryDirectory() as root:
            rows, target = self.fixture(root)
            self.assertEqual(verify_dynamic_packages(root, rows, target), ["Song"])

    def test_static_library_does_not_require_embedding(self):
        with tempfile.TemporaryDirectory() as root:
            rows, target = self.fixture(root, embedded=False, dynamic=False)
            self.assertEqual(verify_dynamic_packages(root, rows, target), [])

    def test_imported_dynamic_library_needs_its_own_test_link(self):
        with tempfile.TemporaryDirectory() as root:
            rows, target = self.fixture(root)
            source = Path(root) / "AudioTests.swift"
            source.write_text("import Song\n", encoding="utf-8")
            verify_test_dynamic_links(rows, target, [source], ["Song"])
            undeclared = target.replace(f"packageProductDependencies = ({2:024X});", "packageProductDependencies = ();")
            with self.assertRaisesRegex(AssertionError, "does not declare.*Song"):
                verify_test_dynamic_links(rows, undeclared, [source], ["Song"])
            rows[f"{5:024X}"] = "isa = PBXFrameworksBuildPhase; files = ();"
            with self.assertRaisesRegex(AssertionError, "does not link.*Song"):
                verify_test_dynamic_links(rows, target, [source], ["Song"])

    def test_host_only_dynamic_library_does_not_need_a_test_link(self):
        with tempfile.TemporaryDirectory() as root:
            rows, _ = self.fixture(root)
            source = Path(root) / "AppTests.swift"
            source.write_text("@testable import SweatCaster\n", encoding="utf-8")
            verify_test_dynamic_links(rows, "buildPhases = (); packageProductDependencies = ();", [source], ["Song"])


if __name__ == "__main__":
    unittest.main()
