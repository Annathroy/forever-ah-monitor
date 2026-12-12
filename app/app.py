"""Local WoW Forever EU PvP Alliance snapshot monitor. Python 3.11+, stdlib only."""
from __future__ import annotations

import argparse
import base64
from collections import Counter, defaultdict
import ctypes
from ctypes import wintypes
from datetime import datetime, timedelta, timezone
import getpass
import hashlib
import http.client
from itertools import groupby
import json
import logging
from logging.handlers import RotatingFileHandler
import os
from pathlib import Path
import ssl
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

from price_export import PriceExportError, write_price_export
from version import APP_VERSION
from updater import UpdateError, UpdateManager
from update_handoff import UPDATE_EXIT, handoff, installed_app, report_result

APP_DIR = Path(__file__).resolve().parent
TARGET = {"game": "forever", "region": "eu", "ruleset": 1, "house": 110}
NAMESPACE = "dynamic-forever-eu"
BASE_URL = "https://eu.api.blizzard.com"
TOKEN_URL = "https://oauth.battle.net/token"
FEED_PATHS = {
    "auctions": "/data/wow/ruleset/1/auctions/110",
    "commodities": "/data/wow/ruleset/1/auctions/110/commodities",
}
POLL_INTERVAL = 60
DEFAULT_ADDONS_ROOT = Path(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)")) / "World of Warcraft" / "_forever_" / "Interface" / "AddOns"
MAX_RESPONSE_BYTES = 128 * 1024 * 1024
USER_AGENT = f"ForeverAHMonitor/{APP_VERSION} (local Windows app)"


class MonitorError(Exception):
    """An error safe to display without exposing credentials or response bodies."""


def utc_now():
    return datetime.now(timezone.utc)


def utc_text(value=None):
    return (value or utc_now()).isoformat(timespec="seconds")


def display_time(value):
    if isinstance(value, str):
        value = datetime.fromisoformat(value)
    return value.astimezone().isoformat(sep=" ", timespec="seconds")


def atomic_json(path, value):
    """Write in the destination directory and replace, so readers never see half a file."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(prefix=path.name + ".", suffix=".tmp", dir=path.parent)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8", newline="\n") as stream:
            json.dump(value, stream, ensure_ascii=False, sort_keys=True, separators=(",", ":"), allow_nan=False)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def read_json(path):
    try:
        with Path(path).open(encoding="utf-8") as stream:
            return json.load(stream)
    except (ValueError, UnicodeError) as error:
        raise MonitorError(f"Invalid JSON in {Path(path).name}; file preserved for inspection.") from error


def protect_secret(raw, decrypt=False):
    """Windows DPAPI, bound to this Windows user. No plaintext on disk."""
    if os.name != "nt":
        raise MonitorError("Saved credentials need Windows. Use the two BLIZZARD environment variables on other systems.")

    class Blob(ctypes.Structure):
        _fields_ = [("cbData", wintypes.DWORD), ("pbData", ctypes.POINTER(ctypes.c_ubyte))]

    buffer = ctypes.create_string_buffer(raw)
    source = Blob(len(raw), ctypes.cast(buffer, ctypes.POINTER(ctypes.c_ubyte)))
    result = Blob()
    crypt = ctypes.WinDLL("crypt32", use_last_error=True)
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.LocalFree.argtypes = [ctypes.c_void_p]
    kernel.LocalFree.restype = ctypes.c_void_p
    function = crypt.CryptUnprotectData if decrypt else crypt.CryptProtectData
    function.restype = wintypes.BOOL
    function.argtypes = [ctypes.POINTER(Blob), ctypes.c_void_p, ctypes.c_void_p,
                         ctypes.c_void_p, ctypes.c_void_p, wintypes.DWORD, ctypes.POINTER(Blob)]
    # CRYPTPROTECT_UI_FORBIDDEN: fail instead of spawning a Windows credential dialog.
    if not function(ctypes.byref(source), None, None, None, None, 1, ctypes.byref(result)):
        raise MonitorError("Windows could not unlock/save credentials. Run setup.cmd using this Windows account.")
    try:
        return ctypes.string_at(result.pbData, result.cbData)
    finally:
        kernel.LocalFree(ctypes.cast(result.pbData, ctypes.c_void_p))


def load_credentials(config_path):
    client_id = os.environ.get("BLIZZARD_CLIENT_ID", "").strip()
    secret = os.environ.get("BLIZZARD_CLIENT_SECRET", "").strip()
    if client_id or secret:
        if not (client_id and secret):
            raise MonitorError("Set both BLIZZARD_CLIENT_ID and BLIZZARD_CLIENT_SECRET, or clear both and run setup.cmd.")
        return client_id, secret
    if not Path(config_path).exists():
        raise MonitorError("Credentials are not configured. Run setup.cmd first, then start.cmd.")
    try:
        config = read_json(config_path)
        if config["schema"] != 1:
            raise ValueError()
        decoded = protect_secret(base64.b64decode(config["credentials_dpapi"], validate=True), decrypt=True)
        credentials = json.loads(decoded.decode("utf-8"))
        client_id, secret = credentials["client_id"], credentials["client_secret"]
        if not isinstance(client_id, str) or not isinstance(secret, str) or not client_id or not secret:
            raise ValueError()
        return client_id, secret
    except (ValueError, KeyError, TypeError, UnicodeError) as error:
        raise MonitorError("Saved credentials are invalid. Run setup.cmd to replace them.") from error


def setup_credentials(config_path):
    if not sys.stdin.isatty():
        raise MonitorError("Setup needs an interactive CMD window. Double-click setup.cmd and enter credentials there.")
    print("Forever AH Monitor - local credential setup")
    print("Create a free client at https://community.developer.battle.net/access/clients")
    print("Both entries are hidden. Paste each value, then press Enter.")
    client_id = getpass.getpass("Client ID: ").strip()
    secret = getpass.getpass("Client Secret: ").strip()
    if not client_id or not secret:
        raise MonitorError("Both values are required; existing settings were kept.")
    print("Checking credentials with Blizzard...")
    ApiClient(client_id, secret).access_token()
    encrypted = protect_secret(json.dumps({"client_id": client_id, "client_secret": secret}).encode("utf-8"))
    atomic_json(config_path, {"schema": 1, "credentials_dpapi": base64.b64encode(encrypted).decode("ascii")})
    print("Credentials verified and saved for this Windows user. Run start.cmd to begin.")


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        # Never forward a bearer token or client credentials to a redirected host.
        return None


def retry_after_seconds(headers):
    value = headers.get("Retry-After", "")
    try:
        return max(0, int(value))
    except (TypeError, ValueError):
        try:
            from email.utils import parsedate_to_datetime
            deadline = parsedate_to_datetime(value)
            return max(0, int((deadline - utc_now()).total_seconds()) + 1)
        except (TypeError, ValueError, OverflowError):
            return 0


class ApiClient:
    def __init__(self, client_id, secret, opener=None):
        self.client_id = client_id
        self.secret = secret
        self.opener = opener or urllib.request.build_opener(
            NoRedirect(), urllib.request.HTTPSHandler(context=ssl.create_default_context()))
        self.token = None
        self.token_deadline = 0.0
        self.retry_after = 0

    def request_json(self, url, headers, data=None):
        headers = {"Accept": "application/json", "User-Agent": USER_AGENT, **headers}
        request = urllib.request.Request(url, data=data, headers=headers)
        try:
            with self.opener.open(request, timeout=60) as response:
                payload = response.read(MAX_RESPONSE_BYTES + 1)
                if len(payload) > MAX_RESPONSE_BYTES:
                    raise MonitorError("Blizzard response exceeded the size limit; previous snapshot kept.")
                try:
                    document = json.loads(payload)
                except (ValueError, UnicodeError) as error:
                    raise MonitorError("Blizzard returned invalid JSON; previous snapshot kept.") from error
                return document, dict(response.headers)
        except urllib.error.HTTPError:
            raise
        except (urllib.error.URLError, TimeoutError, OSError, http.client.HTTPException) as error:
            raise MonitorError("Could not reach Blizzard (network, TLS, or timeout error).") from error

    def access_token(self):
        if self.token and time.monotonic() < self.token_deadline:
            return self.token
        authorization = base64.b64encode(f"{self.client_id}:{self.secret}".encode("utf-8")).decode("ascii")
        try:
            data, _ = self.request_json(TOKEN_URL, {
                "Authorization": "Basic " + authorization,
                "Content-Type": "application/x-www-form-urlencoded",
            }, data=b"grant_type=client_credentials")
        except urllib.error.HTTPError as error:
            self.retry_after = max(self.retry_after, retry_after_seconds(error.headers))
            code = error.code
            error.close()
            if code in (400, 401, 403):
                raise MonitorError(f"Blizzard rejected the client credentials (HTTP {code}). Run setup.cmd to check them.") from None
            raise MonitorError(f"Blizzard authentication unavailable (HTTP {code}).") from None
        try:
            token = data["access_token"]
            lifetime = int(data["expires_in"])
            if not isinstance(token, str) or not token or lifetime <= 0:
                raise ValueError()
        except (KeyError, TypeError, ValueError) as error:
            raise MonitorError("Blizzard returned an invalid token response.") from error
        self.token = token
        self.token_deadline = time.monotonic() + max(0, lifetime - 60)
        return token

    def fetch_feed(self, name, cached=None):
        query = urllib.parse.urlencode({"namespace": NAMESPACE, "locale": "en_GB"})
        url = BASE_URL + FEED_PATHS[name] + "?" + query
        for attempt in range(2):
            headers = {"Authorization": "Bearer " + self.access_token()}
            if cached:
                if cached.get("etag"):
                    headers["If-None-Match"] = cached["etag"]
                elif cached.get("last_modified"):
                    headers["If-Modified-Since"] = cached["last_modified"]
            try:
                document, response_headers = self.request_json(url, headers)
            except urllib.error.HTTPError as error:
                code = error.code
                self.retry_after = max(self.retry_after, retry_after_seconds(error.headers))
                error.close()
                if code == 304 and cached is not None:
                    return dict(cached)
                if code == 401 and attempt == 0:
                    self.token = None
                    continue
                if code == 404:
                    raise MonitorError(f"{name}: Blizzard returned HTTP 404. The Forever endpoint or house mapping needs verification.") from None
                if code in (401, 403):
                    raise MonitorError(f"{name}: Blizzard denied API access (HTTP {code}). Check credentials and Forever API availability.") from None
                raise MonitorError(f"{name}: Blizzard returned HTTP {code}; previous snapshot kept.") from None
            records = normalize_records(document, name)
            response_headers = {key.lower(): value for key, value in response_headers.items()}
            return {"auctions": records, "etag": response_headers.get("etag"),
                    "last_modified": response_headers.get("last-modified"),
                    "duplicate_rows_removed": len(document["auctions"]) - len(records),
                    "repeated_ids": sum(count > 1 for count in Counter(row["id"] for row in records).values())}
        raise MonitorError("Unable to authenticate to Blizzard.")


def normalize_records(document, name):
    if not isinstance(document, dict) or not isinstance(document.get("auctions"), list):
        raise MonitorError(f"{name}: response has no auctions list; previous snapshot kept.")
    if name == "auctions" and "id" in document and document["id"] != TARGET["house"]:
        raise MonitorError("Blizzard returned a different auction house; previous snapshot kept.")
    records = document["auctions"]
    for record in records:
        if not isinstance(record, dict) or type(record.get("id")) is not int or record["id"] < 0:
            raise MonitorError(f"{name}: invalid auction record; previous snapshot kept.")
        if not isinstance(record.get("item"), dict) or type(record["item"].get("id")) is not int:
            raise MonitorError(f"{name}: invalid item record; previous snapshot kept.")
        if type(record.get("quantity")) is not int or record["quantity"] < 1:
            raise MonitorError(f"{name}: invalid auction quantity; previous snapshot kept.")
        for field in ("bid", "buyout", "unit_price"):
            if field in record and (type(record[field]) is not int or record[field] < 0):
                raise MonitorError(f"{name}: invalid price; previous snapshot kept.")
    try:
        json.dumps(records, allow_nan=False)
    except (ValueError, TypeError) as error:
        raise MonitorError(f"{name}: invalid record values; previous snapshot kept.") from error
    # Blizzard occasionally publishes the same ID twice, including different
    # bid values. Drop only identical copies; retain every distinct published
    # record without guessing which version is newer. Sort ties canonically so
    # changing transport order does not look like a market change.
    result = []
    for _, grouped in groupby(sorted(records, key=lambda record: record["id"]), key=lambda record: record["id"]):
        rows = list(grouped)
        if len(rows) == 1:
            result.append(rows[0])
        else:
            unique = {record_key(row): row for row in rows}
            result.extend(unique[key] for key in sorted(unique))
    return result


def record_key(record):
    return json.dumps(record, sort_keys=True, separators=(",", ":"), allow_nan=False)


def fingerprint(feeds):
    content = {name: feeds[name]["auctions"] for name in FEED_PATHS}
    return hashlib.sha256(json.dumps(content, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()).hexdigest()


def compare_feeds(previous, current):
    summaries = {}
    for name in FEED_PATHS:
        old, new = defaultdict(list), defaultdict(list)
        for row in previous[name]["auctions"]:
            old[row["id"]].append(row)
        for row in current[name]["auctions"]:
            new[row["id"]].append(row)
        added = sum(len(new[key]) for key in new.keys() - old.keys())
        removed = sum(len(old[key]) for key in old.keys() - new.keys())
        changed = 0
        fields = Counter()
        for key in old.keys() & new.keys():
            before, after = old[key], new[key]
            if before == after:
                continue
            if len(before) != 1 or len(after) != 1:
                old_records = {record_key(row): row for row in before}
                new_records = {record_key(row): row for row in after}
                before = [old_records[value] for value in sorted(old_records.keys() - new_records.keys())]
                after = [new_records[value] for value in sorted(new_records.keys() - old_records.keys())]
            paired = min(len(before), len(after))
            changed += paired
            added += len(after) - paired
            removed += len(before) - paired
            for left, right in zip(before, after):
                for field in left.keys() | right.keys():
                    if field not in left or field not in right or left[field] != right[field]:
                        fields[field] += 1
        summaries[name] = {"added": added, "removed": removed,
                           "changed": changed, "fields": dict(sorted(fields.items()))}
    return summaries


def load_snapshot(path):
    if not Path(path).exists():
        return None
    snapshot = read_json(path)
    try:
        if snapshot["schema"] != 1 or snapshot["target"] != TARGET:
            raise ValueError()
        datetime.fromisoformat(snapshot["checked_at"])
        for name in FEED_PATHS:
            feed = snapshot["feeds"][name]
            feed["auctions"] = normalize_records({"auctions": feed["auctions"]}, name)
            for field in ("etag", "last_modified"):
                if feed.get(field) is not None and (not isinstance(feed[field], str) or "\r" in feed[field] or "\n" in feed[field]):
                    raise ValueError()
        if snapshot["fingerprint"] != fingerprint(snapshot["feeds"]):
            raise ValueError()
    except (KeyError, TypeError, ValueError) as error:
        raise MonitorError("Saved snapshot is invalid or for another target; preserved. Use a new --data-dir or restore the file.") from error
    return snapshot


def atomic_text(path, text):
    path = Path(path)
    descriptor, temporary = tempfile.mkstemp(prefix=path.name + ".", suffix=".tmp", dir=path.parent)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8", newline="\n") as stream:
            stream.write(text)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def load_addon_destination():
    path = APP_DIR / "addon.json"
    if not path.exists():
        return None
    config = read_json(path)
    try:
        destination = Path(config["addon_dir"])
        if config["schema"] != 1 or not destination.is_absolute() or destination.name != "ForeverAH":
            raise ValueError()
        return destination
    except (KeyError, TypeError, ValueError) as error:
        raise MonitorError('Invalid addon.json. Run install-addon.cmd "path\\_forever_\\Interface\\AddOns" to select the correct folder again.') from error


def install_addon(addons_root, data_dir):
    addons_root = Path(addons_root).resolve(strict=True)
    if not (addons_root.is_dir() and addons_root.name.lower() == "addons"
            and addons_root.parent.name.lower() == "interface"
            and addons_root.parent.parent.name.lower() == "_forever_"):
        raise MonitorError("Choose the _forever_\\Interface\\AddOns folder for your WoW installation.")
    source = APP_DIR / "addon" / "ForeverAH"
    names = ("ForeverAH.toc", "Data.lua", "Tooltip.lua")
    if not all((source / name).is_file() for name in names):
        raise MonitorError("Addon source files are missing. Restore the complete app folder.")
    destination = addons_root / "ForeverAH"
    marker = destination / ".forever-ah-monitor"
    if destination.exists() and not marker.is_file():
        raise MonitorError("An unrelated ForeverAH folder already exists. Move it aside before installing this addon.")
    destination.mkdir(exist_ok=True)
    atomic_text(marker, "Forever AH Monitor addon; schema=1\n")
    for name in names:
        # Preserve a good price database when reinstalling code without a local snapshot.
        if name != "Data.lua" or not (destination / name).exists():
            atomic_text(destination / name, (source / name).read_text(encoding="utf-8"))
    snapshot = load_snapshot(Path(data_dir) / "latest.json")
    if snapshot:
        result = write_price_export(snapshot, destination)
        print(f"Exported prices for {result['items']:,} items from the saved AH snapshot.")
    else:
        print("No snapshot yet. Prices will be exported after the monitor's next successful check.")
    atomic_json(APP_DIR / "addon.json", {"schema": 1, "addon_dir": str(destination)})
    print("Installed: " + str(destination))
    print("Enable Forever AH in WoW's AddOns list. Restart WoW once if the new addon is not listed.")
    print("After later price updates, use /reload in game. Use /fah to check the loaded data.")


class LocalFormatter(logging.Formatter):
    def formatTime(self, record, datefmt=None):
        return display_time(datetime.fromtimestamp(record.created, timezone.utc))


def make_logger(data_dir):
    Path(data_dir).mkdir(parents=True, exist_ok=True)
    logger = logging.getLogger("forever-ah")
    logger.setLevel(logging.INFO)
    logger.propagate = False
    for handler in logger.handlers[:]:
        handler.close()
        logger.removeHandler(handler)
    formatter = LocalFormatter("[%(asctime)s] %(message)s")
    stream = logging.StreamHandler(sys.stdout)
    stream.setFormatter(formatter)
    file = RotatingFileHandler(Path(data_dir) / "monitor.log", maxBytes=2 * 1024 * 1024, backupCount=3, encoding="utf-8", delay=True)
    file.setFormatter(formatter)
    # Routine checks/errors remain visible in CMD and status.json. Only new
    # auction versions append to the persistent change log.
    file.addFilter(lambda record: getattr(record, "persist", False))
    logger.addHandler(stream)
    logger.addHandler(file)
    return logger


class InstanceLock:
    def __init__(self, data_dir):
        self.path = Path(data_dir) / "monitor.lock"
        self.stream = None

    def __enter__(self):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.stream = self.path.open("a+b")
        self.stream.seek(0, os.SEEK_END)
        if self.stream.tell() == 0:
            self.stream.write(b"0")
            self.stream.flush()
        self.stream.seek(0)
        try:
            if os.name == "nt":
                import msvcrt
                msvcrt.locking(self.stream.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                import fcntl
                fcntl.flock(self.stream.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError as error:
            self.stream.close()
            raise MonitorError("A monitor is already running for this data folder. Use its window or stop it first.") from error
        return self

    def __exit__(self, *args):
        if self.stream:
            self.stream.close()


class Monitor:
    def __init__(self, client, data_dir, logger, addon_dir=None, notifier=None):
        self.client = client
        self.data_dir = Path(data_dir)
        self.logger = logger
        self.previous = load_snapshot(self.data_dir / "latest.json")
        self.cached_feeds = self.previous["feeds"] if self.previous else None
        self.last_success = self.previous["checked_at"] if self.previous else None
        self.addon_dir = Path(addon_dir) if addon_dir else None
        self.notifier = notifier

    def check_once(self, schedule=True):
        self.logger.info("FETCH | WoW Forever / EU / PvP / Alliance | house 110")
        self.client.retry_after = 0
        try:
            feeds = {}
            for name in FEED_PATHS:
                cached = self.cached_feeds[name] if self.cached_feeds else None
                feeds[name] = self.client.fetch_feed(name, cached)
            digest = fingerprint(feeds)
            result = "BASELINE" if self.previous is None else (
                "UNCHANGED" if digest == self.previous["fingerprint"] else "CHANGED")
            changes = compare_feeds(self.previous["feeds"], feeds) if self.previous else None
            checked = utc_now()
            interval = POLL_INTERVAL
            data_changed = result != "UNCHANGED"
            if data_changed:
                snapshot = {"schema": 1, "target": TARGET, "checked_at": utc_text(checked),
                            "fingerprint": digest, "feeds": feeds}
                if self.previous:
                    atomic_json(self.data_dir / "previous.json", self.previous)
                # Commit only after BOTH feeds have succeeded and validated.
                atomic_json(self.data_dir / "latest.json", snapshot)
                self.previous = snapshot
            # Keep conditional request headers fresh without rewriting a
            # snapshot merely because its response metadata/check time changed.
            self.cached_feeds = feeds
            self.last_success = utc_text(checked)
            counts = {name: len(feeds[name]["auctions"]) for name in FEED_PATHS}
            self.logger.info("%s | %s listings | %s commodity listings", result, f"{counts['auctions']:,}", f"{counts['commodities']:,}", extra={"persist": data_changed})
            if result == "CHANGED":
                for name, summary in changes.items():
                    self.logger.info("  %s: +%s added, -%s removed, %s changed%s", name, summary["added"],
                                     summary["removed"], summary["changed"],
                                     " | fields: " + ", ".join(f"{key}={value}" for key, value in summary["fields"].items()) if summary["fields"] else "", extra={"persist": True})
            if data_changed:
                for name, feed in feeds.items():
                    self.logger.info("  %s | Blizzard Last-Modified: %s", name, feed.get("last_modified") or "not supplied", extra={"persist": True})
                    if feed.get("duplicate_rows_removed") or feed.get("repeated_ids"):
                        self.logger.info("SOURCE NOTE | %s: %s identical duplicate rows ignored; %s repeated IDs with distinct records retained",
                                         name, feed.get("duplicate_rows_removed", 0), feed.get("repeated_ids", 0), extra={"persist": True})
            state = {"result": result, "checked_at": utc_text(checked), "last_success": self.last_success,
                     "snapshot_at": self.previous["checked_at"],
                     "interval_seconds": interval, "counts": counts, "changes": changes}
            if self.addon_dir:
                try:
                    # The committed snapshot retains its time on unchanged
                    # checks. Export is idempotent and can retry a failed write.
                    exported = write_price_export(self.previous, self.addon_dir)
                    state["addon"] = {"result": "UPDATED" if exported["changed"] else "UNCHANGED", **exported}
                    if exported["changed"]:
                        self.logger.info("ADDON | %s item prices ready | /reload in WoW to load current export", f"{exported['items']:,}", extra={"persist": True})
                        if self.notifier:
                            try:
                                queued = bool(self.notifier.notify_changed(exported["items"]))
                            except Exception:
                                queued = False
                            state["notification"] = "QUEUED" if queued else "UNAVAILABLE"
                            if not queued:
                                self.logger.warning("NOTICE | Windows alert unavailable; use /reload in WoW to load the updated prices.")
                except (PriceExportError, OSError):
                    # Download success remains success; do not corrupt good prices on export failure.
                    state["addon"] = {"result": "ERROR", "error": "Could not export addon prices. Check install-addon.cmd and folder permissions."}
                    self.logger.error("ADDON ERROR | Could not export prices; existing addon data kept. Check folder permissions or run install-addon.cmd.")
        except (MonitorError, OSError) as error:
            interval = max(POLL_INTERVAL, self.client.retry_after)
            message = str(error) if isinstance(error, MonitorError) else "Could not save/read local data. Check disk space and folder permissions."
            self.logger.error("ERROR | %s", message)
            state = {"result": "ERROR", "checked_at": utc_text(), "interval_seconds": interval,
                     "last_success": self.last_success,
                     "snapshot_at": self.previous["checked_at"] if self.previous else None, "error": message}
        state["next_check_at"] = utc_text(utc_now() + timedelta(seconds=interval)) if schedule else None
        try:
            atomic_json(self.data_dir / "status.json", state)
        except OSError:
            self.logger.error("Could not save status.json. Check disk space and folder permissions.")
        if schedule:
            self.logger.info("NEXT | %s | in %s minutes", display_time(state["next_check_at"]), f"{interval / 60:g}")
        else:
            self.logger.info("NEXT | suggested interval: %s minutes | one-check mode; no check scheduled", f"{interval / 60:g}")
        return state


def show_status(data_dir):
    path = Path(data_dir) / "status.json"
    if not path.exists():
        print("No checks recorded yet. Run setup.cmd, then start.cmd.")
        return
    status = read_json(path)
    print("WoW Forever / EU / PvP / Alliance | last recorded check")
    print(json.dumps(status, indent=2, ensure_ascii=False))
    print("The recorded next time is a schedule, not proof that the monitor is currently running.")


def update_shortcut():
    """Return a nonblocking U-key reader only for an interactive Windows console."""
    if os.name != "nt" or sys.stdin is None or not sys.stdin.isatty():
        return None
    import msvcrt

    last_press = None

    def pressed():
        nonlocal last_press
        requested = False
        try:
            for _ in range(64):
                if not msvcrt.kbhit():
                    break
                key = msvcrt.getwch()
                if key in ("\x00", "\xe0"):
                    if msvcrt.kbhit():
                        msvcrt.getwch()
                elif key in ("u", "U"):
                    requested = True
        except OSError:
            return False
        if not requested:
            return False
        now = time.monotonic()
        repeated = last_press is not None and now - last_press < 1.0
        last_press = now
        return not repeated

    return pressed


def main(argv=None):
    parser = argparse.ArgumentParser(description="WoW Forever EU PvP Alliance AH monitor (house 110).")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--setup", action="store_true", help="enter and verify API credentials locally")
    mode.add_argument("--once", action="store_true", help="fetch once and exit; do not schedule another check")
    mode.add_argument("--status", action="store_true", help="show last recorded result without making an API call")
    mode.add_argument("--install-addon", type=Path, nargs="?", const=True, metavar="ADDONS_FOLDER", help="install/update Forever AH; omit folder to reuse the saved WoW location")
    mode.add_argument("--export-addon", action="store_true", help="export the saved snapshot to the installed addon without an API call")
    mode.add_argument("--check-update", action="store_true", help="check GitHub for a new stable version without installing")
    mode.add_argument("--update", action="store_true", help="ask to install a newer GitHub release now (stop the running monitor first)")
    mode.add_argument("--auto-update", choices=("on", "off", "status"), help="enable, disable, or show automatic software update checks")
    parser.add_argument("--version", action="version", version=APP_VERSION)
    parser.add_argument("--data-dir", type=Path, default=APP_DIR / "data", help="snapshot/log directory (default: app's data folder)")
    args = parser.parse_args(argv)
    notifier = None
    updates = None
    try:
        if args.auto_update or args.check_update or args.update:
            logger = make_logger(args.data_dir)
            updates = UpdateManager(APP_DIR, APP_VERSION, logger)
            if args.auto_update:
                if args.auto_update != "status":
                    with InstanceLock(APP_DIR):
                        updates.set_enabled(args.auto_update == "on")
                print("Automatic software update checks: " + ("ON" if updates.enabled else "OFF"))
                return 0
            if args.check_update:
                release = updates.check_now(prepare=False)
                if updates.last_error:
                    return 1
                print(f"Version {release.version} is available: {release.release_url}" if release else f"Version {APP_VERSION} is up to date.")
                return 0
            if not installed_app(APP_DIR):
                raise UpdateError("Run the latest Windows installer once to enable app/addon updates.")
            with InstanceLock(APP_DIR), InstanceLock(args.data_dir):
                release = updates.check_now()
                if updates.last_error:
                    return 1
                if updates.deferred:
                    return 0
                if release:
                    handoff(APP_DIR, release, load_addon_destination(), args.data_dir)
                    logger.info("UPDATE | Installing %s; the monitor will restart automatically.", release.version)
                    return UPDATE_EXIT
                print(f"Version {APP_VERSION} is up to date.")
                return 0
        if args.setup:
            setup_credentials(APP_DIR / "config.json")
            return 0
        if args.status:
            show_status(args.data_dir)
            return 0
        if args.install_addon is not None:
            addons_root = args.install_addon
            if addons_root is True:
                saved_destination = load_addon_destination()
                if saved_destination is not None:
                    addons_root = saved_destination.parent
                elif DEFAULT_ADDONS_ROOT.is_dir():
                    addons_root = DEFAULT_ADDONS_ROOT
                else:
                    raise MonitorError('No saved WoW folder was found. Run the installer, or run install-addon.cmd "path\\_forever_\\Interface\\AddOns" with your game folder.')
            install_addon(addons_root, args.data_dir)
            return 0
        if args.export_addon:
            destination = load_addon_destination()
            if not destination:
                raise MonitorError("Run install-addon.cmd first.")
            snapshot = load_snapshot(args.data_dir / "latest.json")
            if not snapshot:
                raise MonitorError("No saved snapshot yet. Run start.cmd to fetch one first.")
            exported = write_price_export(snapshot, destination)
            print(f"Exported {exported['items']:,} item prices. Use /reload in WoW to load them.")
            return 0
        client_id, secret = load_credentials(APP_DIR / "config.json")
        with InstanceLock(APP_DIR), InstanceLock(args.data_dir):
            logger = make_logger(args.data_dir)
            logger.info("START | checks every 60 seconds | timestamps use Windows local time with UTC offset | Ctrl+C stops")
            from windows_alert import PriceNotifier
            exit_requested = threading.Event()
            notifier = PriceNotifier()
            if not args.once and notifier.start(exit_requested):
                logger.info("TRAY | Click the icon to open the monitor. Right-click for Open, Hide or Exit.")
            check_key = None
            if not args.once and installed_app(APP_DIR):
                updates = UpdateManager(APP_DIR, APP_VERSION, logger)
                report_result(APP_DIR, logger, notifier)
                logger.info("UPDATE | Automatic update checks %s (every 6 hours). Downloads and installs require your approval.", "ON" if updates.enabled else "OFF")
                check_key = update_shortcut()
                if check_key:
                    logger.info("KEYS | U: Check GitHub for updates now (no Enter) | Ctrl+C: Stop")
                updates.poll()
            monitor = Monitor(ApiClient(client_id, secret), args.data_dir, logger, load_addon_destination(), notifier)
            if monitor.previous:
                logger.info("Loaded previous successful snapshot from %s", display_time(monitor.previous["checked_at"]))
            while not exit_requested.is_set():
                result = monitor.check_once(schedule=not args.once)
                if args.once:
                    logger.info("STOP | one-check mode; no further check is scheduled")
                    return 1 if result["result"] == "ERROR" else 0
                # Exit wakes the wait immediately. Short timeouts keep U and Ctrl+C responsive.
                deadline = time.monotonic() + result["interval_seconds"]
                while not exit_requested.is_set() and time.monotonic() < deadline:
                    if updates is not None:
                        ready = updates.poll(force=check_key is not None and check_key())
                        if ready is not None:
                            try:
                                destination = load_addon_destination()
                                if exit_requested.is_set():
                                    break
                                handoff(APP_DIR, ready, destination, args.data_dir)
                            except (UpdateError, MonitorError, OSError):
                                logger.warning("UPDATE | Could not hand off installation. Monitoring continues; press U to retry.")
                            else:
                                logger.info("UPDATE | Installing %s; the monitor will restart automatically.", ready.version)
                                return UPDATE_EXIT
                    exit_requested.wait(min(0.25 if check_key else 1.0, max(0, deadline - time.monotonic())))
            logger.info("STOP | Exit requested from the system tray.")
            return 0
    except KeyboardInterrupt:
        print("\nStopped. Saved snapshots are kept for the next start.")
        return 0
    except (MonitorError, PriceExportError, UpdateError, OSError, EOFError) as error:
        message = str(error) if isinstance(error, (MonitorError, PriceExportError, UpdateError)) else "Could not access local files or interactive input. Check folder permissions and run from CMD."
        print("ERROR | " + message, file=sys.stderr)
        return 1
    finally:
        if updates is not None:
            updates.close()
        if notifier is not None:
            notifier.close()


if __name__ == "__main__":
    raise SystemExit(main())
