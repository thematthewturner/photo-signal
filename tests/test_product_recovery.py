from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch

from scripts.rehearse_products import INDEXER, LABEL, PRODUCTS, paused_launcher, rehearse


class ProductRecoveryTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        base = Path(work.name)
        self.installed, self.candidate, self.login = base / "old", base / "new", base / "login"
        for folder in (self.installed, self.candidate):
            for name in PRODUCTS:
                file = folder / name / "Contents/MacOS/PhotoSignal"
                file.parent.mkdir(parents=True)
                file.write_bytes(folder.name.encode())
        self.raw = plistlib.dumps(dict(Label=LABEL, RunAtLoad=True, KeepAlive=True,
                                        ProgramArguments=[str(self.installed / INDEXER), "--background"]))
        self.login.write_bytes(self.raw)

    @patch("scripts.rehearse_products.verify")
    def test_restore_with_and_without_login(self, verify):
        self.assertTrue(rehearse(self.installed, self.candidate, self.login))
        self.assertEqual(self.login.read_bytes(), self.raw)
        self.assertEqual(verify.call_count, 8)
        self.login.unlink()
        self.assertFalse(rehearse(self.installed, self.candidate, self.login))
        self.assertFalse(self.login.exists())

    def test_launcher_retargets_disabled_and_rejects_other_executable(self):
        config = plistlib.loads(paused_launcher(self.raw, self.installed, self.candidate))
        self.assertTrue(config["Disabled"])
        self.assertFalse(config["RunAtLoad"] or config["KeepAlive"])
        self.assertEqual(config["ProgramArguments"][0], str(self.candidate / INDEXER))
        with self.assertRaises(ValueError):
            paused_launcher(self.raw, self.candidate, self.installed)

    @patch("scripts.rehearse_products.verify", side_effect=ValueError("Invalid signature"))
    def test_failed_signature_preserves_sources(self, verify):
        with self.assertRaisesRegex(ValueError, "Invalid signature"):
            rehearse(self.installed, self.candidate, self.login)
        self.assertEqual((self.installed / INDEXER).read_bytes(), b"old")
        self.assertEqual((self.candidate / INDEXER).read_bytes(), b"new")
        self.assertEqual(self.login.read_bytes(), self.raw)

    @patch("scripts.rehearse_products.verify")
    def test_combined_restore_requires_inert_data(self, verify):
        import json

        def stage(data):
            self.assertEqual((data.parent.parent / "active/Applications" / INDEXER).read_bytes(), b"new")
            self.assertEqual((data.parent / "Applications" / INDEXER).read_bytes(), b"old")
            (data / "history").mkdir(parents=True)
            if marker:
                (data / "READ_ONLY_RECOVERY").touch()
            (data / "history/settings.json").write_text(json.dumps(dict(mode=mode, backfill=False)))

        for marker, mode in [(False, "paused"), (True, "watching")]:
            with self.assertRaisesRegex(ValueError, "marker|settings"):
                rehearse(self.installed, self.candidate, self.login, restore_data=stage)
            self.assertEqual((self.candidate / INDEXER).read_bytes(), b"new")
            self.assertEqual(self.login.read_bytes(), self.raw)
        marker, mode = True, "paused"
        self.assertTrue(rehearse(self.installed, self.candidate, self.login, restore_data=stage))
