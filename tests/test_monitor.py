"""Offline behavior tests; no Blizzard calls or real credentials are used."""
from __future__ import annotations

import base64
from copy import deepcopy
from datetime import datetime, timedelta, timezone
import http.client
import io
import json
import logging
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
import urllib.error

APP_DIR = Path(__file__).resolve().parents[1] / "app"
sys.path.insert(0, str(APP_DIR))
import app


def listing(number=1, **overrides):
    result = {"id": number, "item": {"id": 1234}, "quantity": 1,
              "buyout": 100, "time_left": "LONG"}
    result.update(overrides)
    return result


def commodity(number=10, **overrides):
    result = {"id": number, "item": {"id": 2589}, "quantity": 20,
              "unit_price": 25, "time_left": "LONG"}
    result.update(overrides)
    return result


def feeds(auctions=None, commodities=None):
    rows = {"auctions": [listing()] if auctions is None else auctions,
            "commodities": [commodity()] if commodities is None else commodities}
    return {name: {"auctions": app.normalize_records({"auctions": data}, name),
                   "etag": '"test-etag"',
                   "last_modified": "Wed, 09 Dec 2026 12:00:00 GMT"}
            for name, data in rows.items()}


def http_error(code, headers=None):
    return urllib.error.HTTPError("https://eu.api.blizzard.com/example", code,
                                  "test response", headers or {}, io.BytesIO())


class FeedClient:
    def __init__(self, value=None):
        self.feeds = feeds() if value is None else value
        self.retry_after = 0
        self.error_name = None
        self.retry_delay = 0
        self.calls = []

    def fetch_feed(self, name, cached=None):
        self.calls.append((name, deepcopy(cached)))
        if self.error_name == name:
            self.retry_after = self.retry_delay
            raise app.MonitorError("Controlled offline failure")
        return deepcopy(self.feeds[name])


class DataComparisonTests(unittest.TestCase):
    def test_record_and_object_key_order_do_not_change_fingerprint(self):
        one = listing(1)
        two = listing(2, buyout=200)
        before = feeds([one, two])
        reordered = [dict(reversed(list(two.items()))), dict(reversed(list(one.items())))]
        after = feeds(reordered)
        self.assertEqual(app.fingerprint(before), app.fingerprint(after))
        self.assertEqual(app.compare_feeds(before, after)["auctions"]["changed"], 0)

    def test_transport_metadata_is_not_an_auction_change(self):
        before = feeds()
        after = deepcopy(before)
        after["auctions"]["etag"] = '"new-version"'
        after["commodities"]["last_modified"] = "Wed, 09 Dec 2026 13:00:00 GMT"
        self.assertEqual(app.fingerprint(before), app.fingerprint(after))

    def test_add_remove_and_update_are_distinct(self):
        before = feeds([listing(1), listing(2)])
        after = feeds([listing(2, buyout=123), listing(3)])
        result = app.compare_feeds(before, after)["auctions"]
        self.assertEqual(result, {"added": 1, "removed": 1, "changed": 1,
                                  "fields": {"buyout": 1}})

    def test_unknown_record_fields_also_count(self):
        before = feeds()
        after = feeds([listing(new_api_field="new")])
        self.assertNotEqual(app.fingerprint(before), app.fingerprint(after))
        self.assertEqual(app.compare_feeds(before, after)["auctions"]["fields"],
                         {"new_api_field": 1})

    def test_nested_item_variant_change_counts(self):
        before = feeds([listing(item={"id": 1234, "modifiers": [{"type": 9, "value": 60}]})])
        after = feeds([listing(item={"id": 1234, "modifiers": [{"type": 9, "value": 61}]})])
        self.assertNotEqual(app.fingerprint(before), app.fingerprint(after))
        self.assertEqual(app.compare_feeds(before, after)["auctions"]["fields"], {"item": 1})

    def test_auction_ids_are_separate_per_feed(self):
        current = feeds([listing(1)], [commodity(1)])
        self.assertTrue(app.fingerprint(current))

    def test_validation_rejects_bad_rows_and_wrong_house(self):
        bad_documents = [
            {}, {"auctions": None},
            {"auctions": [listing(id=True)]}, {"auctions": [listing(quantity=0)]},
            {"auctions": [listing(buyout=-1)]}, {"auctions": [listing(item={"id": "123"})]},
            {"auctions": [listing(extra=float("nan"))]},
            {"id": 113, "auctions": [listing()]},
        ]
        for document in bad_documents:
            with self.subTest(document=document), self.assertRaises(app.MonitorError):
                app.normalize_records(document, "auctions")
        self.assertEqual(app.normalize_records({"auctions": []}, "auctions"), [])
        self.assertEqual(app.normalize_records({"auctions": [listing(), listing()]}, "auctions"), [listing()])
        # A bid-only auction is valid; a buyout is optional.
        bid_only = listing(bid=1)
        del bid_only["buyout"]
        self.assertEqual(len(app.normalize_records({"auctions": [bid_only]}, "auctions")), 1)


class MonitorTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="forever-ah-test-")
        self.addCleanup(self.directory.cleanup)
        self.folder = Path(self.directory.name)
        self.client = FeedClient()
        self.logger = logging.getLogger("offline-tests." + self.id())
        self.logger.handlers.clear()
        self.logger.addHandler(logging.NullHandler())
        self.logger.propagate = False
        self.monitor = app.Monitor(self.client, self.folder, self.logger)

    def test_baseline_then_unchanged_polling_and_restart(self):
        baseline = self.monitor.check_once()
        self.assertEqual((baseline["result"], baseline["interval_seconds"]), ("BASELINE", 60))
        self.assertEqual(baseline["counts"], {"auctions": 1, "commodities": 1})
        self.assertTrue((self.folder / "latest.json").exists())
        unchanged = self.monitor.check_once()
        self.assertEqual((unchanged["result"], unchanged["interval_seconds"]), ("UNCHANGED", 60))
        self.assertFalse((self.folder / "previous.json").exists())
        restarted = app.Monitor(self.client, self.folder, self.logger)
        self.assertEqual(restarted.check_once()["result"], "UNCHANGED")
        state = app.read_json(self.folder / "status.json")
        self.assertEqual(state["interval_seconds"], 60)
        self.assertIsNotNone(self.client.calls[-1][1])

    def test_any_record_change_including_commodity_or_time_keeps_one_minute_interval(self):
        mutations = [
            ("auctions", "buyout", 101),
            ("auctions", "time_left", "SHORT"),
            ("commodities", "unit_price", 99),
            ("commodities", "quantity", 21),
        ]
        self.monitor.check_once()
        for name, field, value in mutations:
            with self.subTest(name=name, field=field):
                self.client.feeds[name]["auctions"][0][field] = value
                state = self.monitor.check_once()
                self.assertEqual((state["result"], state["interval_seconds"]), ("CHANGED", 60))
                self.assertEqual(state["changes"][name]["fields"], {field: 1})
        # A successful complete empty response is a removal, not a fetch failure.
        self.client.feeds = feeds([], [])
        state = self.monitor.check_once()
        self.assertEqual(state["result"], "CHANGED")
        self.assertEqual(state["changes"]["auctions"]["removed"], 1)

    def test_second_feed_failure_preserves_previous_success_on_disk_and_in_memory(self):
        self.monitor.check_once()
        original_bytes = (self.folder / "latest.json").read_bytes()
        original_snapshot = deepcopy(self.monitor.previous)
        self.client.feeds["auctions"]["auctions"][0]["buyout"] = 9999
        self.client.error_name = "commodities"
        state = self.monitor.check_once()
        self.assertEqual((state["result"], state["interval_seconds"]), ("ERROR", 60))
        self.assertEqual((self.folder / "latest.json").read_bytes(), original_bytes)
        self.assertEqual(self.monitor.previous, original_snapshot)
        self.assertEqual(state["last_success"], original_snapshot["checked_at"])
        self.client.error_name = None
        state = self.monitor.check_once()
        self.assertEqual(state["result"], "CHANGED")
        self.assertEqual(state["changes"]["auctions"]["changed"], 1)

    def test_server_retry_after_is_honored_and_reset_for_next_check(self):
        self.client.error_name = "commodities"
        self.client.retry_delay = 900
        state = self.monitor.check_once()
        self.assertEqual(state["interval_seconds"], 900)
        self.client.error_name = None
        self.assertEqual(self.monitor.check_once()["interval_seconds"], 60)
        self.assertEqual(self.monitor.check_once()["interval_seconds"], 60)

    def test_short_server_retry_after_does_not_create_subminute_polling(self):
        self.client.error_name = "auctions"
        self.client.retry_delay = 10
        self.assertEqual(self.monitor.check_once()["interval_seconds"], 60)

    def test_unchanged_probe_preserves_snapshot_files_and_advances_success_status(self):
        start = datetime(2026, 12, 10, 10, 0, tzinfo=timezone.utc)
        with patch.object(app, "utc_now", return_value=start):
            self.monitor.check_once()
        baseline = (self.folder / "latest.json").read_bytes()
        self.client.feeds["auctions"]["auctions"][0]["buyout"] = 200
        with patch.object(app, "utc_now", return_value=start + timedelta(minutes=1)):
            changed = self.monitor.check_once()
        self.assertEqual((self.folder / "previous.json").read_bytes(), baseline)
        before = {}
        for name in ("latest.json", "previous.json"):
            path = self.folder / name
            os.utime(path, ns=(1_000_000_000, 1_000_000_000))
            before[name] = (path.read_bytes(), path.stat().st_mtime_ns)
        self.client.feeds["auctions"]["etag"] = '"new-metadata-only"'
        probe_time = start + timedelta(minutes=2)
        with patch.object(app, "utc_now", return_value=probe_time):
            unchanged = self.monitor.check_once()
        self.assertEqual(unchanged["result"], "UNCHANGED")
        self.assertEqual(unchanged["checked_at"], app.utc_text(probe_time))
        self.assertEqual(unchanged["last_success"], app.utc_text(probe_time))
        self.assertEqual(unchanged["snapshot_at"], changed["checked_at"])
        self.assertEqual(self.monitor.previous["checked_at"], changed["checked_at"])
        for name, old in before.items():
            path = self.folder / name
            self.assertEqual((path.read_bytes(), path.stat().st_mtime_ns), old)
        self.client.error_name = "commodities"
        failure = self.monitor.check_once()
        self.assertEqual(failure["last_success"], unchanged["last_success"])

    def test_unchanged_metadata_refreshes_conditional_cache_without_replacing_snapshot(self):
        self.monitor.check_once()
        original = deepcopy(self.monitor.previous)
        self.client.feeds["auctions"]["etag"] = '"second-etag"'
        self.client.feeds["commodities"]["last_modified"] = "Thu, 10 Dec 2026 10:00:00 GMT"
        self.assertEqual(self.monitor.check_once()["result"], "UNCHANGED")
        self.assertEqual(self.monitor.previous, original)
        self.monitor.check_once()
        cached = {name: value for name, value in self.client.calls[-2:]}
        self.assertEqual(cached["auctions"]["etag"], '"second-etag"')
        self.assertEqual(cached["commodities"]["last_modified"], "Thu, 10 Dec 2026 10:00:00 GMT")

    def test_change_log_is_untouched_by_unchanged_checks_and_failures(self):
        with patch.object(sys, "stdout", io.StringIO()) as console:
            logger = app.make_logger(self.folder)
            try:
                monitor = app.Monitor(self.client, self.folder, logger)
                monitor.check_once()
                path = self.folder / "monitor.log"
                self.assertIn("BASELINE", path.read_text(encoding="utf-8"))
                os.utime(path, ns=(1_000_000_000, 1_000_000_000))
                before = (path.read_bytes(), path.stat().st_mtime_ns)
                monitor.check_once()
                self.client.error_name = "commodities"
                monitor.check_once()
                self.assertEqual((path.read_bytes(), path.stat().st_mtime_ns), before)
                self.assertIn("UNCHANGED", console.getvalue())
                self.assertIn("ERROR", console.getvalue())
                self.assertEqual(app.read_json(self.folder / "status.json")["result"], "ERROR")
                self.client.error_name = None
                self.client.feeds["auctions"]["auctions"][0]["buyout"] = 200
                monitor.check_once()
                changed_log = path.read_text(encoding="utf-8")
                self.assertIn("CHANGED", changed_log)
                self.assertIn("buyout=1", changed_log)
                self.assertNotIn("UNCHANGED", changed_log)
                self.assertNotIn("ERROR", changed_log)
                self.assertNotIn("FETCH", changed_log)
                self.assertNotIn("NEXT", changed_log)
            finally:
                for handler in logger.handlers[:]:
                    handler.close()
                    logger.removeHandler(handler)

    def test_disk_commit_failure_keeps_previous_success(self):
        self.monitor.check_once()
        original = (self.folder / "latest.json").read_bytes()
        self.client.feeds["auctions"]["auctions"][0]["buyout"] = 200
        real_atomic_json = app.atomic_json

        def fail_latest(path, value):
            if Path(path).name == "latest.json":
                raise OSError("test disk full")
            return real_atomic_json(path, value)

        with patch.object(app, "atomic_json", side_effect=fail_latest):
            state = self.monitor.check_once()
        self.assertEqual(state["result"], "ERROR")
        self.assertEqual((self.folder / "latest.json").read_bytes(), original)
        self.assertEqual(self.monitor.previous["feeds"]["auctions"]["auctions"][0]["buyout"], 100)

    def test_corrupt_snapshot_is_preserved_and_refused(self):
        self.monitor.check_once()
        snapshot = app.read_json(self.folder / "latest.json")
        snapshot["feeds"]["auctions"]["auctions"][0]["buyout"] = 999
        app.atomic_json(self.folder / "latest.json", snapshot)
        original = (self.folder / "latest.json").read_bytes()
        with self.assertRaises(app.MonitorError):
            app.Monitor(self.client, self.folder, self.logger)
        self.assertEqual((self.folder / "latest.json").read_bytes(), original)

    def test_one_check_mode_records_no_future_schedule(self):
        result = self.monitor.check_once(schedule=False)
        self.assertEqual(result["result"], "BASELINE")
        self.assertIsNone(result["next_check_at"])
        self.assertIsNone(app.read_json(self.folder / "status.json")["next_check_at"])

    def test_one_check_failure_also_records_no_future_schedule(self):
        self.client.error_name = "auctions"
        result = self.monitor.check_once(schedule=False)
        self.assertEqual(result["result"], "ERROR")
        self.assertIsNone(result["next_check_at"])


class ApiTests(unittest.TestCase):
    def setUp(self):
        self.client = app.ApiClient("offline-id", "offline-secret")
        self.client.token = "offline-token"
        self.client.token_deadline = float("inf")

    def test_304_reuses_cached_rows_and_sends_etag(self):
        cached = feeds()["auctions"]
        with patch.object(self.client, "request_json", side_effect=http_error(304)) as request:
            result = self.client.fetch_feed("auctions", cached)
        self.assertEqual(result, cached)
        self.assertEqual(request.call_args.args[1]["If-None-Match"], cached["etag"])
        self.assertNotIn("If-Modified-Since", request.call_args.args[1])

    def test_last_modified_fallback_and_304_without_cache(self):
        cached = feeds()["auctions"]
        cached["etag"] = None
        with patch.object(self.client, "request_json", side_effect=http_error(304)) as request:
            self.client.fetch_feed("auctions", cached)
        self.assertEqual(request.call_args.args[1]["If-Modified-Since"], cached["last_modified"])
        with patch.object(self.client, "request_json", side_effect=http_error(304)):
            with self.assertRaises(app.MonitorError):
                self.client.fetch_feed("auctions", None)

    def test_one_expired_token_refresh_and_one_retry(self):
        responses = [http_error(401), ({"access_token": "renewed-token", "expires_in": 3600}, {}),
                     ({"auctions": [listing()]}, {"ETag": "fresh"})]
        with patch.object(self.client, "request_json", side_effect=responses) as request:
            result = self.client.fetch_feed("auctions")
        self.assertEqual(request.call_count, 3)
        self.assertEqual(request.call_args_list[1].args[0], app.TOKEN_URL)
        self.assertEqual(request.call_args_list[2].args[1]["Authorization"], "Bearer renewed-token")
        self.assertEqual(result["etag"], "fresh")
        self.assertEqual(result["auctions"][0]["id"], 1)

    def test_repeated_401_stops_without_infinite_retry_or_secret_leak(self):
        responses = [http_error(401), ({"access_token": "renewed-token", "expires_in": 3600}, {}), http_error(401)]
        with patch.object(self.client, "request_json", side_effect=responses) as request:
            with self.assertRaises(app.MonitorError) as error:
                self.client.fetch_feed("commodities")
        self.assertEqual(request.call_count, 3)
        self.assertNotIn("offline-secret", str(error.exception))
        self.assertNotIn("renewed-token", str(error.exception))

    def test_429_retains_requested_delay(self):
        with patch.object(self.client, "request_json", side_effect=http_error(429, {"Retry-After": "1200"})):
            with self.assertRaises(app.MonitorError):
                self.client.fetch_feed("auctions")
        self.assertEqual(self.client.retry_after, 1200)

    def test_partial_http_body_is_reported_as_retryable_failure(self):
        class BrokenResponse:
            headers = {}
            def __enter__(self):
                return self
            def __exit__(self, *args):
                return False
            def read(self, size):
                raise http.client.IncompleteRead(b'{"auctions":', 50)

        class BrokenOpener:
            def open(self, request, timeout):
                return BrokenResponse()

        self.client.opener = BrokenOpener()
        with self.assertRaises(app.MonitorError):
            self.client.request_json(app.BASE_URL, {})

    def test_retry_after_date_and_invalid_header(self):
        from email.utils import format_datetime
        future = format_datetime(app.utc_now() + timedelta(seconds=900), usegmt=True)
        self.assertIn(app.retry_after_seconds({"Retry-After": future}), range(898, 902))
        self.assertEqual(app.retry_after_seconds({"Retry-After": "nonsense"}), 0)
        self.assertEqual(app.retry_after_seconds({"Retry-After": "-1"}), 0)


@unittest.skipUnless(os.name == "nt", "Windows credential encryption and locks")
class WindowsTests(unittest.TestCase):
    def test_dpapi_credentials_are_encrypted_and_recoverable(self):
        raw = json.dumps({"client_id": "offline-client", "client_secret": "offline-secret"}).encode()
        encrypted = app.protect_secret(raw)
        self.assertNotIn(b"offline-secret", encrypted)
        self.assertEqual(app.protect_secret(encrypted, decrypt=True), raw)
        with tempfile.TemporaryDirectory(prefix="forever-ah-credentials-test-") as temporary:
            path = Path(temporary) / "config.json"
            app.atomic_json(path, {"schema": 1, "credentials_dpapi": base64.b64encode(encrypted).decode()})
            with patch.dict(os.environ, {}, clear=True):
                self.assertEqual(app.load_credentials(path), ("offline-client", "offline-secret"))

    def test_single_instance_lock_is_exclusive_and_released(self):
        with tempfile.TemporaryDirectory(prefix="forever-ah-lock-test-") as temporary:
            with app.InstanceLock(temporary):
                with self.assertRaises(app.MonitorError):
                    with app.InstanceLock(temporary):
                        self.fail("second lock was incorrectly acquired")
            with app.InstanceLock(temporary):
                pass


if __name__ == "__main__":
    unittest.main(verbosity=2)
