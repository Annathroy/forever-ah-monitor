"""Offline integration tests for installation and monitor-to-addon export."""
from copy import deepcopy
from contextlib import redirect_stdout
from datetime import datetime, timedelta, timezone
from io import StringIO
import json
import logging
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "app"))
import app


def snapshot():
    feeds = {
        "auctions": {"auctions": [{"id": 1, "item": {"id": 100}, "quantity": 2, "buyout": 101}],
                     "last_modified": "Wed, 09 Dec 2026 10:00:00 GMT", "etag": None},
        "commodities": {"auctions": [{"id": 2, "item": {"id": 200}, "quantity": 50, "unit_price": 12}],
                        "last_modified": "Wed, 09 Dec 2026 10:00:00 GMT", "etag": None},
    }
    return {"schema": 1, "target": app.TARGET, "feeds": feeds,
            "checked_at": "2026-12-09T10:01:00+00:00", "fingerprint": app.fingerprint(feeds)}


class Client:
    retry_after = 0

    def __init__(self):
        self.feeds = snapshot()["feeds"]

    def fetch_feed(self, name, cached=None):
        return deepcopy(self.feeds[name])


class IntegrationTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        # Windows runners may expose TEMP through an 8.3 alias (RUNNER~1).
        # Compare canonical paths, just as the real installer persists them.
        self.root = Path(self.temporary.name).resolve()
        self.app_dir = self.root / "app with spaces"
        self.data_dir = self.app_dir / "data"
        self.data_dir.mkdir(parents=True)
        self.source = self.app_dir / "addon" / "ForeverAH"
        self.source.mkdir(parents=True)
        for name, value in {"ForeverAH.toc": "## Interface: 16001\nData.lua\nTooltip.lua\n",
                            "Data.lua": "local _, ns = ...; ns.data = {prices={}}\n",
                            "Tooltip.lua": "-- test code\n"}.items():
            (self.source / name).write_text(value, encoding="utf-8")
        self.addons_root = self.root / "game with spaces" / "_forever_" / "Interface" / "AddOns"
        self.addons_root.mkdir(parents=True)
        self.destination = self.addons_root / "ForeverAH"
        self.app_patch = patch.object(app, "APP_DIR", self.app_dir)
        self.app_patch.start()
        self.addCleanup(self.app_patch.stop)
        self.logger = logging.getLogger("addon-integration-tests")
        self.logger.handlers = [logging.NullHandler()]

    def install(self):
        with redirect_stdout(StringIO()):
            app.install_addon(self.addons_root, self.data_dir)

    def test_install_existing_snapshot_exports_data_and_persists_destination(self):
        app.atomic_json(self.data_dir / "latest.json", snapshot())
        self.install()
        self.assertEqual(app.load_addon_destination(), self.destination)
        self.assertTrue((self.destination / "Tooltip.lua").exists())
        lua = (self.destination / "Data.lua").read_text(encoding="utf-8")
        self.assertIn("[100]", lua)
        self.assertIn("[200]", lua)
        self.assertNotIn("client_secret", lua)

    def test_reinstall_without_snapshot_preserves_existing_prices(self):
        self.install()
        (self.destination / "Data.lua").write_text("-- good prices", encoding="utf-8")
        self.install()
        self.assertEqual((self.destination / "Data.lua").read_text(), "-- good prices")

    def test_refuses_unrelated_addon_and_wrong_game(self):
        self.destination.mkdir()
        (self.destination / "custom.txt").write_text("mine")
        with self.assertRaises(app.MonitorError):
            self.install()
        self.assertEqual((self.destination / "custom.txt").read_text(), "mine")
        wrong = self.root / "_retail_" / "Interface" / "AddOns"
        wrong.mkdir(parents=True)
        with self.assertRaises(app.MonitorError):
            app.install_addon(wrong, self.data_dir)
        self.assertFalse((wrong / "ForeverAH").exists())

    def test_monitor_exports_only_after_success_and_uses_same_saved_snapshot(self):
        self.install()
        monitor = app.Monitor(Client(), self.data_dir, self.logger, self.destination)
        result = monitor.check_once(schedule=False)
        self.assertEqual(result["result"], "BASELINE")
        self.assertEqual(result["addon"]["items"], 2)
        self.assertEqual(result["interval_seconds"], 60)
        self.assertIsNotNone(app.load_snapshot(self.data_dir / "latest.json"))

    def test_unchanged_probe_preserves_export_bytes_timestamp_and_file_mtime(self):
        self.install()
        monitor = app.Monitor(Client(), self.data_dir, self.logger, self.destination)
        start = datetime(2026, 12, 10, 10, 0, tzinfo=timezone.utc)
        with patch.object(app, "utc_now", return_value=start):
            first = monitor.check_once(schedule=False)
        path = self.destination / "Data.lua"
        os.utime(path, ns=(1_000_000_000, 1_000_000_000))
        before = (path.read_bytes(), path.stat().st_mtime_ns)
        with patch.object(app, "utc_now", return_value=start + timedelta(minutes=1)):
            second = monitor.check_once(schedule=False)
        self.assertEqual(second["result"], "UNCHANGED")
        self.assertEqual(second["addon"]["result"], "UNCHANGED")
        self.assertEqual(second["addon"]["checked_epoch"], first["addon"]["checked_epoch"])
        self.assertEqual((path.read_bytes(), path.stat().st_mtime_ns), before)

    def test_failed_export_is_retried_on_next_unchanged_probe(self):
        self.install()
        monitor = app.Monitor(Client(), self.data_dir, self.logger, self.destination)
        with patch.object(app, "write_price_export", side_effect=PermissionError("test")):
            failed = monitor.check_once(schedule=False)
        self.assertEqual(failed["result"], "BASELINE")
        self.assertEqual(failed["addon"]["result"], "ERROR")
        committed = app.load_snapshot(self.data_dir / "latest.json")
        start = datetime.fromisoformat(committed["checked_at"])
        with patch.object(app, "utc_now", return_value=start + timedelta(minutes=1)):
            recovered = monitor.check_once(schedule=False)
        self.assertEqual(recovered["result"], "UNCHANGED")
        self.assertEqual(recovered["addon"]["result"], "UPDATED")
        self.assertEqual(recovered["addon"]["checked_epoch"], int(start.timestamp()))
        self.assertIn("[100]", (self.destination / "Data.lua").read_text(encoding="utf-8"))

    def test_missing_export_is_restored_on_unchanged_probe(self):
        self.install()
        monitor = app.Monitor(Client(), self.data_dir, self.logger, self.destination)
        monitor.check_once(schedule=False)
        path = self.destination / "Data.lua"
        original = path.read_bytes()
        path.unlink()
        recovered = monitor.check_once(schedule=False)
        self.assertEqual(recovered["result"], "UNCHANGED")
        self.assertEqual(recovered["addon"]["result"], "UPDATED")
        self.assertEqual(path.read_bytes(), original)

    def test_notification_only_follows_new_successful_export(self):
        self.install()
        client = Client()
        notifier = Mock()
        notifier.notify_changed.return_value = True
        monitor = app.Monitor(client, self.data_dir, self.logger, self.destination, notifier)
        baseline = monitor.check_once(schedule=False)
        self.assertEqual(baseline["notification"], "QUEUED")
        notifier.notify_changed.assert_called_once_with(2)
        unchanged = monitor.check_once(schedule=False)
        self.assertNotIn("notification", unchanged)
        notifier.notify_changed.assert_called_once_with(2)
        client.feeds["auctions"]["auctions"][0]["buyout"] = 300
        changed = monitor.check_once(schedule=False)
        self.assertEqual(changed["result"], "CHANGED")
        self.assertEqual(changed["notification"], "QUEUED")
        self.assertEqual(notifier.notify_changed.call_count, 2)

    def test_api_and_export_failures_do_not_notify_but_recovered_export_does(self):
        self.install()
        client = Client()
        notifier = Mock()
        notifier.notify_changed.return_value = True
        monitor = app.Monitor(client, self.data_dir, self.logger, self.destination, notifier)
        with patch.object(client, "fetch_feed", side_effect=app.MonitorError("mock API failure")):
            failed_api = monitor.check_once(schedule=False)
        self.assertEqual(failed_api["result"], "ERROR")
        self.assertNotIn("notification", failed_api)
        notifier.notify_changed.assert_not_called()
        with patch.object(app, "write_price_export", side_effect=PermissionError("mock export failure")):
            failed_export = monitor.check_once(schedule=False)
        self.assertEqual(failed_export["addon"]["result"], "ERROR")
        self.assertNotIn("notification", failed_export)
        notifier.notify_changed.assert_not_called()
        recovered = monitor.check_once(schedule=False)
        self.assertEqual(recovered["result"], "UNCHANGED")
        self.assertEqual(recovered["addon"]["result"], "UPDATED")
        self.assertEqual(recovered["notification"], "QUEUED")
        notifier.notify_changed.assert_called_once_with(2)

    def test_notification_failure_does_not_spoil_download_or_export(self):
        self.install()
        notifier = Mock()
        notifier.notify_changed.side_effect = PermissionError("mock denied notice")
        monitor = app.Monitor(Client(), self.data_dir, self.logger, self.destination, notifier)
        result = monitor.check_once(schedule=False)
        self.assertEqual(result["result"], "BASELINE")
        self.assertEqual(result["addon"]["result"], "UPDATED")
        self.assertEqual(result["notification"], "UNAVAILABLE")
        self.assertIn("[100]", (self.destination / "Data.lua").read_text(encoding="utf-8"))
        self.assertIsNotNone(app.load_snapshot(self.data_dir / "latest.json"))
        self.assertEqual(app.read_json(self.data_dir / "status.json")["notification"], "UNAVAILABLE")

    def test_notification_unavailable_return_is_explicit(self):
        self.install()
        notifier = Mock()
        notifier.notify_changed.return_value = False
        monitor = app.Monitor(Client(), self.data_dir, self.logger, self.destination, notifier)
        result = monitor.check_once(schedule=False)
        self.assertEqual(result["result"], "BASELINE")
        self.assertEqual(result["addon"]["result"], "UPDATED")
        self.assertEqual(result["notification"], "UNAVAILABLE")

    def test_export_failure_preserves_prices_and_successful_download(self):
        self.install()
        old_data = (self.destination / "Data.lua").read_bytes()
        monitor = app.Monitor(Client(), self.data_dir, self.logger, self.destination)
        with patch.object(app, "write_price_export", side_effect=PermissionError("test")):
            result = monitor.check_once(schedule=False)
        self.assertEqual(result["result"], "BASELINE")
        self.assertEqual(result["addon"]["result"], "ERROR")
        self.assertEqual((self.destination / "Data.lua").read_bytes(), old_data)
        self.assertIsNotNone(app.load_snapshot(self.data_dir / "latest.json"))

    def test_api_failure_never_exports_partial_data(self):
        self.install()
        client = Client()
        original_fetch = client.fetch_feed
        def partial_fetch(name, cached=None):
            if name == "commodities":
                raise app.MonitorError("mock missing feed")
            return original_fetch(name, cached)
        client.fetch_feed = partial_fetch
        monitor = app.Monitor(client, self.data_dir, self.logger, self.destination)
        with patch.object(app, "write_price_export") as export:
            result = monitor.check_once(schedule=False)
        self.assertEqual(result["result"], "ERROR")
        self.assertEqual(result["interval_seconds"], 60)
        export.assert_not_called()


if __name__ == "__main__":
    unittest.main(verbosity=2)
