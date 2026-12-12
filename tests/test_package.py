from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'scripts'))
from package_products import RESOURCES


class Distribution(unittest.TestCase):
    def test_only_source_and_contracts_are_bundled(self):
        names = set()
        for relative in RESOURCES:
            path = ROOT / relative
            self.assertTrue(path.is_file())
            self.assertFalse(path.is_symlink())
            self.assertNotIn(path.name, names)
            names.add(path.name)
            self.assertIn(path.suffix, {'.py', '.html', '.txt', '.json'})
            if path.suffix in {'.txt', '.json'}:
                self.assertEqual(path.parent, ROOT / 'contracts')
        self.assertIn('preview_payload.py', names)

    def test_no_source_copy_or_signing_retry(self):
        build = (ROOT / 'scripts/build-products.sh').read_text()
        self.assertIn('swift build --scratch-path', build)
        self.assertNotIn('Sources/*.swift', build)
        self.assertNotIn('for attempt', build)
