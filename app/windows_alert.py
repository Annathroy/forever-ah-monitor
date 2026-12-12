"""Windows tray controls and nonblocking notifications using the standard library.

The monitor starts the tray at launch. One-check mode only starts the worker
when it has an alert. Windows may suppress queued alerts during Focus Assist.
"""
from __future__ import annotations

import ctypes
from ctypes import wintypes
import os
import queue
import re
import threading
import time

from updater import per_monitor_dpi


TITLE = "Forever AH Monitor"
WM_DESTROY = 0x0002
WM_TIMER = 0x0113
WM_TRAY = 0x8001  # WM_APP + 1
WM_LBUTTONUP, WM_RBUTTONUP, WM_CONTEXTMENU = 0x0202, 0x0205, 0x007B
NIN_SELECT, NIN_KEYSELECT, NIN_BALLOONUSERCLICK = 0x0400, 0x0401, 0x0405
OPEN, HIDE, EXIT = 1, 2, 3
SW_HIDE, SW_SHOW, SW_RESTORE = 0, 5, 9
GW_OWNER = 4
MF_GRAYED, MF_SEPARATOR = 0x1, 0x800
TPM_RIGHTBUTTON, TPM_NONOTIFY, TPM_RETURNCMD = 0x2, 0x80, 0x100
NIM_ADD, NIM_MODIFY, NIM_DELETE = 0, 1, 2
NIF_MESSAGE, NIF_ICON, NIF_TIP, NIF_INFO = 0x1, 0x2, 0x4, 0x10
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
        self._exit_requested = None

    def start(self, exit_requested):
        """Start the interactive tray before the first auction check."""
        with self._lock:
            if self._thread is None:
                self._exit_requested = exit_requested
            return self._start_locked()

    def _start_locked(self):
        if os.name != "nt" or self._stop.is_set() or self._unavailable:
            return False
        if self._thread is None:
            self._thread = threading.Thread(target=self._run, name="ForeverAH-tray", daemon=True)
            try:
                self._thread.start()
            except RuntimeError:
                self._unavailable = True
                return False
        return True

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
            if not self._start_locked():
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
            return True

    def _run(self):
        try:
            _TrayWindow(self._exit_requested).run(self._pending, self._stop)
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
    def __init__(self, exit_requested=None):
        self.exit_requested = exit_requested
        self.hidden = None
        self.user = ctypes.WinDLL("user32", use_last_error=True)
        self.shell = ctypes.WinDLL("shell32", use_last_error=True)
        self.kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        self.wndproc_type = ctypes.WINFUNCTYPE(LRESULT, wintypes.HWND, wintypes.UINT, WPARAM, LPARAM)
        self.enum_type = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, LPARAM)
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
            (self.kernel.GetConsoleWindow, [], wintypes.HWND),
            (self.user.GetClassNameW, [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int], ctypes.c_int),
            (self.user.GetWindow, [wintypes.HWND, wintypes.UINT], wintypes.HWND),
            (self.user.EnumWindows, [self.enum_type, LPARAM], wintypes.BOOL),
            (self.user.IsIconic, [wintypes.HWND], wintypes.BOOL),
            (self.user.IsWindowVisible, [wintypes.HWND], wintypes.BOOL),
            (self.user.ShowWindow, [wintypes.HWND, ctypes.c_int], wintypes.BOOL),
            (self.user.SetForegroundWindow, [wintypes.HWND], wintypes.BOOL),
            (self.user.GetCursorPos, [ctypes.POINTER(wintypes.POINT)], wintypes.BOOL),
            (self.user.CreatePopupMenu, [], wintypes.HMENU),
            (self.user.AppendMenuW, [wintypes.HMENU, wintypes.UINT, UINT_PTR, wintypes.LPCWSTR], wintypes.BOOL),
            (self.user.SetMenuDefaultItem, [wintypes.HMENU, wintypes.UINT, wintypes.UINT], wintypes.BOOL),
            (self.user.TrackPopupMenu, [wintypes.HMENU, wintypes.UINT, ctypes.c_int, ctypes.c_int,
                ctypes.c_int, wintypes.HWND, wintypes.LPVOID], wintypes.UINT),
            (self.user.DestroyMenu, [wintypes.HMENU], wintypes.BOOL),
            (self.user.PostMessageW, [wintypes.HWND, wintypes.UINT, WPARAM, LPARAM], wintypes.BOOL),
            (self.user.RegisterWindowMessageW, [wintypes.LPCWSTR], wintypes.UINT),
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

    def _class_name(self, hwnd):
        name = ctypes.create_unicode_buffer(256)
        self.user.GetClassNameW(hwnd, name, len(name))
        return name.value

    def _console(self, *, for_hide=False):
        """Resolve this console only. Never search by title or foreground focus."""
        console = self.kernel.GetConsoleWindow()
        if not console:
            return None
        kind = self._class_name(console)
        if kind == "ConsoleWindowClass":
            return console
        if kind != "PseudoConsoleWindow":
            return None
        # Windows Terminal hosts the visible window. The pseudoconsole itself
        # only receives messages, and its host can contain other tabs or panes.
        host = self.user.GetWindow(console, GW_OWNER)
        if not host or self._class_name(host) != "CASCADIA_HOSTING_WINDOW_CLASS":
            return None
        if for_hide:
            consoles = []

            @self.enum_type
            def visit(hwnd, unused):
                if (self.user.GetWindow(hwnd, GW_OWNER) == host
                        and self._class_name(hwnd) == "PseudoConsoleWindow"):
                    consoles.append(hwnd)
                return True

            if not self.user.EnumWindows(visit, 0) or consoles != [console]:
                return None
        return host

    def _show_window(self, hwnd, how):
        # A launcher's STARTUPINFO can override the first ShowWindow command.
        self.user.ShowWindow(hwnd, how)
        if bool(self.user.IsWindowVisible(hwnd)) != (how != SW_HIDE):
            self.user.ShowWindow(hwnd, how)

    def _open(self):
        hwnd = self._console()
        if hwnd:
            self._show_window(hwnd, SW_RESTORE if self.user.IsIconic(hwnd) else SW_SHOW)
            self.hidden = None
            self.user.SetForegroundWindow(hwnd)

    def _menu(self):
        point = wintypes.POINT()
        if not self.user.GetCursorPos(ctypes.byref(point)):
            return 0
        menu = self.user.CreatePopupMenu()
        if not menu:
            return 0
        try:
            self.user.AppendMenuW(menu, 0 if self._console() else MF_GRAYED, OPEN, "&Open")
            can_hide = not self.hidden and self._console(for_hide=True)
            self.user.AppendMenuW(menu, 0 if can_hide else MF_GRAYED, HIDE, "&Hide")
            self.user.AppendMenuW(menu, MF_SEPARATOR, 0, None)
            self.user.AppendMenuW(menu, 0, EXIT, "E&xit")
            self.user.SetMenuDefaultItem(menu, OPEN, False)
            self.user.SetForegroundWindow(self.hwnd)
            flags = TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON
            return self.user.TrackPopupMenu(menu, flags, point.x, point.y, 0, self.hwnd, None)
        finally:
            # Let the shell dismiss the menu when the user clicks elsewhere.
            self.user.PostMessageW(self.hwnd, 0, 0, 0)
            self.user.DestroyMenu(menu)

    def _click(self, event):
        if event in (WM_LBUTTONUP, NIN_SELECT, NIN_KEYSELECT, NIN_BALLOONUSERCLICK):
            self._open()
        elif event in (WM_RBUTTONUP, WM_CONTEXTMENU):
            command = self._menu()
            if command == OPEN:
                self._open()
            elif command == HIDE:
                # Tabs can change while the menu is open.
                hwnd = self._console(for_hide=True)
                if hwnd:
                    self._show_window(hwnd, SW_HIDE)
                    self.hidden = hwnd
            elif command == EXIT:
                self.exit_requested.set()

    def _add_icon(self):
        self.data.uFlags = NIF_ICON | NIF_TIP
        if self.exit_requested is not None:
            self.data.uFlags |= NIF_MESSAGE
            self.data.uCallbackMessage = WM_TRAY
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
        with per_monitor_dpi(self.user):
            self._message_loop(pending, stop)

    def _message_loop(self, pending, stop):
        instance = self.kernel.GetModuleHandleW(None)
        taskbar_created = self.user.RegisterWindowMessageW("TaskbarCreated")
        class_name = f"ForeverAHPriceAlerts_{os.getpid()}_{id(self)}"
        registered = False

        def window_proc(hwnd, message, wparam, lparam):
            if message == WM_TIMER or message == WM_TRAY or (taskbar_created and message == taskbar_created):
                try:
                    if message == WM_TIMER:
                        self._poll(pending, stop)
                    elif message == WM_TRAY:
                        if self.exit_requested is not None and wparam == 1 and not stop.is_set():
                            self._click(lparam)
                    elif self.icon_added:
                        # Explorer can restart while the console is hidden.
                        # A DPI change can also broadcast this message with the
                        # original icon still in place.
                        self.data.uFlags = NIF_TIP
                        if not self.shell.Shell_NotifyIconW(NIM_MODIFY, ctypes.byref(self.data)):
                            self._add_icon()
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
            # Hidden top-level windows also receive Explorer's TaskbarCreated broadcast.
            self.hwnd = self.user.CreateWindowExW(0, class_name, TITLE, 0, 0, 0, 0, 0,
                                                  None, None, instance, None)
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
            # Don't strand a hidden terminal on tray failure or when returning
            # to an existing CMD session. Show it without stealing focus.
            if self.hidden and self.hidden == self._console():
                self.user.ShowWindow(self.hidden, 8)  # SW_SHOWNA
