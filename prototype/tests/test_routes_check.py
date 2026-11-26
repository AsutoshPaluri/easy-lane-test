"""Offline tests for routes_check.py. No network: requests.post is replaced."""

import io
import json
import os
import sys
import tempfile
import unittest
from contextlib import redirect_stdout, redirect_stderr
from datetime import datetime, timezone
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

import routes_check as R  # noqa: E402
import trafficcore as T  # noqa: E402

FIXTURE = json.loads((HERE / "fixtures" / "traffic_response.json").read_text())


class BuildRequestTests(unittest.TestCase):
    def test_pro_only_has_no_polyline_traffic(self):
        body, mask = R.build_request("A", "B", False, 0, datetime(2026, 11, 26, tzinfo=timezone.utc))
        self.assertNotIn("extraComputations", body)
        self.assertNotIn("departureTime", body)
        self.assertEqual(body["routingPreference"], "TRAFFIC_AWARE")
        self.assertEqual(mask, "routes.duration,routes.staticDuration,routes.distanceMeters")

    def test_traffic_and_future_departure(self):
        body, mask = R.build_request("37.5,-121.2", "B", True, 15, datetime(2026, 11, 26, 3, 0, tzinfo=timezone.utc))
        self.assertEqual(body["extraComputations"], ["TRAFFIC_ON_POLYLINE"])
        self.assertEqual(body["departureTime"], "2026-11-26T03:15:00Z")
        self.assertEqual(body["origin"], {"location": {"latLng": {"latitude": 37.5, "longitude": -121.2}}})
        self.assertIn("routes.travelAdvisory.speedReadingIntervals", mask)


class SummarizeTests(unittest.TestCase):
    def test_fixture(self):
        out = "\n".join(R.summarize(FIXTURE))
        self.assertIn("Delay: 8.3 min (500 s)", out)
        self.assertIn("1 TRAFFIC_JAM", out)
        self.assertIn("starts 3.00 mi in, 1.00 mi long", out)

    def test_empty(self):
        self.assertIn("No route returned", R.summarize({})[0])


class LedgerTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.ledger = Path(self.tmp.name) / "ledger.json"
        self.patch = mock.patch.object(R, "LEDGER", self.ledger)
        self.patch.start()

    def tearDown(self):
        self.patch.stop()
        self.tmp.cleanup()

    def test_refuses_at_cap_without_calling(self):
        now = datetime.now(timezone.utc)
        b = T.CallBudget()
        b.record(T.ENTERPRISE, now, b.limits.daily[T.ENTERPRISE])
        self.ledger.write_text(json.dumps(b.state))
        with mock.patch.dict(os.environ, {"GOOGLE_MAPS_API_KEY": "x"}), \
                mock.patch.object(R.requests, "post") as post, redirect_stderr(io.StringIO()):
            self.assertEqual(R.main(["A", "B"]), 3)
            post.assert_not_called()

    def test_counts_a_call(self):
        resp = mock.Mock(ok=True, status_code=200)
        resp.json.return_value = FIXTURE
        with mock.patch.dict(os.environ, {"GOOGLE_MAPS_API_KEY": "x"}), \
                mock.patch.object(R.requests, "post", return_value=resp) as post, redirect_stdout(io.StringIO()):
            self.assertEqual(R.main(["A", "B", "--pro-only"]), 0)
            headers = post.call_args.kwargs["headers"]
            self.assertEqual(headers["X-Goog-Api-Key"], "x")
        saved = T.CallBudget(state=json.loads(self.ledger.read_text()))
        self.assertEqual(saved.used(T.PRO, datetime.now(timezone.utc)), (1, 1))


if __name__ == "__main__":
    unittest.main()
