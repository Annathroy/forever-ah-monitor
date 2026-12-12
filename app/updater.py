"""Check the project's public release channel and stage verified installers.

This module never executes an installer or changes application/addon files.
It uses no Blizzard/GitHub credentials. A caller performs the separate shutdown
and installation handoff only after receiving a verified UpdateInfo.
"""
from __future__ import annotations

from contextlib import contextmanager, suppress
import ctypes
from ctypes import wintypes
from dataclasses import dataclass, replace
from datetime import datetime, timezone
from email.utils import parsedate_to_datetime
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import stat
import struct
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request


REPOSITORY = "Annathroy/forever-ah-monitor"
REPOSITORY_URL = "https://github.com/" + REPOSITORY
LATEST_URL = "https://api.github.com/repos/" + REPOSITORY + "/releases/latest"
CHECK_INTERVAL = 6 * 60 * 60
ERROR_INTERVAL = 15 * 60
MAX_RETRY_DELAY = 24 * 60 * 60
MAX_METADATA_BYTES = 1024 * 1024
MAX_CHECKSUM_BYTES = 4096
MAX_INSTALLER_BYTES = 128 * 1024 * 1024
DOWNLOAD_HOSTS = frozenset({"api.github.com", "github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"})
_VERSION = re.compile(r"v?(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})\Z")
_DIGEST = re.compile(r"sha256:([a-fA-F0-9]{64})\Z")


class UpdateError(Exception):
    """An update failure with a safe message and an optional server backoff."""

    def __init__(self, message, retry_after=0):
        super().__init__(message)
        self.retry_after = min(MAX_RETRY_DELAY, max(0, retry_after))


@dataclass(frozen=True)
class ReleaseInfo:
    version: str
    installer_url: str
    checksum_url: str
    release_url: str
    installer_size: int
    checksum_size: int
    installer_digest: str | None = None
    checksum_digest: str | None = None


@dataclass(frozen=True)
class UpdateInfo:
    version: str
    installer: Path
    expected_sha256: str
    release_url: str
    approved_version: str | None = None


def version_tuple(value):
    if not isinstance(value, str) or not _VERSION.fullmatch(value):
        raise UpdateError("The release version is not a supported stable version.")
    return tuple(int(part) for part in value.removeprefix("v").split("."))


@contextmanager
def per_monitor_dpi(user32):
    """Scale native UI for its current display without changing other threads."""
    previous = None
    with suppress(AttributeError, OSError, ctypes.ArgumentError):
        set_context = user32.SetThreadDpiAwarenessContext
        set_context.argtypes = [ctypes.c_void_p]
        set_context.restype = ctypes.c_void_p
        previous = set_context(-4)  # DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2
    try:
        yield
    finally:
        if previous:
            with suppress(OSError, ctypes.ArgumentError):
                set_context(previous)


IDYES, IDNO, IDCANCEL = 6, 7, 2


def _update_template(current_version, version):
    """Native DLGTEMPLATE in dialog units, so Windows scales fonts and controls."""
    def wide(text):
        return (text + "\0").encode("utf-16-le")

    # WS_POPUP | WS_CAPTION | WS_SYSMENU | DS_CENTER | DS_MODALFRAME | DS_SETFONT
    style = 0x80C808C0
    STATIC, BUTTON = 0x82, 0x80
    TABSTOP, DEFAULT = 0x10000, 0x01
    controls = [
        # class, style, ID, x, y, width, height, text
        (STATIC, 0, 101, 12, 11, 222, 11, "Update Forever AH Monitor and its WoW addon?"),
        (STATIC, 0, 102, 12, 26, 222, 11, f"Installed  {current_version}          Available  {version}"),
        (STATIC, 0, 103, 12, 47, 34, 11, "Yes"),
        (STATIC, 0, 104, 46, 47, 188, 21, "Download both and restart the monitor.\r\nType /reload in WoW after the update."),
        (STATIC, 0, 105, 12, 72, 34, 11, "No"),
        (STATIC, 0, 106, 46, 72, 188, 11, "Skip this version. Press U to reconsider."),
        (STATIC, 0, 107, 12, 87, 34, 11, "Cancel"),
        (STATIC, 0, 108, 46, 87, 188, 11, "Ask again at the next scheduled check."),
        (BUTTON, TABSTOP, IDYES, 68, 109, 52, 16, "&Yes"),
        (BUTTON, TABSTOP | DEFAULT, IDNO, 125, 109, 52, 16, "&No"),
        (BUTTON, TABSTOP, IDCANCEL, 182, 109, 52, 16, "Cancel"),
    ]
    data = bytearray(struct.pack("<IIHhhhhHH", style, 0, len(controls), 0, 0, 246, 136, 0, 0))
    data += wide("Forever AH Monitor update") + struct.pack("<H", 9) + wide("Segoe UI")
    for kind, flags, ident, x, y, width, height, text in controls:
        # Each DLGITEMTEMPLATE must start on a DWORD boundary.
        data += b"\0" * (-len(data) % 4)
        data += struct.pack("<IIhhhhHHH", 0x50000000 | flags, 0, x, y, width, height,
                            ident, 0xFFFF, kind)  # WS_CHILD | WS_VISIBLE, predefined class
        data += wide(text) + b"\0\0"
    return bytes(data)


def _update_dialog(user, template):
    # MessageBoxW can force system DPI even on a per-monitor-aware thread.
    # A standard dialog gets automatic PMv2 relayout when moved between screens.
    proc_type = ctypes.WINFUNCTYPE(ctypes.c_ssize_t, wintypes.HWND, wintypes.UINT,
                                  ctypes.c_size_t, ctypes.c_ssize_t)
    user.GetDlgItem.argtypes = [wintypes.HWND, ctypes.c_int]
    user.GetDlgItem.restype = wintypes.HWND
    user.SetFocus.argtypes = [wintypes.HWND]
    user.SetFocus.restype = wintypes.HWND
    user.EndDialog.argtypes = [wintypes.HWND, ctypes.c_ssize_t]
    user.EndDialog.restype = wintypes.BOOL
    dialog = user.DialogBoxIndirectParamW
    dialog.argtypes = [wintypes.HINSTANCE, wintypes.LPVOID, wintypes.HWND, proc_type, ctypes.c_ssize_t]
    dialog.restype = ctypes.c_ssize_t

    @proc_type
    def callback(hwnd, message, wparam, lparam):
        if message == 0x0110:  # WM_INITDIALOG
            user.SetFocus(user.GetDlgItem(hwnd, IDNO))
            return 0  # Focus has been set explicitly.
        if message == 0x0111 and wparam in (IDYES, IDNO, IDCANCEL):  # WM_COMMAND / BN_CLICKED
            user.EndDialog(hwnd, wparam)
            return 1
        if message == 0x0010:  # WM_CLOSE
            user.EndDialog(hwnd, IDCANCEL)
            return 1
        return 0

    return dialog(None, ctypes.create_string_buffer(template), None, callback, 0)


def ask_update(current_version, version):
    """Return True only for Yes, False for a version skip, None to defer."""
    try:
        user32 = ctypes.WinDLL("user32")
        with per_monitor_dpi(user32):
            response = _update_dialog(user32, _update_template(current_version, version))
    except (AttributeError, OSError, ctypes.ArgumentError):
        return None
    if response == IDYES:
        return True
    if response == IDNO:
        return False
    return None


def _asset_digest(asset):
    digest = asset.get("digest")
    if digest is None:
        return None
    match = _DIGEST.fullmatch(digest) if isinstance(digest, str) else None
    if not match:
        raise UpdateError("The release asset has an unsupported integrity digest.")
    return match.group(1).lower()


def parse_release(document, current_version):
    """Return a newer stable release, or None for current/older/pre-release data."""
    current = version_tuple(current_version)
    if not isinstance(document, dict):
        raise UpdateError("GitHub returned invalid release metadata.")
    if document.get("draft") or document.get("prerelease"):
        return None
    tag = document.get("tag_name")
    released = version_tuple(tag)
    if released <= current:
        return None
    version = ".".join(map(str, released))
    if tag != "v" + version:
        raise UpdateError("The release tag does not use the expected version format.")
    release_url = REPOSITORY_URL + "/releases/tag/" + tag
    if document.get("html_url") != release_url:
        raise UpdateError("The release is not from the expected project channel.")
    assets = document.get("assets")
    if not isinstance(assets, list):
        raise UpdateError("The release has no usable update assets.")
    selected = []
    for extension, maximum in (("exe", MAX_INSTALLER_BYTES), ("sha256", MAX_CHECKSUM_BYTES)):
        name = f"Forever-AH-Setup-{version}.{extension}"
        matching = [a for a in assets if isinstance(a, dict) and a.get("name") == name]
        if len(matching) != 1:
            raise UpdateError("The release must include one installer and its matching checksum.")
        asset = matching[0]
        url = REPOSITORY_URL + "/releases/download/" + tag + "/" + name
        size = asset.get("size")
        if (asset.get("browser_download_url") != url or asset.get("state", "uploaded") != "uploaded"
                or type(size) is not int or not 0 < size <= maximum):
            raise UpdateError("The release asset URL, state, or size is invalid.")
        selected.append((url, size, _asset_digest(asset)))
    installer, checksum = selected
    return ReleaseInfo(version, installer[0], checksum[0], release_url,
                       installer[1], checksum[1], installer[2], checksum[2])


def _allowed_download_url(url):
    try:
        parts = urllib.parse.urlsplit(url)
        return (parts.scheme == "https" and parts.hostname in DOWNLOAD_HOSTS
                and parts.port in (None, 443) and parts.username is None
                and parts.password is None and not parts.fragment)
    except (ValueError, TypeError):
        return False


class SafeRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, request, fp, code, message, headers, new_url):
        if not _allowed_download_url(new_url):
            raise UpdateError("GitHub redirected the update to an unexpected download host.")
        return super().redirect_request(request, fp, code, message, headers, new_url)


def _retry_delay(headers):
    if not headers:
        return 0
    now = time.time()
    retry = headers.get("Retry-After")
    try:
        delay = int(retry)
    except (TypeError, ValueError):
        try:
            parsed = parsedate_to_datetime(retry)
            if parsed.tzinfo is None:
                parsed = parsed.replace(tzinfo=timezone.utc)
            delay = int(parsed.timestamp() - now)
        except (TypeError, ValueError, OverflowError):
            delay = 0
    if headers.get("X-RateLimit-Remaining") == "0":
        try:
            delay = max(delay, int(float(headers.get("X-RateLimit-Reset")) - now))
        except (TypeError, ValueError, OverflowError):
            pass
    return min(MAX_RETRY_DELAY, max(0, delay))


class GitHubClient:
    def __init__(self, current_version):
        self.user_agent = "ForeverAHUpdater/" + current_version
        self.opener = urllib.request.build_opener(SafeRedirectHandler())

    def fetch(self, url, maximum):
        if not _allowed_download_url(url):
            raise UpdateError("The update URL is not an allowed HTTPS address.")
        request = urllib.request.Request(url, headers={
            "User-Agent": self.user_agent, "Accept": "application/vnd.github+json" if url == LATEST_URL else "application/octet-stream",
        })
        try:
            with self.opener.open(request, timeout=20) as response:
                if not _allowed_download_url(response.geturl()):
                    raise UpdateError("The update download came from an unexpected host.")
                length = response.headers.get("Content-Length")
                if length is not None:
                    try:
                        if int(length) < 0 or int(length) > maximum:
                            raise UpdateError("The update download exceeds its size limit.")
                    except ValueError:
                        raise UpdateError("The update response has an invalid size.") from None
                content = response.read(maximum + 1)
                if len(content) > maximum:
                    raise UpdateError("The update download exceeds its size limit.")
                return content
        except urllib.error.HTTPError as error:
            code, delay = error.code, _retry_delay(error.headers)
            error.close()
            raise UpdateError(f"GitHub update service returned HTTP {code}.", delay) from None
        except (urllib.error.URLError, OSError, http.client.HTTPException):
            raise UpdateError("Could not reach the GitHub update service. Monitoring will continue.") from None

    def latest(self, current_version):
        content = self.fetch(LATEST_URL, MAX_METADATA_BYTES)
        try:
            document = json.loads(content)
        except (ValueError, UnicodeError):
            raise UpdateError("GitHub returned invalid release JSON.") from None
        return parse_release(document, current_version)


def _linked(path):
    if path.is_symlink():
        return True
    try:
        attributes = getattr(path.lstat(), "st_file_attributes", 0)
        return bool(attributes & getattr(stat, "FILE_ATTRIBUTE_REPARSE_POINT", 0))
    except FileNotFoundError:
        return False


def update_path(app_dir, relative=""):
    """Only use ordinary children below this app's updates directory."""
    app_dir = Path(app_dir).resolve(strict=True)
    child = Path(relative)
    if child.is_absolute() or ".." in child.parts:
        raise UpdateError("The update cache path is invalid.")
    root = app_dir / "updates"
    target = root / child
    current = root
    for part in (None, *child.parts):
        if part is not None:
            current = current / part
        if _linked(current):
            raise UpdateError("Linked update-cache paths are not supported.")
    if not target.resolve().is_relative_to(root.resolve()):
        raise UpdateError("The update cache escaped its app directory.")
    return target


def _atomic_write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(prefix=".update-", suffix=".tmp", dir=path.parent)
    try:
        with os.fdopen(descriptor, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        try:
            os.unlink(temporary)
        except FileNotFoundError:
            pass


def prepare_update(app_dir, release, client):
    """Verify expected release assets and stage an installer; never execute it."""
    version_tuple(release.version)
    name = f"Forever-AH-Setup-{release.version}.exe"
    checksum = client.fetch(release.checksum_url, MAX_CHECKSUM_BYTES)
    if len(checksum) != release.checksum_size:
        raise UpdateError("The release checksum download is incomplete.")
    if release.checksum_digest and hashlib.sha256(checksum).hexdigest() != release.checksum_digest:
        raise UpdateError("The checksum file does not match GitHub's asset digest.")
    try:
        line = checksum.decode("utf-8-sig").strip()
    except UnicodeError:
        raise UpdateError("The release checksum is not valid text.") from None
    match = re.fullmatch(r"([a-fA-F0-9]{64})[ \t]+\*?" + re.escape(name), line)
    if not match:
        raise UpdateError("The release checksum is missing or names a different installer.")
    expected = match.group(1).lower()
    if release.installer_digest and expected != release.installer_digest:
        raise UpdateError("GitHub's installer digest and the release checksum disagree.")
    destination = update_path(app_dir, release.version + "/" + name)
    if destination.is_file():
        if destination.stat().st_size == release.installer_size:
            cached = destination.read_bytes()
            if cached.startswith(b"MZ") and hashlib.sha256(cached).hexdigest() == expected:
                return UpdateInfo(release.version, destination, expected, release.release_url)
    content = client.fetch(release.installer_url, MAX_INSTALLER_BYTES)
    if len(content) != release.installer_size or not content.startswith(b"MZ"):
        raise UpdateError("The downloaded installer is incomplete or invalid.")
    if hashlib.sha256(content).hexdigest() != expected:
        raise UpdateError("The downloaded installer failed checksum verification.")
    # Validate the target again after the network operations and before writing.
    destination = update_path(app_dir, release.version + "/" + name)
    _atomic_write(destination, content)
    return UpdateInfo(release.version, destination, expected, release.release_url)


class UpdateManager:
    """Background update checks with persisted opt-out and bounded backoff.

    poll() never waits for a network operation or a decision. It returns one
    UpdateInfo for the caller to hand off after stopping the monitor safely.
    check_now(prepare=False) supports an explicit check without a download.
    """

    def __init__(self, app_dir, current_version, logger, data_dir=None):
        self.app_dir = Path(app_dir).resolve(strict=True)
        self.current_version = current_version
        version_tuple(current_version)
        self.logger = logger
        self.client = GitHubClient(current_version)
        self._lock = threading.Lock()
        self._operation = threading.Lock()
        self._thread = None
        self._closed = False
        self._pending = None
        self.last_error = None
        self.deferred = False
        self.state = {"schema": 1, "enabled": True, "next_check_at": 0}
        try:
            path = update_path(self.app_dir, "state.json")
            if path.exists():
                if path.stat().st_size > 16384:
                    raise ValueError()
                saved = json.loads(path.read_text(encoding="utf-8"))
                if not isinstance(saved, dict) or saved.get("schema") != 1 or type(saved.get("enabled")) is not bool:
                    raise ValueError()
                next_check = saved.get("next_check_at", 0)
                if type(next_check) not in (int, float) or not 0 <= next_check <= time.time() + MAX_RETRY_DELAY:
                    next_check = 0
                self.state.update(enabled=saved["enabled"], next_check_at=next_check)
                if "skipped_version" in saved:
                    version_tuple(saved["skipped_version"])
                    self.state["skipped_version"] = saved["skipped_version"]
        except (OSError, ValueError, UnicodeError, UpdateError):
            self.state["enabled"] = False
            self.last_error = "Update settings could not be read; automatic checks are disabled until re-enabled."
            self.logger.warning("UPDATE | %s", self.last_error)

    @property
    def enabled(self):
        with self._lock:
            return self.state["enabled"]

    def _save_state(self):
        path = update_path(self.app_dir, "state.json")
        content = (json.dumps(self.state, sort_keys=True, allow_nan=False) + "\n").encode("utf-8")
        _atomic_write(path, content)

    def set_enabled(self, enabled):
        if type(enabled) is not bool:
            raise ValueError("enabled must be a boolean")
        with self._lock:
            self.state["enabled"] = enabled
            self.state["next_check_at"] = 0 if enabled else self.state["next_check_at"]
            if not enabled:
                self._pending = None
            self._save_state()

    def _approve(self, version, force):
        with self._lock:
            if self._closed or (not force and not self.state["enabled"]):
                return False
            if not force and self.state.get("skipped_version") == version:
                return False
        self.logger.info("UPDATE | Version %s available. Waiting for permission to download and install.", version)
        decision = ask_update(self.current_version, version)
        with self._lock:
            if self._closed or (not force and not self.state["enabled"]):
                return False
            if decision is True:
                return True
            self.deferred = True
            self.state["next_check_at"] = time.time() + CHECK_INTERVAL
            if decision is False:
                self.state["skipped_version"] = version
            elif self.state.get("skipped_version") == version:
                del self.state["skipped_version"]
            self._save_state()
            if decision is False:
                self.logger.info("UPDATE | Version %s skipped. Press U in the monitor to reconsider.", version)
            else:
                self.logger.info("UPDATE | Version %s postponed. No update was installed.", version)
            return False

    def check_now(self, prepare=True, force=True):
        """Manual requests bypass scheduling and skips, never permission."""
        with self._operation:
            now = time.time()
            with self._lock:
                if self._closed or (not force and not self.state["enabled"]):
                    return None
                self.last_error = None
                self.deferred = False
                self.state["last_check_at"] = now
                self.state["next_check_at"] = now + CHECK_INTERVAL
                try:
                    self._save_state()
                except (OSError, ValueError, UpdateError):
                    # Do not keep attempting automatic checks if backoff cannot
                    # be persisted across application restarts.
                    self.last_error = "Could not save update settings; update check skipped."
                    self.logger.warning("UPDATE | %s", self.last_error)
                    return None
            try:
                release = self.client.latest(self.current_version)
                if release is None or not prepare:
                    return release
                if not force and self._recent_failure(release.version):
                    return None
                if not self._approve(release.version, force):
                    return None
                result = prepare_update(self.app_dir, release, self.client)
                with self._lock:
                    if self._closed or (not force and not self.state["enabled"]):
                        return None
                self.logger.info("UPDATE | Version %s downloaded and verified; ready to install.", result.version)
                return replace(result, approved_version=release.version)
            except (UpdateError, OSError, ValueError) as error:
                safe_message = str(error) if isinstance(error, UpdateError) else "Could not stage the update; monitoring will continue."
                with self._lock:
                    self.last_error = safe_message
                    self.state["next_check_at"] = time.time() + max(ERROR_INTERVAL, getattr(error, "retry_after", 0))
                    try:
                        self._save_state()
                    except (OSError, ValueError, UpdateError):
                        self.state["enabled"] = False
                self.logger.warning("UPDATE | %s", safe_message)
                return None

    def _recent_failure(self, version):
        path = update_path(self.app_dir, "result.json")
        if not path.is_file():
            return False
        if path.stat().st_size > 16384:
            raise UpdateError("The previous update result is invalid; automatic installation skipped.")
        try:
            result = json.loads(path.read_text(encoding="utf-8-sig"))
            return (result.get("status") == "failed" and result.get("version") == version
                    and time.time() - float(result["finished_at"]) < MAX_RETRY_DELAY)
        except (ValueError, KeyError, TypeError, AttributeError):
            raise UpdateError("The previous update result is invalid; automatic installation skipped.") from None

    def _background_check(self, force):
        if force:
            self.logger.info("UPDATE | Checking GitHub for updates (installed: %s)...", self.current_version)
        result = self.check_now(force=force)
        with self._lock:
            if self._closed:
                return
            if isinstance(result, UpdateInfo) and (force or self.state["enabled"]):
                self._pending = result
            elif force and not self.last_error and not self.deferred:
                self.logger.info("UPDATE | Version %s is up to date.", self.current_version)

    def poll(self, *, force=False):
        """Return an approved update or start a single scheduled or user-requested check."""
        with self._lock:
            if self._closed:
                return None
            if self._pending is not None:
                ready, self._pending = self._pending, None
                return ready
            if self._thread is not None and self._thread.is_alive():
                if force:
                    self.logger.info("UPDATE | An update check is already in progress.")
                return None
            if not force and (not self.state["enabled"] or time.time() < self.state["next_check_at"]):
                return None
            self._thread = threading.Thread(target=self._background_check, args=(force,),
                                            name="ForeverAH-update-check", daemon=True)
            # Set an in-memory deadline before scheduling so repeated poll calls
            # cannot start duplicate checks before the worker gets CPU time.
            self.state["next_check_at"] = time.time() + CHECK_INTERVAL
            try:
                self._thread.start()
            except RuntimeError:
                self._thread = None
                self.state["next_check_at"] = time.time() + ERROR_INTERVAL
                self.last_error = "Could not start the background update check."
                self.logger.warning("UPDATE | %s", self.last_error)
            return None

    def close(self):
        with self._lock:
            self._closed = True
            self._pending = None
