"""Offline build safeguards; never use real credentials or download archives."""
import contextlib
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

import stage_payload as packaging


class StagingTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="forever-ah-stage-test-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        (self.root / "app").mkdir()
        (self.root / "installer").mkdir()
        (self.root / "LICENSE").write_text("Fixture MIT license", encoding="utf-8")
        for relative in packaging.APP_FILES + packaging.ADDON_FILES:
            path = self.root / "app" / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("Fixture: " + relative, encoding="utf-8")
        self.archive = self.root / "runtime.zip"
        with zipfile.ZipFile(self.archive, "w") as archive:
            for name in packaging.RUNTIME_FILES:
                archive.writestr(name, "Official runtime fixture: " + name)
        self.settings = {"app_version": "0.3.0", "python": {
            "version": "3.15.3", "archive": "runtime.zip",
            "url": "https://example.invalid/runtime.zip",
            "sha256": packaging.sha256(self.archive.read_bytes()),
            "stdlib_zip": "python315.zip", "path_file": "python315._pth"}}
        (self.root / "installer" / "build-config.json").write_text(json.dumps(self.settings), encoding="utf-8")
        self.patch_root = patch.object(packaging, "ROOT", self.root)
        self.patch_root.start()
        self.addCleanup(self.patch_root.stop)
        self.payload = self.root / ".build" / "payload"

    def stage(self):
        with contextlib.redirect_stdout(io.StringIO()):
            return packaging.stage(self.archive)

    def test_only_allowlisted_sources_and_empty_prices_are_packaged(self):
        private_files = ("config.json", "addon.json", "data/latest.json", "data/monitor.log",
                         "__pycache__/cached.pyc", "addon/ForeverAH/Data.lua")
        for relative in private_files:
            path = self.root / "app" / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("private test sentinel", encoding="utf-8")
        manifest = self.stage()
        packaged = {item["path"] for item in manifest["files"]}
        for relative in private_files[:-1]:
            self.assertNotIn(relative, packaged)
            self.assertFalse((self.payload / relative).exists())
        self.assertEqual((self.payload / "addon/ForeverAH/Data.lua").read_bytes(), packaging.EMPTY_DATA)
        self.assertEqual((self.payload / "LICENSE.txt").read_text(), "Fixture MIT license")
        self.assertEqual((self.payload / "runtime/python315._pth").read_text().splitlines()[:3],
                         ["python315.zip", ".", ".."])
        for item in manifest["files"]:
            self.assertEqual(packaging.sha256((self.payload / item["path"]).read_bytes()), item["sha256"])

    def test_bad_archive_is_rejected_before_staging(self):
        self.archive.write_bytes(b"not the pinned archive")
        with self.assertRaisesRegex(ValueError, "checksum"):
            self.stage()
        self.assertFalse(self.payload.exists())

    def test_unexpected_old_payload_file_is_preserved_and_refused(self):
        self.stage()
        extra = self.payload / "config.json"
        extra.write_text("do not package or delete this fixture", encoding="utf-8")
        original_app = (self.payload / "app.py").read_bytes()
        (self.root / "app/app.py").write_text("new fixture code", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "Unexpected existing payload file"):
            self.stage()
        self.assertEqual(extra.read_text(), "do not package or delete this fixture")
        self.assertEqual((self.payload / "app.py").read_bytes(), original_app)

    def test_identical_restage_keeps_file_timestamp(self):
        self.stage()
        path = self.payload / "app.py"
        os.utime(path, ns=(1000000000, 1000000000))
        before = path.stat().st_mtime_ns
        self.stage()
        self.assertEqual(path.stat().st_mtime_ns, before)

    def test_path_traversal_is_refused(self):
        with self.assertRaises(ValueError):
            packaging.checked_child(self.root, "../elsewhere")
        with self.assertRaises(ValueError):
            packaging.checked_child(self.root, self.root / "absolute")

    def test_bad_download_never_becomes_a_cached_archive(self):
        response = io.BytesIO(b"invalid download")
        with patch.object(packaging.urllib.request, "urlopen", return_value=response):
            with self.assertRaisesRegex(ValueError, "checksum"):
                packaging.verified_archive(self.settings["python"])
        self.assertFalse((self.root / ".build/cache/runtime.zip").exists())


if __name__ == "__main__":
    unittest.main()
