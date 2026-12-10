"""Focused exporter tests using temporary addon folders and invented prices."""
from copy import deepcopy
from datetime import datetime, timezone
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

APP_DIR = Path(__file__).resolve().parents[1] / "app"
sys.path.insert(0, str(APP_DIR))
import price_export as export


def row(item_id, *, buyout=None, unit_price=None, quantity=1, item_fields=None):
    value = {"id": item_id * 100, "item": {"id": item_id, **(item_fields or {})}, "quantity": quantity}
    if buyout is not None:
        value["buyout"] = buyout
    if unit_price is not None:
        value["unit_price"] = unit_price
    return value


def snapshot(auctions=None, commodities=None):
    return {"schema": 1, "target": dict(export.TARGET), "checked_at": "2026-12-09T15:00:00+00:00",
            "feeds": {"auctions": {"auctions": auctions or [], "last_modified": "Wed, 09 Dec 2026 13:00:00 GMT"},
                      "commodities": {"auctions": commodities or [], "last_modified": "Wed, 09 Dec 2026 14:00:00 GMT"}}}


class PriceDataTests(unittest.TestCase):
    def test_minimum_unit_price_across_feeds_and_rows(self):
        data = export.build_price_data(snapshot(
            [row(100, buyout=101, quantity=10), row(100, buyout=21, quantity=2), row(200, buyout=700)],
            [row(100, unit_price=10, quantity=99), row(300, unit_price=12, quantity=100)]))
        self.assertEqual(data["prices"], {100: 10, 200: 700, 300: 12})
        self.assertEqual(data["itemCount"], 3)

    def test_fraction_rounding_is_up_only_after_exact_minimum(self):
        data = export.build_price_data(snapshot([row(100, buyout=21, quantity=2), row(100, buyout=31, quantity=3)]))
        self.assertEqual(data["prices"][100], 11)
        # A floating-point quotient rounds this above-1 rational down to 1.0;
        # exact fractions must retain it so the exported copper value is 2.
        large = export.MAX_SAFE_INTEGER
        data = export.build_price_data(snapshot([row(101, buyout=large, quantity=large - 1)]))
        self.assertEqual(data["prices"][101], 2)

    def test_bid_only_and_zero_prices_do_not_create_values_or_variant_flags(self):
        bid_only = row(100, item_fields={"context": 2})
        bid_only["bid"] = 999
        data = export.build_price_data(snapshot(
            [bid_only, row(200, buyout=0, item_fields={"bonus_lists": [12]})],
            [row(300, unit_price=0)]))
        self.assertEqual(data["prices"], {})
        self.assertEqual(data["variants"], {})
        self.assertEqual(data["itemCount"], 0)

    def test_any_priced_variant_marks_base_item_even_if_more_expensive(self):
        records = [row(100, buyout=10), row(100, buyout=100, item_fields={"bonus_lists": [42]}),
                   row(200, buyout=10, item_fields={"modifiers": [{"type": 9, "value": 60}]}),
                   row(300, buyout=10, item_fields={"context": 1}),
                   row(400, buyout=10, item_fields={"context": 0, "modifiers": [], "bonus_lists": []})]
        data = export.build_price_data(snapshot(records))
        self.assertEqual(data["variants"], {100: True, 200: True, 300: True})
        self.assertEqual(data["prices"][100], 10)

    def test_source_age_uses_older_feed_not_download_time(self):
        data = export.build_price_data(snapshot())
        expected = int(datetime(2026, 12, 9, 13, tzinfo=timezone.utc).timestamp())
        self.assertEqual(data["sourceEpoch"], expected)
        self.assertEqual(data["auctionsEpoch"], expected)
        self.assertEqual(data["commoditiesEpoch"], expected + 3600)
        self.assertEqual(data["checkedEpoch"], expected + 7200)

    def test_missing_or_unparseable_source_time_remains_unknown(self):
        for source in (None, "", "bad date", "Wed, 09 Dec 2026 14:00:00"):
            value = snapshot()
            value["feeds"]["commodities"]["last_modified"] = source
            with self.subTest(source=source):
                data = export.build_price_data(value)
                self.assertEqual(data["sourceEpoch"], 0)
                self.assertEqual(data["commoditiesEpoch"], 0)
                self.assertGreater(data["auctionsEpoch"], 0)

    def test_wrong_schema_target_and_ambiguous_time_are_rejected(self):
        values = []
        for field, value in (("schema", 2), ("schema", True), ("checked_at", "2026-12-09T15:00:00")):
            current = snapshot()
            current[field] = value
            values.append(current)
        for field, value in (("region", "us"), ("house", 113), ("ruleset", True)):
            current = snapshot()
            current["target"][field] = value
            values.append(current)
        for value in values:
            with self.subTest(value=value), self.assertRaises(export.PriceExportError):
                export.build_price_data(value)

    def test_invalid_or_unsafe_numeric_values_are_rejected(self):
        invalid = [row(True, buyout=1), row(0, buyout=1), row(100, buyout=-1),
                   row(100, buyout=1, quantity=0), row(100, buyout=1, quantity=True),
                   row(100, buyout=export.MAX_SAFE_INTEGER + 1), row(100, buyout=1.5),
                   row(100, buyout=1, item_fields={"context": "0"})]
        for value in invalid:
            with self.subTest(value=value), self.assertRaises(export.PriceExportError):
                export.build_price_data(snapshot([value]))
        with self.assertRaises(export.PriceExportError):
            export.build_price_data(snapshot([], [row(100)]))

    def test_build_does_not_mutate_snapshot(self):
        value = snapshot([row(100, buyout=12)])
        original = deepcopy(value)
        export.build_price_data(value)
        self.assertEqual(value, original)


class AtomicExportTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="forever-price-export-test-")
        self.addCleanup(self.temporary.cleanup)
        self.folder = Path(self.temporary.name) / "ForeverAH"
        self.folder.mkdir()
        (self.folder / "ForeverAH.toc").write_text("## Title: Forever AH\nData.lua\n", encoding="utf-8")
        self.value = snapshot([row(200, buyout=77), row(100, buyout=23, item_fields={"context": 2})])

    def test_output_is_deterministic_utf8_data_and_identical_write_is_skipped(self):
        result = export.write_price_export(self.value, self.folder)
        self.assertEqual(result["items"], 2)
        self.assertTrue(result["changed"])
        path = self.folder / "Data.lua"
        output = path.read_bytes()
        self.assertFalse(output.startswith(b"\xef\xbb\xbf"))
        text = output.decode("utf-8")
        self.assertIn("local _, ns = ...\nns.data = {", text)
        self.assertIn("[100]=23,", text)
        self.assertIn("[100]=true,", text)
        self.assertLess(text.index("[100]=23"), text.index("[200]=77"))
        reversed_value = deepcopy(self.value)
        reversed_value["feeds"]["auctions"]["auctions"].reverse()
        with patch.object(export.os, "replace", side_effect=AssertionError("unnecessary write")):
            result = export.write_price_export(reversed_value, self.folder)
        self.assertFalse(result["changed"])
        self.assertEqual(path.read_bytes(), output)

    def test_source_strings_and_credentials_are_never_serialized(self):
        self.value["client_secret"] = "MUST_NOT_EXPORT_SECRET"
        self.value["feeds"]["auctions"]["auctions"][0]["item"]["name"] = 'bad\"; error(\"injected\")'
        self.value["feeds"]["auctions"]["auctions"][0]["_links"] = {"href": "https://bad.example/"}
        export.write_price_export(self.value, self.folder)
        text = (self.folder / "Data.lua").read_text(encoding="utf-8")
        self.assertNotIn("MUST_NOT_EXPORT_SECRET", text)
        self.assertNotIn("injected", text)
        self.assertNotIn("bad.example", text)

    def test_replace_failure_preserves_existing_file_and_cleans_temp(self):
        path = self.folder / "Data.lua"
        path.write_bytes(b"old prices\n")
        with patch.object(export.os, "replace", side_effect=PermissionError("controlled failure")):
            with self.assertRaises(PermissionError):
                export.write_price_export(self.value, self.folder)
        self.assertEqual(path.read_bytes(), b"old prices\n")
        self.assertEqual(sorted(p.name for p in self.folder.iterdir()), ["Data.lua", "ForeverAH.toc"])

    def test_validation_failure_preserves_existing_file(self):
        path = self.folder / "Data.lua"
        path.write_bytes(b"old prices\n")
        self.value["target"]["house"] = 113
        with self.assertRaises(export.PriceExportError):
            export.write_price_export(self.value, self.folder)
        self.assertEqual(path.read_bytes(), b"old prices\n")

    def test_requires_existing_addon_directory_with_toc(self):
        missing = self.folder.parent / "Missing"
        with self.assertRaises(export.PriceExportError):
            export.write_price_export(self.value, missing)
        self.assertFalse(missing.exists())
        (self.folder / "ForeverAH.toc").unlink()
        with self.assertRaises(export.PriceExportError):
            export.write_price_export(self.value, self.folder)
        self.assertFalse((self.folder / "Data.lua").exists())


if __name__ == "__main__":
    unittest.main(verbosity=2)
