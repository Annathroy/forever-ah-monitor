"""Offline notification tests. No real window, tray icon, or alert is created."""
import ctypes
import os
from pathlib import Path
import queue
import sys
import threading
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "app"))
import windows_alert as alerts


class Recorder:
    def __init__(self):
        self.values = []
        self.received = threading.Event()
        self.exited = threading.Event()

    def run(self, pending, stop):
        try:
            while not stop.is_set():
                try:
                    self.values.append(pending.get(timeout=0.01))
                    self.received.set()
                except queue.Empty:
                    pass
        finally:
            self.exited.set()


class NotificationTests(unittest.TestCase):
    def test_software_update_notice_contains_version_and_reload(self):
        with patch.object(alerts.os, "name", "nt"), patch.object(alerts.threading.Thread, "start"):
            notifier = alerts.PriceNotifier()
            self.assertFalse(notifier.notify_updated("bad-version"))
            self.assertTrue(notifier.notify_updated("0.4.0"))
            value = notifier._pending.get_nowait()
            self.assertIn("0.4.0", alerts._message(value))
            self.assertIn("/reload", alerts._message(value))
            notifier.close()

    def test_constructor_and_unused_close_have_no_native_effects(self):
        with patch.object(alerts, "_TrayWindow") as backend:
            notifier = alerts.PriceNotifier()
            notifier.close()
            notifier.close()
            backend.assert_not_called()

    def test_worker_submits_queued_count_and_closes(self):
        backend = Recorder()
        with patch.object(alerts, "_TrayWindow", return_value=backend), patch.object(alerts.os, "name", "nt"):
            notifier = alerts.PriceNotifier()
            self.addCleanup(notifier.close)
            self.assertTrue(notifier.notify_changed(7333))
            self.assertTrue(backend.received.wait(1))
            self.assertEqual(backend.values, [7333])
            notifier.close()
            self.assertTrue(backend.exited.is_set())
            self.assertFalse(notifier.notify_changed(4))

    def test_invalid_counts_do_not_start_worker(self):
        with patch.object(alerts, "_TrayWindow") as backend:
            notifier = alerts.PriceNotifier()
            for value in (True, -1, "3", 1.5, None, 10**20):
                self.assertFalse(notifier.notify_changed(value))
            backend.assert_not_called()

    def test_non_windows_fails_gracefully(self):
        with patch.object(alerts.os, "name", "posix"), patch.object(alerts, "_TrayWindow") as backend:
            self.assertFalse(alerts.PriceNotifier().notify_changed(3))
            backend.assert_not_called()

    def test_native_initialization_failure_does_not_escape(self):
        with patch.object(alerts.os, "name", "nt"), patch.object(alerts, "_TrayWindow", side_effect=OSError("unavailable")):
            notifier = alerts.PriceNotifier()
            self.assertTrue(notifier.notify_changed(3))
            notifier._thread.join(1)
            self.assertFalse(notifier.notify_changed(4))
            notifier.close()

    def test_thread_start_failure_does_not_escape(self):
        with patch.object(alerts.os, "name", "nt"), patch.object(alerts.threading.Thread, "start", side_effect=RuntimeError("no thread")):
            notifier = alerts.PriceNotifier()
            self.assertFalse(notifier.notify_changed(3))
            notifier.close()

    def test_pending_updates_are_coalesced_without_blocking(self):
        with patch.object(alerts.os, "name", "nt"), patch.object(alerts.threading.Thread, "start"):
            notifier = alerts.PriceNotifier()
            for number in range(100):
                self.assertTrue(notifier.notify_changed(number))
            self.assertEqual(notifier._pending.qsize(), 1)
            self.assertEqual(notifier._pending.get_nowait(), 99)
            notifier.close()

    @unittest.skipUnless(os.name == "nt", "Windows ABI")
    def test_native_notification_struct_matches_windows_abi(self):
        size = ctypes.sizeof(ctypes.c_void_p)
        self.assertEqual(ctypes.sizeof(alerts._NOTIFYICONDATAW), 976 if size == 8 else 956)
        self.assertEqual(alerts._NOTIFYICONDATAW.szInfo.offset, 304 if size == 8 else 288)
        self.assertEqual(alerts._NOTIFYICONDATAW.hBalloonIcon.offset, 968 if size == 8 else 952)

    def tray(self, results):
        tray = alerts._TrayWindow.__new__(alerts._TrayWindow)
        tray.data = alerts._NOTIFYICONDATAW()
        tray.icon_added = True
        tray.calls = []
        def notify(command, data_pointer):
            data = ctypes.cast(data_pointer, ctypes.POINTER(alerts._NOTIFYICONDATAW)).contents
            tray.calls.append((command, data.uFlags, data.szInfoTitle, data.szInfo))
            return next(results)
        tray.shell = Mock(Shell_NotifyIconW=notify)
        return tray

    def test_notification_content_and_no_focus_api(self):
        tray = self.tray(iter([True]))
        tray._show(7333)
        self.assertEqual(tray.calls, [(alerts.NIM_MODIFY, alerts.NIF_INFO,
            "Forever AH Monitor", "New Auction API prices are ready (7,333 items). Type /reload in WoW to load them.")])
        self.assertEqual(tray.data.dwInfoFlags, alerts.NIIF_INFO | alerts.NIIF_RESPECT_QUIET_TIME)

    def test_explorer_restart_readds_icon_before_retry(self):
        tray = self.tray(iter([False, True, True]))
        tray._show(2)
        self.assertEqual([x[0] for x in tray.calls], [alerts.NIM_MODIFY, alerts.NIM_ADD, alerts.NIM_MODIFY])
        self.assertTrue(tray.icon_added)

    def test_persistent_shell_failure_is_explicit_to_worker(self):
        tray = self.tray(iter([False, False]))
        with self.assertRaises(OSError):
            tray._show(2)

    def test_close_drains_final_notice_and_allows_display_grace(self):
        tray = alerts._TrayWindow.__new__(alerts._TrayWindow)
        tray.user, tray.hwnd, tray._last_shown = Mock(), 42, None
        def shown(items):
            self.assertEqual(items,10)
            tray._last_shown=100.0
        tray._show = Mock(side_effect=shown)
        pending, stop = queue.Queue(), threading.Event()
        pending.put(10)
        stop.set()
        with patch.object(alerts.time, "monotonic", return_value=100.0):
            tray._poll(pending, stop)
        tray._show.assert_called_once_with(10)
        tray.user.DestroyWindow.assert_not_called()
        with patch.object(alerts.time, "monotonic", return_value=103.0):
            tray._poll(pending, stop)
        tray.user.DestroyWindow.assert_called_once_with(42)


if __name__ == "__main__":
    unittest.main()
