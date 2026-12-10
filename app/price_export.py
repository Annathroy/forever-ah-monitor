"""Export validated AH snapshots as a small, data-only WoW addon Lua table."""
from __future__ import annotations

from datetime import datetime
from email.utils import parsedate_to_datetime
from fractions import Fraction
import math
import os
from pathlib import Path
import tempfile


MAX_SAFE_INTEGER = (1 << 53) - 1
TARGET = {"game": "forever", "region": "eu", "ruleset": 1, "house": 110}
FEED_NAMES = ("auctions", "commodities")


class PriceExportError(ValueError):
    """Invalid export input; messages never include server-supplied values."""


def _integer(value, description, minimum=0):
    if type(value) is not int or not minimum <= value <= MAX_SAFE_INTEGER:
        raise PriceExportError(f"Invalid {description}; addon data was not replaced.")
    return value


def _checked_epoch(value):
    try:
        if not isinstance(value, str):
            raise ValueError()
        checked = datetime.fromisoformat(value)
        if checked.tzinfo is None or checked.utcoffset() is None:
            raise ValueError()
        stamp = checked.timestamp()
        if not math.isfinite(stamp) or stamp < 0:
            raise ValueError()
        return _integer(int(stamp), "snapshot time")
    except (ValueError, TypeError, OverflowError, OSError) as error:
        raise PriceExportError("Invalid snapshot time; addon data was not replaced.") from error


def _source_epoch(value):
    """Unknown source times stay unknown; a recent fetch must not renew old data."""
    if not isinstance(value, str) or not value:
        return 0
    try:
        source = parsedate_to_datetime(value)
        if source.tzinfo is None or source.utcoffset() is None:
            return 0
        stamp = source.timestamp()
        if not math.isfinite(stamp) or not 0 <= stamp <= MAX_SAFE_INTEGER:
            return 0
        return int(stamp)
    except (ValueError, TypeError, OverflowError, OSError):
        return 0


def _has_variant(item):
    for field in ("bonus_lists", "modifiers"):
        if field in item and not isinstance(item[field], list):
            raise PriceExportError("Invalid item variant metadata; addon data was not replaced.")
    context = item.get("context", 0)
    _integer(context, "item context")
    return bool(item.get("bonus_lists") or item.get("modifiers") or context)


def build_price_data(snapshot):
    """Return the Lua-table schema, with exact comparisons and copper rounding up.

    Prices are minimum snapshot asking prices per base item ID, not sale prices
    or exact equipment-variant valuations. Bid-only and zero-price rows do not
    participate. Feed timestamps describe Blizzard data; checkedEpoch describes
    when the external monitor last fetched it.
    """
    if not isinstance(snapshot, dict) or type(snapshot.get("schema")) is not int or snapshot["schema"] != 1:
        raise PriceExportError("Unsupported snapshot schema; addon data was not replaced.")
    target = snapshot.get("target")
    if (target != TARGET or not isinstance(target, dict)
            or type(target.get("ruleset")) is not int or type(target.get("house")) is not int):
        raise PriceExportError("Snapshot is not WoW Forever EU PvP Alliance; addon data was not replaced.")
    checked_epoch = _checked_epoch(snapshot.get("checked_at"))
    feeds = snapshot.get("feeds")
    if not isinstance(feeds, dict):
        raise PriceExportError("Snapshot feeds are missing; addon data was not replaced.")

    minimums = {}
    variants = {}
    epochs = {}
    for name in FEED_NAMES:
        feed = feeds.get(name)
        if not isinstance(feed, dict) or not isinstance(feed.get("auctions"), list):
            raise PriceExportError("A snapshot feed is invalid; addon data was not replaced.")
        epochs[name] = _source_epoch(feed.get("last_modified"))
        for row in feed["auctions"]:
            if not isinstance(row, dict) or not isinstance(row.get("item"), dict):
                raise PriceExportError("An auction item is invalid; addon data was not replaced.")
            item = row["item"]
            item_id = _integer(item.get("id"), "item ID", minimum=1)
            quantity = _integer(row.get("quantity"), "auction quantity", minimum=1)
            price_field = "unit_price" if name == "commodities" else "buyout"
            price = row.get(price_field)
            if price is None and name == "auctions":
                continue  # Bid-only auctions cannot supply an immediately buyable price.
            price = _integer(price, "auction price")
            if price == 0:
                continue
            per_unit = Fraction(price, quantity if name == "auctions" else 1)
            if item_id not in minimums or per_unit < minimums[item_id]:
                minimums[item_id] = per_unit
            if _has_variant(item):
                variants[item_id] = True

    prices = {item_id: _integer(math.ceil(minimums[item_id]), "export price", minimum=1)
              for item_id in sorted(minimums)}
    variants = {item_id: True for item_id in sorted(variants)}
    source_epoch = min(epochs.values()) if all(epochs.values()) else 0
    return {"schema": 1, "region": "eu", "ruleset": 1, "house": 110, "faction": "Alliance",
            "sourceEpoch": source_epoch, "checkedEpoch": checked_epoch,
            "auctionsEpoch": epochs["auctions"], "commoditiesEpoch": epochs["commodities"],
            "prices": prices, "variants": variants, "itemCount": len(prices)}


def _lua_bytes(data):
    # Only fixed strings and checked integers are emitted. Never emit API item
    # names, URLs, credentials, or untrusted Lua expressions.
    lines = ["-- Generated by Forever AH Monitor. Refreshed in game at login or /reload.",
             "local _, ns = ...", "ns.data = {", "  schema=1, region=\"eu\", ruleset=1, house=110, faction=\"Alliance\","]
    for key in ("sourceEpoch", "checkedEpoch", "auctionsEpoch", "commoditiesEpoch", "itemCount"):
        lines.append(f"  {key}={data[key]},")
    lines.append("  prices={")
    lines.extend(f"    [{key}]={value}," for key, value in data["prices"].items())
    lines.append("  },")
    lines.append("  variants={")
    lines.extend(f"    [{key}]=true," for key in data["variants"])
    lines.extend(["  },", "}", ""])
    return "\n".join(lines).encode("utf-8")


def write_price_export(snapshot, addon_dir: Path):
    """Atomically replace Data.lua in an existing ForeverAH addon folder.

    Folder discovery/installation belongs to the caller. Requiring its TOC
    marker prevents accidentally creating Data.lua in an arbitrary directory.
    """
    data = build_price_data(snapshot)
    folder = Path(addon_dir)
    if not folder.is_dir() or not (folder / "ForeverAH.toc").is_file():
        raise PriceExportError("Select the existing ForeverAH addon folder containing ForeverAH.toc.")
    folder = folder.resolve()
    destination = folder / "Data.lua"
    content = _lua_bytes(data)
    result = {"items": data["itemCount"], "changed": False, "path": str(destination),
              "source_epoch": data["sourceEpoch"], "checked_epoch": data["checkedEpoch"]}
    try:
        if destination.read_bytes() == content:
            return result
    except FileNotFoundError:
        pass

    descriptor, temporary = tempfile.mkstemp(prefix=".ForeverAH-Data-", suffix=".tmp", dir=folder)
    try:
        with os.fdopen(descriptor, "wb") as stream:
            stream.write(content)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, destination)
    finally:
        try:
            os.unlink(temporary)
        except FileNotFoundError:
            pass
    result["changed"] = True
    return result
