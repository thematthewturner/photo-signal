from contextlib import redirect_stdout
import importlib.util
import io
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("pair", Path(__file__).resolve().parents[1] / "scripts/install-products.py")
installer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(installer)


class InstallPairTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.apps = Path(work.name) / "Applications"
        self.source = Path(work.name) / "products"
        for root, version in [(self.apps, "old"), (self.source, "new")]:
            for name, identifier in installer.PRODUCTS.items():
                bundle = root / name
                (bundle / "Contents").mkdir(parents=True)
                (bundle / "version").write_text(version)
                (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(
                    CFBundleIdentifier=identifier, CFBundleExecutable="PhotoSignal")))
        self.mock = patch.object(installer.subprocess, "run").start()
        self.addCleanup(patch.stopall)

    def versions(self, root):
        return [(root / name / "version").read_text() for name in installer.PRODUCTS]

    def test_install_preserves_past_generations(self):
        with redirect_stdout(io.StringIO()):
            first = installer.install_pair(self.apps, self.source)
            second = installer.install_pair(self.apps, self.source)
        self.assertEqual(self.versions(self.apps), ["new", "new"])
        self.assertEqual(self.versions(first), ["old", "old"])
        self.assertEqual(self.versions(second), ["new", "new"])

    def test_reject_second_bundle_before_publication(self):
        def check(args, **kwargs):
            if args[0] == "codesign" and args[-1].endswith("Indexer.app"):
                self.assertEqual(self.versions(self.apps), ["old", "old"])
                raise ValueError("signature")
        self.mock.side_effect = check
        with self.assertRaisesRegex(ValueError, "signature"):
            installer.install_pair(self.apps, self.source)
        self.assertEqual(self.versions(self.apps), ["old", "old"])

    def test_recover_after_final_verification_failure(self):
        def check(args, **kwargs):
            if args[0] == "codesign" and Path(args[-1]).parent == self.apps:
                raise ValueError("verification")
        self.mock.side_effect = check
        with self.assertRaisesRegex(ValueError, "verification"):
            installer.install_pair(self.apps, self.source)
        self.assertEqual(self.versions(self.apps), ["old", "old"])

    def test_interrupted_replacement_at_each_rename(self):
        for step in range(5):
            work = self.apps / ".PhotoSignal-install"
            staged, original = work / "staged", work / "original"
            installer.shutil.copytree(self.source, staged)
            original.mkdir()
            (work / "switching").touch()
            operations = []
            for name in installer.PRODUCTS:
                operations.extend([(self.apps / name, original / name), (staged / name, self.apps / name)])
            for before, after in operations[:step]:
                before.rename(after)
            with self.assertRaisesRegex(SystemExit, "interrupted"):
                installer.install_pair(self.apps, self.source)
            self.assertEqual(self.versions(self.apps), ["old", "old"])
