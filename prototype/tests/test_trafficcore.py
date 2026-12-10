"""Run with: python3 -m unittest discover -s prototype/tests -t prototype"""

import sys
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import trafficcore as T  # noqa: E402

MILE = T.METERS_PER_MILE
STEP_DEG = 0.1 * MILE / 111195
LINE = tuple((37 + i * STEP_DEG, -121.0) for i in range(51))


class ParsingTests(unittest.TestCase):
    def test_duration(self):
        self.assertEqual(T.parse_duration("2420s"), 2420)
        self.assertEqual(T.parse_duration("3.5s"), 3.5)
        self.assertIsNone(T.parse_duration(None))
        with self.assertRaises(ValueError):
            T.parse_duration("12")

    def test_polyline_google_example(self):
        self.assertEqual(T.decode_polyline("_p~iF~ps|U_ulLnnqC_mqNvxq`@"),
                         [(38.5, -120.2), (40.7, -120.95), (43.252, -126.453)])

    def test_missing_start_index_is_zero(self):
        self.assertEqual(T.parse_speed_intervals([{"endPolylinePointIndex": 1, "speed": "NORMAL"}]),
                         [T.SpeedInterval(0, 1, "NORMAL")])


class JamTests(unittest.TestCase):
    def test_merges_touching_jams(self):
        ivs = [T.SpeedInterval(0, 20, T.NORMAL), T.SpeedInterval(20, 25, T.TRAFFIC_JAM),
               T.SpeedInterval(25, 30, T.TRAFFIC_JAM), T.SpeedInterval(30, 50, T.SLOW)]
        jam = T.first_jam(LINE, ivs)
        self.assertAlmostEqual(jam.distance_to_start_m, 2 * MILE, delta=5)
        self.assertAlmostEqual(jam.length_m, MILE, delta=5)

    def test_ignores_tiny_jam(self):
        self.assertIsNone(T.first_jam(LINE, [T.SpeedInterval(10, 11, T.TRAFFIC_JAM)]))


class TrafficSpanTests(unittest.TestCase):
    def test_splits_and_merges_by_speed(self):
        ivs = [T.SpeedInterval(0, 20, T.NORMAL), T.SpeedInterval(20, 25, T.TRAFFIC_JAM),
               T.SpeedInterval(25, 30, T.TRAFFIC_JAM), T.SpeedInterval(30, 50, T.SLOW)]
        spans = T.traffic_spans(LINE, ivs)
        self.assertEqual([s.speed for s in spans], [T.NORMAL, T.TRAFFIC_JAM, T.SLOW])
        self.assertEqual([len(s.points) for s in spans], [21, 11, 21])
        self.assertEqual(spans[0].points[-1], spans[1].points[0])  # no gap in the line

    def test_gaps_and_no_intervals_are_unspecified(self):
        spans = T.traffic_spans(LINE, [T.SpeedInterval(10, 20, T.SLOW)])
        self.assertEqual([s.speed for s in spans], [T.SPEED_UNSPECIFIED, T.SLOW, T.SPEED_UNSPECIFIED])
        self.assertEqual([s.speed for s in T.traffic_spans(LINE, [])], [T.SPEED_UNSPECIFIED])
        self.assertEqual(T.traffic_spans(LINE[:1], []), [])

    def test_clamps_out_of_range_indices(self):
        spans = T.traffic_spans(LINE, [T.SpeedInterval(40, 999, T.TRAFFIC_JAM)])
        self.assertEqual(spans[-1].speed, T.TRAFFIC_JAM)
        self.assertEqual(spans[-1].points[-1], LINE[-1])


class AdviceTests(unittest.TestCase):
    mph = staticmethod(T.mph_to_mps)

    def test_ease_off_clamped_to_floor(self):
        a = T.advise_speed(3 * MILE, 190, self.mph(65), 65)
        self.assertEqual((a.kind, a.target_mph, a.lane_hint), ("ease_off", 60, True))

    def test_never_above_limit(self):
        a = T.advise_speed(3 * MILE, 175, self.mph(70), 65)
        self.assertEqual(a.kind, "ease_off")
        self.assertLessEqual(a.target_mph, 65)

    def test_arrive_after_clear(self):
        self.assertEqual(T.advise_speed(3 * MILE, 100, self.mph(65), 65).kind, "none")

    def test_at_floor_awareness(self):
        self.assertEqual(T.advise_speed(3 * MILE, 600, self.mph(58), 65).kind, "traffic_ahead")

    def test_small_change_skipped(self):
        self.assertEqual(T.advise_speed(3 * MILE, 600, self.mph(61), 65).kind, "none")

    def test_flow_floor(self):
        self.assertEqual(T.advise_speed(3 * MILE, 600, self.mph(65), 65, flow_speed_mph=62).target_mph, 62)

    def test_unknown_clear_and_limits(self):
        self.assertEqual(T.advise_speed(2 * MILE, None, self.mph(65), 65).kind, "traffic_ahead")
        self.assertEqual(T.advise_speed(9 * MILE, 300, self.mph(65), 65).kind, "none")
        self.assertEqual(T.advise_speed(2 * MILE, 300, self.mph(10), 65).kind, "none")


class BudgetTests(unittest.TestCase):
    def test_caps_and_resets(self):
        b = T.CallBudget(T.BudgetLimits(monthly={T.PRO: 3}, daily={T.PRO: 2}))
        d1 = datetime(2026, 11, 26, 10, tzinfo=timezone.utc)
        b.record(T.PRO, d1)
        b.record(T.PRO, d1)
        self.assertFalse(b.can_spend(T.PRO, d1))
        d2 = d1 + timedelta(days=1)
        self.assertTrue(b.can_spend(T.PRO, d2))
        b.record(T.PRO, d2)
        self.assertFalse(b.can_spend(T.PRO, d2))
        self.assertTrue(b.can_spend(T.PRO, datetime(2026, 12, 1, 0, 0, 1, tzinfo=timezone.utc)))
        self.assertFalse(b.can_spend(T.ENTERPRISE, d2))


class FakeProvider:
    def __init__(self, delay_fn, locate=None, alternatives=None, segment=None):
        self.delay_fn, self.locate, self.alts, self.segment = delay_fn, locate, alternatives, segment
        self.calls = []

    def sku_for(self, op):
        return T.ENTERPRISE if op == "locate_traffic" else T.PRO

    def check_delay(self, origin, destination, departure_offset_s=0.0, alternatives=False):
        self.calls.append("alternatives" if alternatives else "check_delay")
        return self.alts() if alternatives else self.delay_fn()

    def locate_traffic(self, origin, destination):
        self.calls.append("locate_traffic")
        return self.locate()

    def check_segment(self, start, end, departure_offset_s):
        self.calls.append(f"check_segment:{int(departure_offset_s)}")
        return self.segment(departure_offset_s)


class MonitorTests(unittest.TestCase):
    def test_full_flow(self):
        state = {"delay": 30}
        p = FakeProvider(
            lambda: T.RouteCheck(1800 + state["delay"], 1800),
            locate=lambda: T.RouteCheck(2300, 1800, LINE, (T.SpeedInterval(0, 30, T.NORMAL), T.SpeedInterval(30, 40, T.TRAFFIC_JAM))),
            alternatives=lambda: T.RouteCheck(2300, 1800, alternative_durations_s=(1900,)),
            segment=lambda off: T.RouteCheck(100, 90) if off >= 600 else T.RouteCheck(400, 90),
        )
        budget = T.CallBudget()
        m = T.TrafficMonitor(p, budget, "Home")
        t0 = datetime(2026, 11, 26, 17, tzinfo=timezone.utc)
        at = lambda s: t0 + timedelta(seconds=s)  # noqa: E731
        base = dict(location=(37.0, -121.0), speed_mps=T.mph_to_mps(65), speed_limit_mph=65)

        self.assertEqual([e.kind for e in m.tick(T.TickInput(now=at(0), odometer_m=0, **base))], ["delay"])
        self.assertEqual(m.tick(T.TickInput(now=at(130), odometer_m=100, **base)), [])
        state["delay"] = 400
        ev = m.tick(T.TickInput(now=at(250), odometer_m=200, **base))
        kinds = [e.kind for e in ev]
        for k in ("jam_located", "faster_route", "advice"):
            self.assertIn(k, kinds)
        self.assertEqual(p.calls, ["check_delay", "check_delay", "locate_traffic", "alternatives",
                                   "check_segment:300", "check_segment:600"])
        advice = next(e for e in ev if e.kind == "advice").detail["advice"]
        self.assertEqual((advice.kind, advice.target_mph), ("ease_off", 60))
        self.assertEqual(budget.used(T.ENTERPRISE, at(250)), (1, 1))
        self.assertEqual(budget.used(T.PRO, at(250)), (5, 5))
        m.tick(T.TickInput(now=at(260), odometer_m=200 + 3 * MILE + 10, **base))
        self.assertIsNone(m.jam)

    def test_budget_stop(self):
        p = FakeProvider(lambda: T.RouteCheck(100, 100))
        b = T.CallBudget(T.BudgetLimits(monthly={T.PRO: 1}, daily={T.PRO: 1}))
        m = T.TrafficMonitor(p, b, "Home")
        base = dict(location=(37.0, -121.0), speed_mps=30, speed_limit_mph=65, odometer_m=0)
        m.tick(T.TickInput(now=datetime(2026, 11, 26, 17, tzinfo=timezone.utc), **base))
        ev = m.tick(T.TickInput(now=datetime(2026, 11, 26, 17, 10, tzinfo=timezone.utc), **base))
        self.assertEqual([e.kind for e in ev], ["budget_exhausted"])
        self.assertEqual(p.calls, ["check_delay"])


if __name__ == "__main__":
    unittest.main()
