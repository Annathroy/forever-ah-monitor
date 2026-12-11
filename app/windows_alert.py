"""Nonblocking Windows tray notifications, using only the standard library.

Construction does not load Windows DLLs or create a window. The first alert
starts a daemon with its own hidden message window. A True return means the
alert was queued, not that Windows displayed it (Focus Assist may suppress it).
"""
from __future__ import annotations

import ctypes
from ctypes import wintypes
import os
import queue
import re
import threading
import time


TITLE = "Forever AH Monitor"
WM_DESTROY = 0x0002
WM_TIMER = 0x0113
NIM_ADD, NIM_MODIFY, NIM_DELETE = 0, 1, 2
NIF_ICON, NIF_TIP, NIF_INFO = 0x2, 0x4, 0x10
NIIF_INFO, NIIF_RESPECT_QUIET_TIME = 0x1, 0x80
_CLOSE_GRACE_SECONDS = 3.0
UINT_PTR = ctypes.c_size_t
WPARAM = ctypes.c_size_t
LPARAM = ctypes.c_ssize_t
LRESULT = ctypes.c_ssize_t


class _GUID(ctypes.Structure):
    _fields_ = [("Data1", wintypes.DWORD), ("Data2", wintypes.WORD),
                ("Data3", wintypes.WORD), ("Data4", ctypes.c_ubyte * 8)]


class _NOTIFYICONDATAW(ctypes.Structure):
    _fields_ = [
        ("cbSize", wintypes.DWORD), ("hWnd", wintypes.HWND),
        ("uID", wintypes.UINT), ("uFlags", wintypes.UINT),
        ("uCallbackMessage", wintypes.UINT), ("hIcon", wintypes.HICON),
        ("szTip", wintypes.WCHAR * 128), ("dwState", wintypes.DWORD),
        ("dwStateMask", wintypes.DWORD), ("szInfo", wintypes.WCHAR * 256),
        ("uTimeout", wintypes.UINT), ("szInfoTitle", wintypes.WCHAR * 64),
        ("dwInfoFlags", wintypes.DWORD), ("guidItem", _GUID),
        ("hBalloonIcon", wintypes.HICON),
    ]


def _message(items):
    if isinstance(items, str):
        return f"Forever AH app and addon updated to {items}. Type /reload in WoW to load the updated addon."
    return (f"New Auction API prices are ready ({items:,} items). "
            "Type /reload in WoW to load them.")


class PriceNotifier:
    """Queue change notices without waiting for desktop UI or stealing focus."""

    def __init__(self):
        self._pending = queue.Queue(maxsize=1)
        self._stop = threading.Event()
        self._lock = threading.Lock()
        self._thread = None
        self._unavailable = False

    def notify_changed(self, items):
        """Return whether an alert was queued; notification display is OS-owned."""
        if type(items) is not int or not 0 <= items <= 9007199254740991:
            return False
        return self._enqueue(items)

    def notify_updated(self, version):
        if not isinstance(version, str) or not re.fullmatch(r"[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}", version):
            return False
        return self._enqueue(version)

    def _enqueue(self, items):
        with self._lock:
            if os.name != "nt" or self._stop.is_set() or self._unavailable:
                return False
            # Keep the latest update if notifications arrive faster than the UI.
            try:
                self._pending.put_nowait(items)
            except queue.Full:
                try:
                    self._pending.get_nowait()
                except queue.Empty:
                    pass
                self._pending.put_nowait(items)
            if self._thread is None:
                self._thread = threading.Thread(target=self._run,
                                                name="ForeverAH-price-alerts", daemon=True)
                try:
                    self._thread.start()
                except RuntimeError:
                    self._unavailable = True
                    return False
            return True

    def _run(self):
        try:
            _TrayWindow().run(self._pending, self._stop)
        except Exception:
            # Windows notifications are optional; failures must not stop fetching.
            pass
        finally:
            with self._lock:
                self._unavailable = True

    def close(self):
        """Drain a final notice, then clean up (up to four seconds at shutdown).

        The short grace lets one-check mode display its alert before removing
        the tray icon. It does not delay fetches or notify_changed calls.
        """
        self._stop.set()
        worker = self._thread
        if worker and worker.ident is not None and worker is not threading.current_thread():
            worker.join(timeout=_CLOSE_GRACE_SECONDS + 1.0)


class _TrayWindow:
    def __init__(self):
        self.user = ctypes.WinDLL("user32", use_last_error=True)
        self.shell = ctypes.WinDLL("shell32", use_last_error=True)
        self.kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        self.wndproc_type = ctypes.WINFUNCTYPE(LRESULT, wintypes.HWND, wintypes.UINT, WPARAM, LPARAM)
        wndproc_type = self.wndproc_type

        class WNDCLASSW(ctypes.Structure):
            _fields_ = [("style", wintypes.UINT), ("lpfnWndProc", wndproc_type),
                        ("cbClsExtra", ctypes.c_int), ("cbWndExtra", ctypes.c_int),
                        ("hInstance", wintypes.HINSTANCE), ("hIcon", wintypes.HICON),
                        ("hCursor", wintypes.HANDLE), ("hbrBackground", wintypes.HANDLE),
                        ("lpszMenuName", wintypes.LPCWSTR), ("lpszClassName", wintypes.LPCWSTR)]

        class MSG(ctypes.Structure):
            _fields_ = [("hwnd", wintypes.HWND), ("message", wintypes.UINT),
                        ("wParam", WPARAM), ("lParam", LPARAM), ("time", wintypes.DWORD),
                        ("pt", wintypes.POINT), ("lPrivate", wintypes.DWORD)]

        self.WNDCLASSW, self.MSG = WNDCLASSW, MSG
        signatures = [
            (self.kernel.GetModuleHandleW, [wintypes.LPCWSTR], wintypes.HMODULE),
            (self.user.RegisterClassW, [ctypes.POINTER(WNDCLASSW)], wintypes.ATOM),
            (self.user.UnregisterClassW, [wintypes.LPCWSTR, wintypes.HINSTANCE], wintypes.BOOL),
            (self.user.CreateWindowExW, [wintypes.DWORD, wintypes.LPCWSTR, wintypes.LPCWSTR,
                wintypes.DWORD, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int,
                wintypes.HWND, wintypes.HMENU, wintypes.HINSTANCE, wintypes.LPVOID], wintypes.HWND),
            (self.user.DefWindowProcW, [wintypes.HWND, wintypes.UINT, WPARAM, LPARAM], LRESULT),
            (self.user.DestroyWindow, [wintypes.HWND], wintypes.BOOL),
            (self.user.IsWindow, [wintypes.HWND], wintypes.BOOL),
            (self.user.PostQuitMessage, [ctypes.c_int], None),
            (self.user.SetTimer, [wintypes.HWND, UINT_PTR, wintypes.UINT, wintypes.LPVOID], UINT_PTR),
            (self.user.KillTimer, [wintypes.HWND, UINT_PTR], wintypes.BOOL),
            (self.user.GetMessageW, [ctypes.POINTER(MSG), wintypes.HWND, wintypes.UINT, wintypes.UINT], wintypes.BOOL),
            (self.user.TranslateMessage, [ctypes.POINTER(MSG)], wintypes.BOOL),
            (self.user.DispatchMessageW, [ctypes.POINTER(MSG)], LRESULT),
            (self.user.LoadIconW, [wintypes.HINSTANCE, wintypes.LPCWSTR], wintypes.HICON),
            (self.shell.Shell_NotifyIconW, [wintypes.DWORD, ctypes.POINTER(_NOTIFYICONDATAW)], wintypes.BOOL),
        ]
        for function, args, result in signatures:
            function.argtypes, function.restype = args, result
        self.hwnd = None
        self.icon_added = False
        self.error = None
        self._last_shown = None

    def _add_icon(self):
        self.data.uFlags = NIF_ICON | NIF_TIP
        if not self.shell.Shell_NotifyIconW(NIM_ADD, ctypes.byref(self.data)):
            raise OSError("Windows notification area unavailable")
        self.icon_added = True

    def _show(self, items):
        self.data.szInfoTitle = TITLE
        self.data.szInfo = _message(items)
        self.data.dwInfoFlags = NIIF_INFO | NIIF_RESPECT_QUIET_TIME
        self.data.uTimeout = 10000
        self.data.uFlags = NIF_INFO
        if not self.shell.Shell_NotifyIconW(NIM_MODIFY, ctypes.byref(self.data)):
            # Explorer may have restarted and removed the notification icon.
            self.icon_added = False
            self._add_icon()
            self.data.uFlags = NIF_INFO
            if not self.shell.Shell_NotifyIconW(NIM_MODIFY, ctypes.byref(self.data)):
                raise OSError("Windows notification could not be submitted")
        self._last_shown = time.monotonic()

    def _poll(self, pending, stop):
        try:
            items = pending.get_nowait()
        except queue.Empty:
            pass
        else:
            self._show(items)
        if stop.is_set() and (self._last_shown is None
                or time.monotonic() - self._last_shown >= _CLOSE_GRACE_SECONDS):
            self.user.DestroyWindow(self.hwnd)

    def run(self, pending, stop):
        instance = self.kernel.GetModuleHandleW(None)
        class_name = f"ForeverAHPriceAlerts_{os.getpid()}_{id(self)}"
        registered = False

        def window_proc(hwnd, message, wparam, lparam):
            if message == WM_TIMER:
                try:
                    self._poll(pending, stop)
                except Exception as error:
                    self.error = error
                    self.user.DestroyWindow(hwnd)
                return 0
            if message == WM_DESTROY:
                if self.icon_added:
                    self.shell.Shell_NotifyIconW(NIM_DELETE, ctypes.byref(self.data))
                    self.icon_added = False
                self.user.PostQuitMessage(0)
                return 0
            return self.user.DefWindowProcW(hwnd, message, wparam, lparam)

        # Keep the callback strongly referenced throughout the native message loop.
        self.callback = self.wndproc_type(window_proc)
        window_class = self.WNDCLASSW()
        window_class.lpfnWndProc = self.callback
        window_class.hInstance = instance
        window_class.lpszClassName = class_name
        try:
            if not self.user.RegisterClassW(ctypes.byref(window_class)):
                raise ctypes.WinError(ctypes.get_last_error())
            registered = True
            # HWND_MESSAGE creates a message-only window, never a visible popup.
            self.hwnd = self.user.CreateWindowExW(0, class_name, TITLE, 0, 0, 0, 0, 0,
                                                  wintypes.HWND(-3), None, instance, None)
            if not self.hwnd:
                raise ctypes.WinError(ctypes.get_last_error())
            self.data = _NOTIFYICONDATAW()
            self.data.cbSize = ctypes.sizeof(self.data)
            self.data.hWnd, self.data.uID = self.hwnd, 1
            self.data.szTip = TITLE
            self.data.hIcon = self.user.LoadIconW(None, ctypes.cast(ctypes.c_void_p(32516), wintypes.LPCWSTR))
            if not self.data.hIcon:
                raise ctypes.WinError(ctypes.get_last_error())
            self._add_icon()
            if not self.user.SetTimer(self.hwnd, 1, 250, None):
                raise ctypes.WinError(ctypes.get_last_error())
            self._poll(pending, stop)
            message = self.MSG()
            while True:
                result = self.user.GetMessageW(ctypes.byref(message), None, 0, 0)
                if result == -1:
                    raise ctypes.WinError(ctypes.get_last_error())
                if result == 0:
                    break
                self.user.TranslateMessage(ctypes.byref(message))
                self.user.DispatchMessageW(ctypes.byref(message))
            if self.error:
                raise self.error
        finally:
            if self.icon_added:
                self.shell.Shell_NotifyIconW(NIM_DELETE, ctypes.byref(self.data))
                self.icon_added = False
            if self.hwnd and self.user.IsWindow(self.hwnd):
                self.user.KillTimer(self.hwnd, 1)
                self.user.DestroyWindow(self.hwnd)
            if registered:
                self.user.UnregisterClassW(class_name, instance)
