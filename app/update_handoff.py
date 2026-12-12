"""Hand off a verified update after the monitor finishes its current check."""
from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

from updater import UpdateError, _atomic_write, _linked, update_path, version_tuple

UPDATE_EXIT = 42


def installed_app(app_dir):
    root = Path(app_dir)
    return (os.name == "nt" and (root / ".forever-ah-app").is_file()
            and (root / "runtime/python.exe").is_file()
            and (root / "update-helper.ps1").is_file()
            and not (root.parent / ".git").exists() and not (root / ".git").exists())


def handoff(app_dir, update, addon_dir, data_dir, *, restart=True):
    """Start a separate helper; the caller must then exit with UPDATE_EXIT."""
    app_dir = Path(app_dir).resolve(strict=True)
    if not installed_app(app_dir):
        raise UpdateError("Automatic installation requires an installed Windows app. Run the latest setup once.")
    if addon_dir is None:
        raise UpdateError("No saved WoW folder. Run install-addon.cmd before updating.")
    addon_dir = Path(addon_dir).resolve(strict=True)
    if not (addon_dir / ".forever-ah-monitor").is_file():
        raise UpdateError("The saved ForeverAH addon is not an owned installation. Run setup again.")
    version_tuple(update.version)
    if getattr(update, "approved_version", None) != update.version:
        raise UpdateError("Permission is required for this update version.")
    expected = update_path(app_dir, update.version + f"/Forever-AH-Setup-{update.version}.exe")
    if Path(update.installer) != expected or not expected.is_file():
        raise UpdateError("The verified installer is not in this app's update cache.")
    if _linked(app_dir / "update-helper.ps1"):
        raise UpdateError("Linked update helpers are not supported.")
    # Keep the running helper outside the installation that it will replace.
    temporary = Path(tempfile.mkdtemp(prefix="ForeverAH-Update-"))
    helper = temporary / "update-helper.ps1"
    shutil.copyfile(app_dir / "update-helper.ps1", helper)
    request = temporary / "request.json"
    _atomic_write(request, json.dumps({
        "schema": 1, "app_dir": str(app_dir), "installer_path": str(expected),
        "expected_sha256": update.expected_sha256, "addons_root": str(addon_dir.parent),
        "parent_pid": os.getpid(), "version": update.version, "restart": restart,
        "approved_version": update.approved_version,
        "data_dir": str(Path(data_dir).resolve()),
    }).encode("utf-8"))
    powershell = Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe"
    process = subprocess.Popen([str(powershell), "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                      str(helper), "-RequestPath", str(request)],
                     cwd=temporary, creationflags=subprocess.CREATE_NO_WINDOW,
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        if (temporary / "ready").is_file():
            return
        if process.poll() is not None:
            break
        time.sleep(0.1)
    raise UpdateError("The update helper could not start safely. Monitoring continues; try the installer manually.")


def report_result(app_dir, logger, notifier):
    """Display a helper result once; never let optional notices stop monitoring."""
    try:
        path = update_path(app_dir, "result.json")
        if not path.is_file() or path.stat().st_size > 16384:
            return
        result = json.loads(path.read_text(encoding="utf-8-sig"))
        if not isinstance(result, dict) or result.get("notified"):
            return
        version_tuple(result.get("version"))
        if result.get("status") == "success":
            logger.info("UPDATE | App and addon updated to %s. Type /reload in WoW.", result["version"])
            notifier.notify_updated(result["version"])
        elif result.get("status") == "failed":
            logger.warning("UPDATE | Version %s could not be installed. Monitoring continues; see updates/result.json. Automatic retry waits 24 hours.", result["version"])
        else:
            return
        result["notified"] = True
        _atomic_write(path, (json.dumps(result) + "\n").encode("utf-8"))
    except (OSError, ValueError, UpdateError):
        logger.warning("UPDATE | Could not read the previous update result; monitoring continues.")
