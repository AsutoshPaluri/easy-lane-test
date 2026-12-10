"""Reference implementation of the app's core logic, in plain Python.

The iPhone app (ios/Sources/TrafficCore) is a line-by-line port of this
file. Keep the two in step: when you change a rule here, change it there,
and keep the tests in tests/test_trafficcore.py and
ios/Tests/TrafficCoreTests matching.

Nothing in this file talks to the network. The Routes API calls live in
routes_check.py (prototype) and GoogleRoutesProvider.swift (app).

Units: metres, seconds and metres per second inside; mph only at the edges.
"""

from __future__ import annotations

import math
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Callable, Dict, List, Optional, Protocol, Sequence, Tuple

MPS_PER_MPH = 0.44704
METERS_PER_MILE = 1609.344


def mph_to_mps(mph: float) -> float:
    return mph * MPS_PER_MPH


def mps_to_mph(mps: float) -> float:
    return mps / MPS_PER_MPH


# --------------------------------------------------------------------------
# Routes API response pieces
# --------------------------------------------------------------------------

NORMAL = "NORMAL"
SLOW = "SLOW"
TRAFFIC_JAM = "TRAFFIC_JAM"
SPEED_UNSPECIFIED = "SPEED_UNSPECIFIED"


def parse_duration(value: Optional[str]) -> Optional[float]:
    """Routes API durations are strings like "2420s" or "3.5s"."""
    if value is None:
        return None
    text = value.strip()
    if not text.endswith("s"):
        raise ValueError(f"unexpected duration format: {value!r}")
    return float(text[:-1])


@dataclass(frozen=True)
class SpeedInterval:
    start_index: int  # inclusive polyline point index (omitted in JSON means 0)
    end_index: int  # exclusive polyline point index
    speed: str


def parse_speed_intervals(raw: Optional[Sequence[dict]]) -> List[SpeedInterval]:
    out: List[SpeedInterval] = []
    for item in raw or []:
        out.append(
            SpeedInterval(
                start_index=int(item.get("startPolylinePointIndex", 0)),
                end_index=int(item.get("endPolylinePointIndex", 0)),
                speed=str(item.get("speed", SPEED_UNSPECIFIED)),
            )
        )
    return out


# --------------------------------------------------------------------------
# Polyline helpers (Google encoded polyline, precision 5)
# --------------------------------------------------------------------------

LatLng = Tuple[float, float]


def decode_polyline(encoded: str) -> List[LatLng]:
    points: List[LatLng] = []
    index = 0
    lat = 0
    lng = 0
    length = len(encoded)
    while index < length:
        deltas = []
        for _ in range(2):
            result = 0
            shift = 0
            while True:
                if index >= length:
                    raise ValueError("truncated polyline")
                byte = ord(encoded[index]) - 63
                index += 1
                result |= (byte & 0x1F) << shift
                shift += 5
                if byte < 0x20:
                    break
            deltas.append(~(result >> 1) if (result & 1) else (result >> 1))
        lat += deltas[0]
        lng += deltas[1]
        points.append((lat / 1e5, lng / 1e5))
    return points


def haversine_m(a: LatLng, b: LatLng) -> float:
    r = 6371008.8
    lat1, lon1 = math.radians(a[0]), math.radians(a[1])
    lat2, lon2 = math.radians(b[0]), math.radians(b[1])
    dlat = lat2 - lat1
    dlon = lon2 - lon1
    h = math.sin(dlat / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
    return 2 * r * math.asin(min(1.0, math.sqrt(h)))


def cumulative_distances(points: Sequence[LatLng]) -> List[float]:
    """Distance in metres from the first point to each point."""
    out = [0.0] * len(points)
    for i in range(1, len(points)):
        out[i] = out[i - 1] + haversine_m(points[i - 1], points[i])
    return out


# --------------------------------------------------------------------------
# Finding the jam ahead
# --------------------------------------------------------------------------


@dataclass(frozen=True)
class Jam:
    distance_to_start_m: float  # from the route's origin (the driver at call time)
    length_m: float
    start_point: LatLng
    end_point: LatLng


def first_jam(points: Sequence[LatLng], intervals: Sequence[SpeedInterval],
              min_length_m: float = 200.0) -> Optional[Jam]:
    """First TRAFFIC_JAM stretch along the route, merging touching jam intervals.

    Jams shorter than min_length_m are ignored as noise (a single slow
    junction, for example).
    """
    if len(points) < 2:
        return None
    cum = cumulative_distances(points)
    last = len(points) - 1
    ordered = sorted(intervals, key=lambda iv: iv.start_index)
    i = 0
    while i < len(ordered):
        iv = ordered[i]
        if iv.speed != TRAFFIC_JAM:
            i += 1
            continue
        start = max(0, min(iv.start_index, last))
        end = max(0, min(iv.end_index, last))
        j = i + 1
        while j < len(ordered) and ordered[j].speed == TRAFFIC_JAM and ordered[j].start_index <= end:
            end = max(end, max(0, min(ordered[j].end_index, last)))
            j += 1
        length = cum[end] - cum[start]
        if length >= min_length_m:
            return Jam(
                distance_to_start_m=cum[start],
                length_m=length,
                start_point=points[start],
                end_point=points[end],
            )
        i = j
    return None


@dataclass(frozen=True)
class TrafficSpan:
    speed: str
    points: List[LatLng]  # consecutive spans share their joining point


def traffic_spans(points: Sequence[LatLng], intervals: Sequence[SpeedInterval]) -> List[TrafficSpan]:
    """Splits the route into stretches of one speed category, for drawing on the map.

    Gaps between intervals (and a route with no intervals) come back as
    SPEED_UNSPECIFIED. Touching stretches of the same speed are merged.
    """
    if len(points) < 2:
        return []
    last = len(points) - 1
    out: List[TrafficSpan] = []
    bounds: List[list] = []  # [start, end, speed]

    def add(start: int, end: int, speed: str) -> None:
        if bounds and bounds[-1][2] == speed and bounds[-1][1] == start:
            bounds[-1][1] = end
        else:
            bounds.append([start, end, speed])

    cursor = 0
    for iv in sorted(intervals, key=lambda iv: iv.start_index):
        start = max(0, min(iv.start_index, last))
        end = max(0, min(iv.end_index, last))
        if end <= cursor or end <= start:
            continue
        start = max(start, cursor)
        if start > cursor:
            add(cursor, start, SPEED_UNSPECIFIED)
        add(start, end, iv.speed)
        cursor = end
    if cursor < last:
        add(cursor, last, SPEED_UNSPECIFIED)
    for start, end, speed in bounds:
        out.append(TrafficSpan(speed=speed, points=list(points[start:end + 1])))
    return out


# --------------------------------------------------------------------------
# Speed advice (Asutosh's rules)
# --------------------------------------------------------------------------


@dataclass(frozen=True)
class AdviceConfig:
    floor_below_limit_mph: float = 5.0  # never suggest lower than limit - 5
    min_change_mph: float = 2.0  # don't bother for less than this
    min_current_speed_mph: float = 20.0  # no advice in slow traffic or parking lots
    lookahead_m: float = 5 * METERS_PER_MILE  # driver-set distance ahead


@dataclass(frozen=True)
class SpeedAdvice:
    kind: str  # "none", "ease_off", "traffic_ahead"
    target_mph: Optional[int] = None
    distance_to_jam_m: Optional[float] = None
    reason: str = ""
    lane_hint: bool = False  # "move to the right lane when it's safe"


def advise_speed(
    distance_to_jam_m: float,
    seconds_until_clear: Optional[float],
    current_speed_mps: float,
    speed_limit_mph: float,
    flow_speed_mph: Optional[float] = None,
    config: AdviceConfig = AdviceConfig(),
) -> SpeedAdvice:
    """target = distance to jam / time until clear, clamped by the rules.

    Rules:
    - never above the speed limit
    - never above the driver's current speed
    - never below (limit - 5 mph)
    - never below traffic flow, when a flow speed is known
    - right-lane advice only ever as "when it's safe"
    """
    current_mph = mps_to_mph(max(0.0, current_speed_mps))

    if distance_to_jam_m <= 0:
        return SpeedAdvice("none", reason="at or past the jam")
    if distance_to_jam_m > config.lookahead_m:
        return SpeedAdvice("none", reason="jam beyond lookahead")
    if current_mph < config.min_current_speed_mph:
        return SpeedAdvice("none", reason="driving too slowly for advice")

    if seconds_until_clear is None:
        # We know where the jam is but not when it clears: awareness only.
        return SpeedAdvice("traffic_ahead", distance_to_jam_m=distance_to_jam_m,
                           reason="clear time unknown", lane_hint=True)
    if seconds_until_clear <= 0:
        return SpeedAdvice("none", reason="jam expected to have cleared")

    arrival_s = distance_to_jam_m / max(current_speed_mps, 0.1)
    if arrival_s >= seconds_until_clear:
        return SpeedAdvice("none", reason="you reach it after it clears at this speed")

    raw_mph = mps_to_mph(distance_to_jam_m / seconds_until_clear)
    upper = min(speed_limit_mph, current_mph)
    lower = speed_limit_mph - config.floor_below_limit_mph
    if flow_speed_mph is not None:
        lower = max(lower, flow_speed_mph)
    if lower > upper:
        return SpeedAdvice("traffic_ahead", distance_to_jam_m=distance_to_jam_m,
                           reason="already at or below the lowest allowed speed", lane_hint=True)

    target = max(lower, min(upper, raw_mph))
    rounded = int(math.floor(target + 0.5))  # half rounds up, same as JS Math.round and the Swift port
    if rounded > upper:
        rounded = int(math.floor(upper))
    if rounded < lower:
        rounded = int(math.ceil(lower))
    if rounded > upper:
        # No whole-number speed fits between the floor and the ceiling.
        return SpeedAdvice("traffic_ahead", distance_to_jam_m=distance_to_jam_m,
                           reason="no whole-mph target fits the rules", lane_hint=True)
    if current_mph - rounded < config.min_change_mph:
        return SpeedAdvice("none", reason="change too small to be worth it")
    return SpeedAdvice("ease_off", target_mph=rounded, distance_to_jam_m=distance_to_jam_m,
                       reason="reach the jam as it clears", lane_hint=True)


# --------------------------------------------------------------------------
# Call budget (his caps: 4,000 Pro and 800 Enterprise a month)
# --------------------------------------------------------------------------

ESSENTIALS = "essentials"
PRO = "pro"
ENTERPRISE = "enterprise"


@dataclass
class BudgetLimits:
    monthly: Dict[str, int] = field(default_factory=lambda: {ESSENTIALS: 8000, PRO: 4000, ENTERPRISE: 800})
    daily: Dict[str, int] = field(default_factory=lambda: {ESSENTIALS: 260, PRO: 130, ENTERPRISE: 26})


class CallBudget:
    """Counts calls per SKU per UTC day and month (Google bills by month).

    `state` is a plain dict so it can be saved as JSON (prototype) or in
    UserDefaults (app). This is a client-side guard; the Cloud Console
    quota is the hard backstop.
    """

    def __init__(self, limits: Optional[BudgetLimits] = None, state: Optional[dict] = None):
        self.limits = limits or BudgetLimits()
        self.state = state if state is not None else {}

    @staticmethod
    def _keys(now: datetime) -> Tuple[str, str]:
        now = now.astimezone(timezone.utc)
        return now.strftime("%Y-%m"), now.strftime("%Y-%m-%d")

    def used(self, sku: str, now: datetime) -> Tuple[int, int]:
        month, day = self._keys(now)
        m = self.state.get("month", {})
        d = self.state.get("day", {})
        month_used = m.get("counts", {}).get(sku, 0) if m.get("key") == month else 0
        day_used = d.get("counts", {}).get(sku, 0) if d.get("key") == day else 0
        return month_used, day_used

    def can_spend(self, sku: str, now: datetime, count: int = 1) -> bool:
        month_used, day_used = self.used(sku, now)
        return (month_used + count <= self.limits.monthly.get(sku, 0)
                and day_used + count <= self.limits.daily.get(sku, 0))

    def record(self, sku: str, now: datetime, count: int = 1) -> None:
        month, day = self._keys(now)
        for bucket, key in (("month", month), ("day", day)):
            entry = self.state.get(bucket)
            if not entry or entry.get("key") != key:
                entry = {"key": key, "counts": {}}
                self.state[bucket] = entry
            entry["counts"][sku] = entry["counts"].get(sku, 0) + count


# --------------------------------------------------------------------------
# Tiered monitor (Pro watches, one Enterprise call locates, Pro probes clear time)
# --------------------------------------------------------------------------


@dataclass(frozen=True)
class RouteCheck:
    duration_s: float
    static_duration_s: float
    points: Tuple[LatLng, ...] = ()
    intervals: Tuple[SpeedInterval, ...] = ()
    alternative_durations_s: Tuple[float, ...] = ()

    @property
    def delay_s(self) -> float:
        return max(0.0, self.duration_s - self.static_duration_s)


class TrafficProvider(Protocol):
    """Any traffic source (Google now; TomTom or HERE later) implements this."""

    def check_delay(self, origin: LatLng, destination: str, departure_offset_s: float = 0.0,
                    alternatives: bool = False) -> RouteCheck: ...  # Pro on Google

    def locate_traffic(self, origin: LatLng, destination: str) -> RouteCheck: ...  # Enterprise on Google

    def check_segment(self, start: LatLng, end: LatLng, departure_offset_s: float) -> RouteCheck: ...  # Pro on Google

    def sku_for(self, operation: str) -> str: ...


@dataclass(frozen=True)
class MonitorConfig:
    watch_interval_s: float = 120.0  # Pro check every 2 minutes when delay is building
    calm_interval_s: float = 240.0  # adaptive: every 4 minutes while the road is clear
    calm_delay_s: float = 60.0  # below this the road counts as clear
    min_delay_s: float = 180.0  # feature stays off below this
    jump_s: float = 120.0  # delay must grow this much over the trip's lowest
    max_locates_per_trip: int = 2
    locate_cooldown_s: float = 600.0
    probe_offsets_s: Tuple[float, ...] = (300.0, 600.0, 900.0, 1200.0)
    cleared_ratio: float = 0.2  # segment counts as clear when delay <= 20% of static...
    cleared_floor_s: float = 30.0  # ...or <= 30 s, whichever is larger
    faster_route_min_saving_s: float = 300.0
    advice: AdviceConfig = AdviceConfig()


@dataclass(frozen=True)
class TickInput:
    now: datetime
    location: LatLng
    speed_mps: float
    odometer_m: float  # distance driven this trip, from the phone
    speed_limit_mph: float  # driver-set per route in phase 1


@dataclass
class TrackedJam:
    jam: Jam
    odometer_at_locate_m: float
    clear_at: Optional[datetime] = None
    probed: bool = False

    def distance_remaining(self, odometer_m: float) -> float:
        return self.jam.distance_to_start_m - (odometer_m - self.odometer_at_locate_m)


@dataclass
class MonitorEvent:
    kind: str  # "delay", "jam_located", "advice", "faster_route", "jam_cleared", "budget_exhausted", "error"
    detail: dict = field(default_factory=dict)


class TrafficMonitor:
    def __init__(self, provider: TrafficProvider, budget: CallBudget, destination: str,
                 config: MonitorConfig = MonitorConfig()):
        self.provider = provider
        self.budget = budget
        self.destination = destination
        self.config = config
        self.last_check: Optional[datetime] = None
        self.last_delay: Optional[float] = None
        self.lowest_delay: Optional[float] = None
        self.locates_this_trip = 0
        self.last_locate: Optional[datetime] = None
        self.jam: Optional[TrackedJam] = None
        self.last_advice: Optional[SpeedAdvice] = None
        self.budget_warned = False

    # ---- helpers -------------------------------------------------------

    def _spend(self, operation: str, now: datetime) -> bool:
        sku = self.provider.sku_for(operation)
        if not self.budget.can_spend(sku, now):
            return False
        self.budget.record(sku, now)  # count before the call: a failed call may still bill
        return True

    def _interval(self) -> float:
        if self.last_delay is not None and self.last_delay < self.config.calm_delay_s:
            return self.config.calm_interval_s
        return self.config.watch_interval_s

    def _is_cleared(self, check: RouteCheck) -> bool:
        allowed = max(self.config.cleared_floor_s, self.config.cleared_ratio * check.static_duration_s)
        return check.delay_s <= allowed

    def _probe_clear_time(self, now: datetime, events: List[MonitorEvent]) -> None:
        assert self.jam is not None
        self.jam.probed = True
        for offset in self.config.probe_offsets_s:
            if not self._spend("check_segment", now):
                events.append(MonitorEvent("budget_exhausted", {"sku": self.provider.sku_for("check_segment")}))
                return
            try:
                check = self.provider.check_segment(self.jam.jam.start_point, self.jam.jam.end_point, offset)
            except Exception as exc:  # network or API error: give up on the estimate
                events.append(MonitorEvent("error", {"operation": "check_segment", "message": str(exc)}))
                return
            if self._is_cleared(check):
                self.jam.clear_at = datetime.fromtimestamp(now.timestamp() + offset, tz=timezone.utc)
                return
        # Not clear within the longest probe: leave clear_at unknown (awareness only).

    # ---- main step ----------------------------------------------------

    def tick(self, inp: TickInput) -> List[MonitorEvent]:
        events: List[MonitorEvent] = []
        due = self.last_check is None or (inp.now - self.last_check).total_seconds() >= self._interval()

        if due:
            if self._spend("check_delay", inp.now):
                self.last_check = inp.now
                try:
                    check = self.provider.check_delay(inp.location, self.destination)
                except Exception as exc:
                    events.append(MonitorEvent("error", {"operation": "check_delay", "message": str(exc)}))
                    check = None
                if check is not None:
                    delay = check.delay_s
                    first_check = self.lowest_delay is None
                    self.last_delay = delay
                    self.lowest_delay = delay if self.lowest_delay is None else min(self.lowest_delay, delay)
                    events.append(MonitorEvent("delay", {"delay_s": delay}))
                    if self.jam is not None and delay < self.config.calm_delay_s:
                        self.jam = None
                        events.append(MonitorEvent("jam_cleared", {}))
                    elif self.jam is None and self._should_locate(delay, inp.now, first_check):
                        self._locate(inp, events)
            elif not self.budget_warned:
                self.budget_warned = True
                events.append(MonitorEvent("budget_exhausted", {"sku": self.provider.sku_for("check_delay")}))

        if self.jam is not None:
            remaining = self.jam.distance_remaining(inp.odometer_m)
            if remaining <= 0:
                self.jam = None
            else:
                if not self.jam.probed and remaining <= self.config.advice.lookahead_m:
                    self._probe_clear_time(inp.now, events)
                seconds_left = None
                if self.jam.clear_at is not None:
                    seconds_left = (self.jam.clear_at - inp.now).total_seconds()
                advice = advise_speed(remaining, seconds_left, inp.speed_mps, inp.speed_limit_mph,
                                      config=self.config.advice)
                if advice.kind != "none":
                    events.append(MonitorEvent("advice", {"advice": advice}))
                self.last_advice = advice
        return events

    def _should_locate(self, delay: float, now: datetime, first_check: bool) -> bool:
        c = self.config
        if delay < c.min_delay_s:
            return False
        jumped = self.lowest_delay is not None and delay - self.lowest_delay >= c.jump_s
        # A trip that starts with a big delay already has no "jump" to see,
        # so the first check of a trip may locate when the delay is large.
        started_bad = first_check and delay >= c.min_delay_s + c.jump_s
        if not (jumped or started_bad):
            return False
        if self.locates_this_trip >= c.max_locates_per_trip:
            return False
        if self.last_locate is not None and (now - self.last_locate).total_seconds() < c.locate_cooldown_s:
            return False
        return True

    def _locate(self, inp: TickInput, events: List[MonitorEvent]) -> None:
        if not self._spend("locate_traffic", inp.now):
            events.append(MonitorEvent("budget_exhausted", {"sku": self.provider.sku_for("locate_traffic")}))
            return
        self.locates_this_trip += 1
        self.last_locate = inp.now
        try:
            check = self.provider.locate_traffic(inp.location, self.destination)
        except Exception as exc:
            events.append(MonitorEvent("error", {"operation": "locate_traffic", "message": str(exc)}))
            return
        jam = first_jam(check.points, check.intervals)
        if jam is None:
            events.append(MonitorEvent("no_jam_found", {}))
            return
        self.jam = TrackedJam(jam=jam, odometer_at_locate_m=inp.odometer_m)
        events.append(MonitorEvent("jam_located", {"distance_m": jam.distance_to_start_m, "length_m": jam.length_m}))
        # One Pro call with alternatives to see whether another route is faster.
        if self._spend("check_delay", inp.now):
            try:
                alt = self.provider.check_delay(inp.location, self.destination, alternatives=True)
            except Exception as exc:
                events.append(MonitorEvent("error", {"operation": "alternatives", "message": str(exc)}))
                return
            if alt.alternative_durations_s:
                best = min(alt.alternative_durations_s)
                saving = alt.duration_s - best
                if saving >= self.config.faster_route_min_saving_s:
                    events.append(MonitorEvent("faster_route", {"saving_s": saving}))
