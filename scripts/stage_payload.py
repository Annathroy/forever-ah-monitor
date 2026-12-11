"""Stage a clean installer payload using a verified official Python archive.

Run from any directory with Python 3.11+: python scripts/stage_payload.py
Downloads are cached in .build/cache; --runtime-archive supplies an offline ZIP.
Only the explicit source allowlist below is packaged. User configuration,
auction history, logs, caches, and installed addon prices are never read.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import tempfile
import urllib.request
import zipfile


ROOT = Path(__file__).resolve().parents[1]
APP_FILES = (
    "app.py", "price_export.py", "windows_alert.py", "start.cmd", "setup.cmd",
    "updater.py", "update_handoff.py", "update-helper.ps1", "version.py", "update.cmd",
    "install-addon.cmd", "README.txt", "ADDON-README.txt", "SETUP-README.txt", "RUNTIME.txt",
)
ADDON_FILES = ("addon/ForeverAH/ForeverAH.toc", "addon/ForeverAH/Tooltip.lua")
RUNTIME_FILES = (
    "_asyncio.pyd", "_bz2.pyd", "_ctypes.pyd", "_decimal.pyd",
    "_elementtree.pyd", "_hashlib.pyd", "_lzma.pyd", "_multiprocessing.pyd",
    "_overlapped.pyd", "_queue.pyd", "_remote_debugging.pyd", "_socket.pyd",
    "_sqlite3.pyd", "_ssl.pyd", "_uuid.pyd", "_wmi.pyd", "_zoneinfo.pyd",
    "_zstd.pyd", "build-details.json", "libcrypto-3.dll", "libffi-8.dll",
    "libssl-3.dll", "libtommath.dll", "LICENSE.txt", "pyexpat.pyd",
    "python.cat", "python.exe", "python3.dll", "python315._pth",
    "python315.dll", "python315.zip", "python3t.dll", "pythonw.exe",
    "select.pyd", "sqlite3.dll", "unicodedata.pyd", "vcruntime140_1.dll",
    "vcruntime140.dll", "winsound.pyd",
)
MAX_DOWNLOAD_BYTES = 128 * 1024 * 1024
EMPTY_DATA = b'''-- The companion app replaces this file after a successful snapshot.
-- Empty on purpose: no personal auction data is distributed.
local _, ns = ...
ns.data = {
    schema = 1,
    region = "eu",
    ruleset = 1,
    house = 110,
    faction = "Alliance",
    sourceEpoch = 0,
    checkedEpoch = 0,
    auctionsEpoch = 0,
    commoditiesEpoch = 0,
    prices = {},
    variants = {},
    itemCount = 0,
}
'''


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def is_link(path):
    return path.is_symlink() or (hasattr(path, "is_junction") and path.is_junction())


def checked_child(root, relative):
    """Reject traversal and linked entries; never follow build output elsewhere."""
    root = Path(root).resolve()
    relative = Path(relative)
    if relative.is_absolute() or ".." in relative.parts:
        raise ValueError(f"Expected a relative child path: {relative}")
    path = root / relative
    if not path.resolve().is_relative_to(root):
        raise ValueError(f"Path escaped the intended directory: {relative}")
    current = path
    while current != root:
        if is_link(current):
            raise ValueError(f"Linked paths are not allowed in staging: {relative}")
        current = current.parent
    return path


def write_atomic(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.is_file() and path.read_bytes() == content:
        return
    descriptor, temporary = tempfile.mkstemp(prefix=".stage-", dir=path.parent)
    try:
        with os.fdopen(descriptor, "wb") as stream:
            stream.write(content)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def verified_archive(settings, archive_path=None):
    if archive_path is None:
        archive_path = checked_child(ROOT, ".build/cache/" + settings["archive"])
        archive_path.parent.mkdir(parents=True, exist_ok=True)
        if not archive_path.exists():
            request = urllib.request.Request(settings["url"], headers={"User-Agent": "ForeverAH-build/0.3"})
            with urllib.request.urlopen(request, timeout=60) as response:
                content = response.read(MAX_DOWNLOAD_BYTES + 1)
            if len(content) > MAX_DOWNLOAD_BYTES:
                raise ValueError("Python download exceeded the size limit")
            if sha256(content) != settings["sha256"]:
                raise ValueError("Downloaded Python archive checksum does not match; nothing staged")
            write_atomic(archive_path, content)
    else:
        archive_path = Path(archive_path).resolve(strict=True)
    if sha256(archive_path.read_bytes()) != settings["sha256"]:
        raise ValueError("Python archive checksum does not match; remove the bad cached file or supply the official ZIP")
    return archive_path


def stage(runtime_archive=None):
    config = json.loads(checked_child(ROOT, "installer/build-config.json").read_text(encoding="utf-8"))
    source = checked_child(ROOT, "app")
    destination = checked_child(ROOT, ".build/payload")
    archive_path = verified_archive(config["python"], runtime_archive)

    allowed = set(APP_FILES + ADDON_FILES)
    allowed.update(("addon/ForeverAH/Data.lua", "LICENSE.txt"))
    allowed.update("runtime/" + name for name in RUNTIME_FILES)
    if destination.exists():
        for existing in destination.rglob("*"):
            relative = existing.relative_to(destination).as_posix()
            checked_child(destination, relative)
            if existing.is_file() and relative not in allowed:
                raise ValueError(f"Unexpected existing payload file; nothing removed: {relative}")

    contents = {relative: checked_child(source, relative).read_bytes() for relative in APP_FILES + ADDON_FILES}
    contents["LICENSE.txt"] = checked_child(ROOT, "LICENSE").read_bytes()
    contents["addon/ForeverAH/Data.lua"] = EMPTY_DATA
    with zipfile.ZipFile(archive_path) as archive:
        for name in RUNTIME_FILES:
            if name == config["python"]["path_file"]:
                content = (config["python"]["stdlib_zip"] + "\n.\n..\n\n# Automatic site imports remain disabled.\n").encode("utf-8")
            else:
                content = archive.read(name)
            contents["runtime/" + name] = content

    manifest = {
        "schema": 1,
        "app_version": config["app_version"],
        "python_version": config["python"]["version"],
        "python_archive_sha256": config["python"]["sha256"],
        "files": [{"path": relative, "bytes": len(content), "sha256": sha256(content)}
                  for relative, content in sorted(contents.items())],
        "total_bytes": sum(map(len, contents.values())),
        "excluded": ["config.json", "addon.json", "data/", "__pycache__/", "personal snapshots"],
    }
    for relative, content in contents.items():
        write_atomic(checked_child(destination, relative), content)
    write_atomic(checked_child(ROOT, ".build/payload-manifest.json"),
                 (json.dumps(manifest, indent=2, ensure_ascii=False) + "\n").encode("utf-8"))
    print(f"Staged {len(contents)} clean files ({manifest['total_bytes']:,} bytes) in {destination}")
    print("Credentials, destination configuration, snapshots, logs, and caches were not read or packaged.")
    return manifest


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runtime-archive", type=Path, help="Use an existing official Python ZIP instead of downloading")
    arguments = parser.parse_args()
    stage(arguments.runtime_archive)
