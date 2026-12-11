"""Offline update channel, integrity, scheduling, and handoff regression tests."""
import copy
from contextlib import redirect_stdout, redirect_stderr
import hashlib
from io import BytesIO, StringIO
import json
import logging
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest.mock import Mock, patch
import urllib.request

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "app"))
import app
import updater as u
import update_handoff as handoff
from version import APP_VERSION


def release_document(version="0.5.0"):
    payload = b"MZsynthetic installer; never executable"
    digest = hashlib.sha256(payload).hexdigest()
    checksum = f"{digest}  Forever-AH-Setup-{version}.exe\n".encode()
    assets = []
    for extension, content in (("exe", payload), ("sha256", checksum)):
        name = f"Forever-AH-Setup-{version}.{extension}"
        assets.append({"name": name, "browser_download_url": u.REPOSITORY_URL + f"/releases/download/v{version}/{name}",
                       "size": len(content), "state": "uploaded", "digest": "sha256:" + hashlib.sha256(content).hexdigest()})
    return {"tag_name": "v" + version, "html_url": u.REPOSITORY_URL + "/releases/tag/v" + version,
            "draft": False, "prerelease": False, "assets": assets}, payload, checksum


class ReleaseTests(unittest.TestCase):
    def test_numeric_version_order_and_stable_only(self):
        doc, _, _ = release_document("0.10.0")
        self.assertEqual(u.parse_release(doc, "0.9.9").version, "0.10.0")
        for current in ("0.10.0", "1.0.0"):
            self.assertIsNone(u.parse_release(doc, current))
        doc["prerelease"] = True
        self.assertIsNone(u.parse_release(doc, "0.1.0"))
        for invalid in ("1.0", "1.0.0-beta", "../1.0.0", "01.0.0", None, "9" * 50 + ".0.0"):
            with self.assertRaises(u.UpdateError):
                u.version_tuple(invalid)

    def test_invalid_assets_rejected(self):
        for mutation in (
            lambda d: d.update(html_url="https://github.com/other/project"),
            lambda d: d["assets"].append(d["assets"][0]),
            lambda d: d["assets"].pop(),
            lambda d: d["assets"][0].update(browser_download_url="https://evil.invalid/setup.exe"),
            lambda d: d["assets"][0].update(size=u.MAX_INSTALLER_BYTES + 1),
            lambda d: d["assets"][0].update(size=True),
            lambda d: d["assets"][0].update(state="new"),
            lambda d: d["assets"][0].update(digest="md5:" + "a" * 32),
        ):
            with self.subTest(mutation=mutation):
                doc, _, _ = release_document()
                mutation(doc)
                with self.assertRaises(u.UpdateError):
                    u.parse_release(doc, APP_VERSION)

    def test_redirect_hosts_and_tls(self):
        for url in ("http://github.com/file", "https://github.com.evil.invalid/file", "https://user@github.com/file",
                    "https://github.com:444/file", "file:///tmp/exe", "https://github.com/file#fragment"):
            self.assertFalse(u._allowed_download_url(url))
            with self.assertRaises(u.UpdateError):
                u.SafeRedirectHandler().redirect_request(urllib.request.Request(u.LATEST_URL), None, 302, "", {}, url)
        self.assertTrue(u._allowed_download_url("https://release-assets.githubusercontent.com/file?signature=ok"))

    def test_rate_limit_backoff_is_bounded(self):
        self.assertEqual(u._retry_delay({"Retry-After": "120"}), 120)
        self.assertEqual(u._retry_delay({"Retry-After": "999999999"}), u.MAX_RETRY_DELAY)
        self.assertEqual(u._retry_delay({"Retry-After": "garbage"}), 0)
        with patch.object(u.time, "time", return_value=100):
            self.assertEqual(u._retry_delay({"X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "400"}), 300)


class StagingTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.doc, self.payload, self.checksum = release_document()
        self.release = u.parse_release(self.doc, APP_VERSION)
        self.client = Mock()
        self.client.fetch.side_effect = lambda url, maximum: self.checksum if url.endswith("sha256") else self.payload

    def test_verified_download_cache_and_corrupt_cache_repair(self):
        info = u.prepare_update(self.root, self.release, self.client)
        self.assertEqual(info.installer.read_bytes(), self.payload)
        self.assertEqual(self.client.fetch.call_count, 2)
        self.client.fetch.reset_mock()
        self.assertEqual(u.prepare_update(self.root, self.release, self.client), info)
        self.assertEqual(self.client.fetch.call_count, 1)
        info.installer.write_bytes(b"corrupt")
        u.prepare_update(self.root, self.release, self.client)
        self.assertEqual(info.installer.read_bytes(), self.payload)

    def test_modified_payload_never_staged(self):
        self.payload = self.payload.replace(b"synthetic", b"tampered!")
        with self.assertRaisesRegex(u.UpdateError, "checksum"):
            u.prepare_update(self.root, self.release, self.client)
        self.assertFalse((self.root / "updates/0.5.0").exists())

    def test_wrong_checksum_name_or_digest_rejected(self):
        self.checksum = self.checksum.replace(b"0.5.0", b"0.4.0")
        with self.assertRaises(u.UpdateError):
            u.prepare_update(self.root, self.release, self.client)
        self.assertFalse((self.root / "updates").exists())

    def test_traversal_and_linked_cache_rejected(self):
        with self.assertRaises(u.UpdateError):
            u.update_path(self.root, "../escape")
        other = self.root / "other"
        other.mkdir()
        try:
            (self.root / "updates").symlink_to(other, target_is_directory=True)
        except OSError:
            self.skipTest("Symlink creation unavailable")
        with self.assertRaises(u.UpdateError):
            u.prepare_update(self.root, self.release, self.client)
        self.assertEqual(list(other.iterdir()), [])

    def manager(self):
        manager = u.UpdateManager(self.root, APP_VERSION, Mock())
        manager.client = self.client
        self.client.latest.return_value = self.release
        return manager

    def test_opt_out_and_schedule_survive_restart(self):
        manager = self.manager()
        manager.set_enabled(False)
        self.assertIsNone(manager.poll())
        self.client.latest.assert_not_called()
        self.assertFalse(self.manager().enabled)
        manager.set_enabled(True)
        manager.check_now(prepare=False)
        restored = self.manager()
        self.assertTrue(restored.enabled)
        self.assertGreater(restored.state["next_check_at"], time.time() + 21000)

    def test_network_error_does_not_escape_and_sets_retry(self):
        manager = self.manager()
        self.client.latest.side_effect = u.UpdateError("offline", retry_after=1800)
        self.assertIsNone(manager.check_now())
        self.assertEqual(manager.last_error, "offline")
        self.assertGreater(manager.state["next_check_at"], time.time() + 1790)

    def test_failed_install_cooldown_and_manual_retry(self):
        manager = self.manager()
        u._atomic_write(u.update_path(self.root, "result.json"), json.dumps({
            "status": "failed", "version": "0.5.0", "finished_at": time.time()}).encode())
        self.assertIsNone(manager.check_now(force=False))
        self.client.fetch.assert_not_called()
        self.assertIsInstance(manager.check_now(force=True), u.UpdateInfo)

    def test_poll_is_nonblocking_and_delivers_only_once(self):
        manager = self.manager()
        entered, finish = threading.Event(), threading.Event()
        def delayed(*args):
            entered.set()
            finish.wait(3)
            return self.release
        self.client.latest.side_effect = delayed
        self.addCleanup(finish.set)
        self.assertIsNone(manager.poll())
        self.assertTrue(entered.wait(1))
        self.assertIsNone(manager.poll())
        finish.set()
        manager._thread.join(2)
        self.assertIsInstance(manager.poll(), u.UpdateInfo)
        self.assertIsNone(manager.poll())
        self.assertEqual(self.client.latest.call_count, 1)

    def test_close_discards_pending_installer(self):
        manager = self.manager()
        manager._pending = u.prepare_update(self.root, self.release, self.client)
        manager.close()
        self.assertIsNone(manager.poll())

    def test_invalid_state_disables_automatic_updates(self):
        u._atomic_write(u.update_path(self.root, "state.json"), b"not json")
        manager = self.manager()
        self.assertFalse(manager.enabled)
        self.assertIsNone(manager.poll())

    def test_result_notice_only_once(self):
        path = u.update_path(self.root, "result.json")
        u._atomic_write(path, json.dumps({"status": "success", "version": "0.5.0"}).encode())
        notifier, logger = Mock(), Mock()
        handoff.report_result(self.root, logger, notifier)
        handoff.report_result(self.root, logger, notifier)
        notifier.notify_updated.assert_called_once_with("0.5.0")
        self.assertTrue(json.loads(path.read_text())["notified"])

    def test_source_checkout_cannot_be_updated(self):
        self.assertFalse(handoff.installed_app(self.root))
        with self.assertRaisesRegex(u.UpdateError, "installed Windows app"):
            handoff.handoff(self.root, None, None, self.root / "data")

    def test_cli_update_check_does_not_read_credentials(self):
        with patch.object(app, "APP_DIR", self.root), patch.object(app, "load_credentials", side_effect=AssertionError("credentials")), \
             patch.object(u.GitHubClient, "latest", return_value=self.release), redirect_stdout(StringIO()) as output:
            self.assertEqual(app.main(["--check-update"]), 0)
        self.assertIn("0.5.0", output.getvalue())
        self.assertFalse((self.root / "updates/0.5.0").exists())

    def test_installed_version_matches_packaging(self):
        repo = Path(__file__).resolve().parents[1]
        config = json.loads((repo / "installer/build-config.json").read_text())
        self.assertEqual(config["app_version"], APP_VERSION)
        self.assertIn(f'#define AppVersion "{APP_VERSION}"', (repo / "installer/ForeverAH.iss").read_text())
        self.assertIn(f'## Version: {APP_VERSION}', (repo / "app/addon/ForeverAH/ForeverAH.toc").read_text())

    def test_monitor_hands_off_only_after_completed_auction_check(self):
        order = []
        monitor = Mock(previous=None)
        monitor.check_once.side_effect = lambda **kwargs: order.append("finished auction check") or {"interval_seconds": 60}
        manager = Mock()
        manager.poll.side_effect = [None, Mock(version="0.5.0")]
        with patch.object(app, "APP_DIR", self.root), patch.object(app, "load_credentials", return_value=("fixture", "fixture")), \
             patch.object(app, "installed_app", return_value=True), patch.object(app, "UpdateManager", return_value=manager), \
             patch.object(app, "load_addon_destination", return_value=self.root / "addon"), \
             patch.object(app, "Monitor", return_value=monitor), patch("windows_alert.PriceNotifier"), \
             patch.object(app, "handoff", side_effect=lambda *args: order.append("handoff")), redirect_stdout(StringIO()):
            self.assertEqual(app.main([]), handoff.UPDATE_EXIT)
        self.assertEqual(order, ["finished auction check", "handoff"])
        manager.close.assert_called_once()
        # Both locks were released so the helper/restarted app can acquire them.
        with app.InstanceLock(self.root), app.InstanceLock(self.root / "data"):
            pass

    def test_one_check_mode_never_starts_software_updates(self):
        monitor = Mock(previous=None)
        monitor.check_once.return_value = {"result": "UNCHANGED"}
        with patch.object(app, "APP_DIR", self.root), patch.object(app, "load_credentials", return_value=("fixture", "fixture")), \
             patch.object(app, "UpdateManager") as manager, patch.object(app, "load_addon_destination", return_value=None), \
             patch.object(app, "Monitor", return_value=monitor), patch("windows_alert.PriceNotifier"), redirect_stdout(StringIO()):
            self.assertEqual(app.main(["--once"]), 0)
        manager.assert_not_called()

    def test_auto_update_preferences_cannot_race_running_monitor(self):
        with app.InstanceLock(self.root), patch.object(app, "APP_DIR", self.root), \
             patch.object(app, "load_credentials", side_effect=AssertionError("credentials")), redirect_stderr(StringIO()):
            self.assertEqual(app.main(["--auto-update", "off"]), 1)
        self.assertFalse((self.root / "updates/state.json").exists())


@unittest.skipUnless(os.name == "nt", "Windows helper validation")
class WindowsHelperTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="ForeverAH-helper-test-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name).resolve()
        self.app = self.root / "App with spaces"
        self.addons = self.root / "WoW Č test/_forever_/Interface/AddOns"
        self.installer = self.app / "updates/0.5.0/Forever-AH-Setup-0.5.0.exe"
        files = {self.app / ".forever-ah-app": b"owned", self.app / "runtime/python.exe": b"fixture",
                 self.addons / "ForeverAH/.forever-ah-monitor": b"owned", self.addons.parent.parent / "Wow.exe": b"fixture",
                 self.installer: b"MZnot executable"}
        for path, content in files.items():
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(content)
        self.helper = self.root / "update-helper.ps1"
        shutil.copyfile(Path(handoff.__file__).with_name("update-helper.ps1"), self.helper)
        self.request = {"schema": 1, "app_dir": str(self.app), "addons_root": str(self.addons),
                        "data_dir": str(self.root / "custom data Č"), "installer_path": str(self.installer),
                        "version": "0.5.0", "parent_pid": 2147483647, "restart": False,
                        "expected_sha256": hashlib.sha256(self.installer.read_bytes()).hexdigest()}

    def run_helper(self, validate=True):
        request = self.root / "request.json"
        request.write_text(json.dumps(self.request), encoding="utf-8")
        powershell = str(Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe")
        return subprocess.run([powershell, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(self.helper),
                               "-RequestPath", str(request)] + (["-ValidateOnly"] if validate else []),
                              capture_output=True, timeout=20)

    def test_validate_custom_unicode_paths_without_executing_installer(self):
        result = self.run_helper()
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors="replace"))
        self.assertFalse((self.root / "ready").exists())

    def test_tampered_installer_rejected_before_handoff(self):
        self.installer.write_bytes(b"changed")
        result = self.run_helper()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"checksum", result.stderr)
        self.assertFalse((self.root / "ready").exists())

    def test_busy_monitor_prevents_installation(self):
        with app.InstanceLock(self.app):
            result = self.run_helper(validate=False)
            self.assertEqual(result.returncode, 1, result.stderr.decode(errors="replace"))
            # A second failure replaces an existing result atomically using
            # Windows PowerShell 5/.NET Framework, not PowerShell 7 semantics.
            result = self.run_helper(validate=False)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stderr, b"")
        saved = json.loads((self.app / "updates/result.json").read_text())
        self.assertEqual(saved["status"], "failed")
        self.assertFalse(saved["restart_started"])
        self.assertEqual(self.installer.read_bytes(), b"MZnot executable")


if __name__ == "__main__":
    unittest.main()
