"""Offline CLI routing checks; never read credentials or call Blizzard."""
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "app"))
import app


class InstallerCliTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.output = StringIO()
        self.errors = StringIO()
        patches = {
            "APP_DIR": patch.object(app, "APP_DIR", self.root / "app with spaces"),
            "DEFAULT_ADDONS_ROOT": patch.object(app, "DEFAULT_ADDONS_ROOT", self.root / "standard" / "_forever_" / "Interface" / "AddOns"),
            "load_addon_destination": patch.object(app, "load_addon_destination", return_value=None),
            "load_credentials": patch.object(app, "load_credentials", side_effect=AssertionError("No credentials during addon installation")),
            "ApiClient": patch.object(app, "ApiClient", side_effect=AssertionError("No API during addon installation")),
            "install_addon": patch.object(app, "install_addon"),
        }
        self.mocks = {}
        for name, context in patches.items():
            self.mocks[name] = context.start()
            self.addCleanup(context.stop)

    def invoke(self, arguments):
        with redirect_stdout(self.output), redirect_stderr(self.errors):
            result = app.main(arguments)
        self.mocks["load_credentials"].assert_not_called()
        self.mocks["ApiClient"].assert_not_called()
        return result

    def test_explicit_folder_preserves_spaces_and_skips_saved_config(self):
        target = self.root / "other game with spaces" / "_forever_" / "Interface" / "AddOns"
        self.assertEqual(self.invoke(["--install-addon", str(target)]), 0)
        self.mocks["install_addon"].assert_called_once_with(target, app.APP_DIR / "data")
        self.mocks["load_addon_destination"].assert_not_called()

    def test_bare_option_reuses_saved_installers_game_location(self):
        target = self.root / "custom WoW" / "_forever_" / "Interface" / "AddOns"
        self.mocks["load_addon_destination"].return_value = target / "ForeverAH"
        self.assertEqual(self.invoke(["--install-addon"]), 0)
        self.mocks["install_addon"].assert_called_once_with(target, app.APP_DIR / "data")

    def test_saved_location_wins_even_when_standard_install_exists(self):
        app.DEFAULT_ADDONS_ROOT.mkdir(parents=True)
        target = self.root / "selected" / "_forever_" / "Interface" / "AddOns"
        self.mocks["load_addon_destination"].return_value = target / "ForeverAH"
        self.assertEqual(self.invoke(["--install-addon"]), 0)
        self.assertEqual(self.mocks["install_addon"].call_args.args[0], target)

    def test_missing_saved_location_uses_existing_standard_install(self):
        app.DEFAULT_ADDONS_ROOT.mkdir(parents=True)
        self.assertEqual(self.invoke(["--install-addon"]), 0)
        self.mocks["install_addon"].assert_called_once_with(app.DEFAULT_ADDONS_ROOT, app.APP_DIR / "data")

    def test_no_location_gives_instructions_without_guessing_an_install(self):
        self.assertEqual(self.invoke(["--install-addon"]), 1)
        self.mocks["install_addon"].assert_not_called()
        self.assertIn("No saved WoW folder", self.errors.getvalue())
        self.assertIn("install-addon.cmd", self.errors.getvalue())

    def test_invalid_saved_config_does_not_fall_back_to_another_install(self):
        app.DEFAULT_ADDONS_ROOT.mkdir(parents=True)
        self.mocks["load_addon_destination"].side_effect = app.MonitorError("Invalid addon.json")
        self.assertEqual(self.invoke(["--install-addon"]), 1)
        self.mocks["install_addon"].assert_not_called()

    def test_custom_data_dir_is_forwarded_after_bare_install_option(self):
        app.DEFAULT_ADDONS_ROOT.mkdir(parents=True)
        data = self.root / "custom data"
        self.assertEqual(self.invoke(["--install-addon", "--data-dir", str(data)]), 0)
        self.mocks["install_addon"].assert_called_once_with(app.DEFAULT_ADDONS_ROOT, data)

    def test_explicit_folder_can_replace_invalid_saved_config(self):
        self.mocks["load_addon_destination"].side_effect = app.MonitorError("Invalid addon.json")
        target = self.root / "replacement" / "_forever_" / "Interface" / "AddOns"
        self.assertEqual(self.invoke(["--install-addon", str(target)]), 0)
        self.mocks["install_addon"].assert_called_once_with(target, app.APP_DIR / "data")
        self.mocks["load_addon_destination"].assert_not_called()


if __name__ == "__main__":
    unittest.main(verbosity=2)
