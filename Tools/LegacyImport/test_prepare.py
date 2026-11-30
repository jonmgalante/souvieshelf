import hashlib
import tempfile
import unittest
from pathlib import Path

from prepare import load, prepare, write_json
from rehearse import source_audit
from synthetic import A, B, generate


class ArchivePreparationTests(unittest.TestCase):
    def test_referenced_images_require_the_same_owner_and_the_archived_digest(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            tables = root / "source"
            generate(tables)
            items = load(tables / "souvenirs.json")
            shared = "https://legacy.invalid/photo"
            items[0]["images"] = [shared, "altered"]
            items[3]["images"] = [shared]
            write_json(tables / "souvenirs.json", items)
            original = tables / "picture"
            original.write_bytes(b"archived bytes")
            sha = hashlib.sha256(original.read_bytes()).hexdigest()
            index = tables / "refs.json"
            write_json(index, {A: {shared: {"path": "picture", "sha256": sha},
                                    "altered": {"path": "picture", "sha256": "0" * 64}}})
            package = root / "package"
            prepare(tables / "souvenirs.json", tables / "trips.json", package, index)
            source, audit = source_audit(tables / "trips.json", tables / "souvenirs.json", package, index)
            self.assertEqual(source["souvenirs"][0]["images"][0]["sha256"], sha)
            self.assertIn("issue", source["souvenirs"][0]["images"][1])
            self.assertEqual(source["souvenirs"][3]["user_id"], B)
            self.assertIn("issue", source["souvenirs"][3]["images"][0])
            self.assertEqual(audit["unresolvedImageReferences"], 2)
            self.assertEqual((package / "originals" / sha).read_bytes(), original.read_bytes())

    def test_incomplete_table_does_not_turn_a_missing_column_into_null(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            tables = root / "source"
            generate(tables)
            rows = load(tables / "souvenirs.json")
            del rows[0]["images"]
            write_json(tables / "souvenirs.json", rows)
            with self.assertRaisesRegex(ValueError, "missing export columns"):
                prepare(tables / "souvenirs.json", tables / "trips.json", root / "package")
            self.assertFalse((root / "package/content.json").exists())


if __name__ == "__main__":
    unittest.main()
