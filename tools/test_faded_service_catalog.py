"""Offline export and integrity checks. No external accounts or private data."""
import hashlib
import json
from pathlib import Path
import tempfile
import unittest

import faded_service_catalog as catalog


class ServiceCatalogTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.service = {
            "slug": "canva", "name": "Canva", "category": "design", "version": "1.0.0",
            "apps": [{"server": {"transport": "http", "auth": [{"kind": "link", "secret": "DO_NOT_COPY"}],
                                 "url": "https://example.test/DO_NOT_COPY", "command": "DO_NOT_COPY"}}],
            "prompts": [{"text": "DO_NOT_COPY"}], "skills": ["DO_NOT_COPY"],
        }
        self.detail = self.root / "canva" / "1.0.0.json"
        self.detail.parent.mkdir()
        self.entry = {"slug": "canva", "version": "1.0.0"}
        self.index = {"schemaVersion": 1, "catalogVersion": "v1", "plugins": [self.entry]}

    def export(self, recalc=True):
        content = json.dumps(self.service).encode()
        self.detail.write_bytes(content)
        if recalc:
            self.entry["detailSha256"] = hashlib.sha256(content).hexdigest()
        (self.root / "catalog.json").write_text(json.dumps(self.index), encoding="utf-8")
        return list(catalog.entries(self.root, {"canva": "Grafik"}))

    def test_only_approved_display_metadata(self):
        self.assertEqual(self.export(), ["canva|Canva|design|http|link|Grafik"])
        self.index["plugins"].extend({"slug": s, "version": "1.0.0"}
                                     for s in catalog.QUARANTINED | catalog.PAUSED | {"new-id"})
        self.assertEqual(self.export(), ["canva|Canva|design|http|link|Grafik"])

    def test_invalid_checksum_cannot_be_bundled(self):
        self.entry["detailSha256"] = "0" * 64
        with self.assertRaisesRegex(ValueError, "Checksum"):
            self.export(recalc=False)

    def test_manifest_paths_and_duplicate_ids_rejected(self):
        self.entry["version"] = "../../canva/1.0.0"
        with self.assertRaises(ValueError):
            self.export()
        self.entry["version"] = "1.0.0"
        self.index["plugins"].append(self.entry)
        with self.assertRaises(ValueError):
            self.export()

    def test_injected_code_and_mismatched_metadata_rejected(self):
        self.service["name"] = 'Canva\\#(run())"""#'
        with self.assertRaises(ValueError):
            self.export()
        self.service["name"] = "Canva"
        self.service["slug"] = "dropbox"
        with self.assertRaises(ValueError):
            self.export()

    def test_checked_in_snapshot_is_deterministic(self):
        swift = catalog.SWIFT.read_text(encoding="utf-8")
        raw = swift.split(catalog.START)[1].split(catalog.END)[0]
        rows = [line.strip() for line in raw.splitlines()]
        self.assertEqual(catalog.render(swift, reversed(rows)), swift)
        translations = catalog.descriptions()
        self.assertEqual(sorted(r.split("|")[0] for r in rows), sorted(translations))
        self.assertFalse(translations.keys() & (catalog.PAUSED | catalog.QUARANTINED))
        for row in rows:
            slug, _, category, transport, _, label = row.split("|")
            self.assertEqual(translations[slug], label)
            self.assertIn(category, catalog.CATEGORIES)
            self.assertIn(transport, {"http", "stdio"})
            self.assertNotIn("://", row)


if __name__ == "__main__":
    unittest.main()
