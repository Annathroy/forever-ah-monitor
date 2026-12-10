"""Offline regression tests for imperfect Blizzard snapshots with repeated IDs."""
from copy import deepcopy
from itertools import permutations
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "app"))
import app
from price_export import build_price_data


def row(identifier=1, **overrides):
    result = {"id": identifier, "item": {"id": 100}, "quantity": 1,
              "buyout": 1000, "bid": 100, "time_left": "LONG"}
    result.update(overrides)
    return result


def feeds(auction_rows, commodity_rows=None):
    return {
        "auctions": {"auctions": app.normalize_records({"auctions": auction_rows}, "auctions"),
                     "last_modified": "Wed, 09 Dec 2026 10:00:00 GMT", "etag": "a"},
        "commodities": {"auctions": app.normalize_records({"auctions": commodity_rows or []}, "commodities"),
                        "last_modified": "Wed, 09 Dec 2026 10:00:00 GMT", "etag": "b"},
    }


class RepeatedAuctionIdTests(unittest.TestCase):
    def test_exact_duplicates_collapse_idempotently_without_mutating_input(self):
        original = [row(), row(), row(2)]
        before = deepcopy(original)
        once = app.normalize_records({"auctions": original}, "auctions")
        twice = app.normalize_records({"auctions": once}, "auctions")
        self.assertEqual(len(once), 2)
        self.assertEqual(once, twice)
        self.assertEqual(original, before)

    def test_key_order_does_not_make_an_exact_duplicate_distinct(self):
        first = row(item={"id": 100, "context": 1})
        second = dict(reversed(list(first.items())))
        second["item"] = {"context": 1, "id": 100}
        result = app.normalize_records({"auctions": [first, second]}, "auctions")
        self.assertEqual(len(result), 1)

    def test_conflicting_duplicates_are_preserved_with_stable_order(self):
        records = [row(bid=100), row(bid=200), row(2, buyout=300)]
        expected = feeds(records)
        self.assertEqual(len(expected["auctions"]["auctions"]), 3)
        for permuted in permutations(records):
            candidate = feeds(list(permuted))
            self.assertEqual(candidate, expected)
            self.assertEqual(app.fingerprint(candidate), app.fingerprint(expected))

    def test_change_in_any_conflicting_record_is_detected(self):
        old = feeds([row(bid=100), row(bid=200)])
        new = feeds([row(bid=100), row(bid=210)])
        self.assertNotEqual(app.fingerprint(old), app.fingerprint(new))
        summary = app.compare_feeds(old, new)["auctions"]
        self.assertEqual(summary, {"added": 0, "removed": 0, "changed": 1, "fields": {"bid": 1}})

    def test_record_addition_under_existing_id_is_counted(self):
        old = feeds([row(bid=100), row(bid=200)])
        new = feeds([row(bid=300), row(bid=100), row(bid=200)])
        summary = app.compare_feeds(old, new)["auctions"]
        self.assertEqual(summary, {"added": 1, "removed": 0, "changed": 0, "fields": {}})

    def test_record_removal_under_existing_id_is_counted(self):
        old = feeds([row(bid=100), row(bid=200), row(bid=300)])
        new = feeds([row(bid=200), row(bid=100)])
        summary = app.compare_feeds(old, new)["auctions"]
        self.assertEqual(summary, {"added": 0, "removed": 1, "changed": 0, "fields": {}})

    def test_exact_matches_are_removed_before_change_pairing(self):
        old = feeds([row(bid=100), row(bid=200)])
        new = feeds([row(bid=50), row(bid=100)])
        summary = app.compare_feeds(old, new)["auctions"]
        self.assertEqual(summary, {"added": 0, "removed": 0, "changed": 1, "fields": {"bid": 1}})

    def test_mixed_change_addition_and_new_id_are_counted(self):
        old = feeds([row(bid=100), row(bid=200), row(2)])
        new = feeds([row(bid=100), row(bid=210), row(bid=300), row(3)])
        summary = app.compare_feeds(old, new)["auctions"]
        self.assertEqual(summary["added"], 2)
        self.assertEqual(summary["removed"], 1)
        self.assertEqual(summary["changed"], 1)
        self.assertEqual(summary["fields"], {"bid": 1})

    def test_duplicate_transport_count_alone_is_not_a_data_change(self):
        old = feeds([row(), row()])
        new = feeds([row(), row(), row()])
        self.assertEqual(app.fingerprint(old), app.fingerprint(new))
        self.assertEqual(app.compare_feeds(old, new)["auctions"],
                         {"added": 0, "removed": 0, "changed": 0, "fields": {}})

    def test_response_metadata_does_not_count_as_data_change(self):
        old = feeds([row(bid=100), row(bid=200)])
        new = deepcopy(old)
        new["auctions"]["last_modified"] = "Wed, 09 Dec 2026 11:00:00 GMT"
        new["auctions"]["etag"] = "new transport etag"
        self.assertEqual(app.fingerprint(old), app.fingerprint(new))
        self.assertEqual(app.compare_feeds(old, new)["auctions"],
                         {"added": 0, "removed": 0, "changed": 0, "fields": {}})

    def test_conflicting_buyouts_both_survive_and_export_keeps_minimum(self):
        snapshot = {"schema": 1, "target": app.TARGET,
                    "checked_at": "2026-12-09T10:01:00+00:00",
                    "feeds": feeds([row(buyout=1250), row(buyout=750)])}
        self.assertEqual(len(snapshot["feeds"]["auctions"]["auctions"]), 2)
        self.assertEqual(build_price_data(snapshot)["prices"][100], 750)

    def test_same_id_on_different_feeds_is_independent(self):
        commodity = {"id": 1, "item": {"id": 200}, "quantity": 10,
                     "unit_price": 25, "time_left": "LONG"}
        old = feeds([row()], [commodity])
        changed_commodity = {**commodity, "unit_price": 30}
        new = feeds([row()], [commodity, changed_commodity])
        changes = app.compare_feeds(old, new)
        self.assertEqual(changes["auctions"], {"added": 0, "removed": 0, "changed": 0, "fields": {}})
        self.assertEqual(changes["commodities"], {"added": 1, "removed": 0, "changed": 0, "fields": {}})


if __name__ == "__main__":
    unittest.main(verbosity=2)
