from decimal import Decimal
import json
from pathlib import Path
import shutil
import tempfile
import unittest

from tycoon_engine.modules import PackageError, load_package

FIXTURES = Path(__file__).resolve().parent / "fixtures"


class ModulesTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / "package"
        shutil.copytree(FIXTURES / "trade", self.root)

    def change(self, **changes):
        path = self.root / "manifest.json"
        manifest = json.loads(path.read_text())
        manifest.update(changes)
        path.write_text(json.dumps(manifest), encoding="utf-8")

    def test_distinct_modules_same_loader(self):
        trade = load_package(FIXTURES / "trade")
        training = load_package(FIXTURES / "training")
        self.assertNotEqual(trade.module_id, training.module_id)
        self.assertNotEqual(trade.digest, training.digest)
        self.assertEqual(trade.configuration["economy"]["currency"], "CR")
        self.assertEqual(training.configuration["progression"]["attribute"], "focus")
        trade.require("economy")
        with self.assertRaises(PackageError):
            training.require("economy")

    def test_pin_and_immutable(self):
        first = load_package(self.root)
        self.assertEqual(first.digest, load_package(self.root, expected_digest=first.digest).digest)
        with self.assertRaises(TypeError):
            first.configuration["economy"]["currency"] = "different"
        (self.root / "economy.json").write_text('{"currency":"ALT"}', encoding="utf-8")
        with self.assertRaisesRegex(PackageError, "digest mismatch"):
            load_package(self.root, expected_digest=first.digest)

    def test_incompatible_engine(self):
        self.change(supported_engine_versions=["9.0.0"])
        with self.assertRaisesRegex(PackageError, "incompatible"):
            load_package(self.root)

    def test_missing_configuration(self):
        self.change(configuration={})
        with self.assertRaises(PackageError):
            load_package(self.root)

    def test_path_escape(self):
        self.change(initial_state="../outside.json")
        with self.assertRaises(PackageError):
            load_package(self.root)

    def test_missing_file(self):
        (self.root / "economy.json").unlink()
        with self.assertRaises(PackageError):
            load_package(self.root)

    def test_unknown_capability(self):
        self.change(enabled_capabilities=["universal_rpg"])
        with self.assertRaises(PackageError):
            load_package(self.root)

    def test_duplicate_keys(self):
        (self.root / "economy.json").write_text('{"currency":"CR","currency":"ALT"}')
        with self.assertRaisesRegex(PackageError, "duplicate"):
            load_package(self.root)

    def test_fractional_config_is_exact(self):
        (self.root / "economy.json").write_text('{"rate":0.1234567890123456789}')
        self.assertEqual(load_package(self.root).configuration["economy"]["rate"],
                         Decimal("0.1234567890123456789"))

    def test_symlink_reference_rejected(self):
        target = Path(self.temp.name) / "external.json"
        target.write_text("{}")
        (self.root / "link.json").symlink_to(target)
        self.change(initial_state="link.json")
        with self.assertRaises(PackageError):
            load_package(self.root)

    def test_extensions_not_implicitly_executed(self):
        self.change(extensions=["arbitrary.module"])
        with self.assertRaises(PackageError):
            load_package(self.root)


if __name__ == "__main__":
    unittest.main()
