#!/usr/bin/env python3
"""One traffic-aware Routes API computeRoutes call, printed as delay and jams.

Usage:
  export GOOGLE_MAPS_API_KEY=...        # never put the key in a file in this repo
  python3 routes_check.py "Lathrop, CA" "Tracy, CA"
  python3 routes_check.py "37.81,-121.28" "Tracy, CA" --pro-only
  python3 routes_check.py ORIGIN DEST --depart-in 15      # traffic forecast 15 min from now
  python3 routes_check.py ORIGIN DEST --dry-run           # print the request, call nothing
  python3 routes_check.py --from-file saved_response.json # parse a saved response, call nothing

Billing (Google's SKU page, read 2026-11-26): TRAFFIC_AWARE routing bills as
Compute Routes Pro; adding traffic on the polyline bills as Enterprise. By
default this script asks for traffic on the polyline (Enterprise) so it can
show where the jams are. --pro-only skips that and bills as Pro.

Every real call is counted in .call_ledger.json next to this script and the
script refuses to run past Asutosh's caps (Pro 130 a day / 4,000 a month,
Enterprise 26 a day / 800 a month).
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

import requests

sys.path.insert(0, str(Path(__file__).resolve().parent))
import trafficcore as T  # noqa: E402

ENDPOINT = "https://routes.googleapis.com/directions/v2:computeRoutes"
LEDGER = Path(__file__).resolve().parent / ".call_ledger.json"
LATLNG = re.compile(r"^\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*$")

BASE_FIELDS = ["routes.duration", "routes.staticDuration", "routes.distanceMeters"]
TRAFFIC_FIELDS = ["routes.polyline.encodedPolyline", "routes.travelAdvisory.speedReadingIntervals"]


def waypoint(text: str) -> dict:
    m = LATLNG.match(text)
    if m:
        lat, lng = float(m.group(1)), float(m.group(2))
        if not (-90 <= lat <= 90 and -180 <= lng <= 180):
            raise SystemExit(f"Not a valid latitude,longitude: {text}")
        return {"location": {"latLng": {"latitude": lat, "longitude": lng}}}
    return {"address": text}


def build_request(origin: str, destination: str, traffic_on_polyline: bool,
                  depart_in_min: float, now: datetime) -> tuple[dict, str]:
    body: dict = {
        "origin": waypoint(origin),
        "destination": waypoint(destination),
        "travelMode": "DRIVE",
        "routingPreference": "TRAFFIC_AWARE",
    }
    if depart_in_min > 0:
        # Must be in the future for DRIVE; Google rejects past times except for TRANSIT.
        when = now + timedelta(minutes=depart_in_min)
        body["departureTime"] = when.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    fields = list(BASE_FIELDS)
    if traffic_on_polyline:
        body["extraComputations"] = ["TRAFFIC_ON_POLYLINE"]
        fields += TRAFFIC_FIELDS
    return body, ",".join(fields)


def load_ledger() -> T.CallBudget:
    state = {}
    if LEDGER.exists():
        try:
            state = json.loads(LEDGER.read_text())
        except (OSError, json.JSONDecodeError):
            print("Warning: call ledger unreadable, starting a new one.", file=sys.stderr)
    return T.CallBudget(state=state)


def save_ledger(budget: T.CallBudget) -> None:
    LEDGER.write_text(json.dumps(budget.state, indent=2))


def call_api(body: dict, field_mask: str, api_key: str, timeout_s: float = 20.0) -> dict:
    resp = requests.post(
        ENDPOINT,
        headers={
            "Content-Type": "application/json",
            "X-Goog-Api-Key": api_key,
            "X-Goog-FieldMask": field_mask,
        },
        json=body,
        timeout=timeout_s,
    )
    try:
        data = resp.json()
    except ValueError:
        data = {}
    if not resp.ok:
        message = (data.get("error") or {}).get("message") if isinstance(data, dict) else None
        raise SystemExit(f"Routes API error {resp.status_code}: {message or resp.text[:300]}")
    return data


def summarize(data: dict) -> list[str]:
    routes = data.get("routes") or []
    if not routes:
        return ["No route returned. Check the origin and destination."]
    r = routes[0]
    duration = T.parse_duration(r.get("duration"))
    static = T.parse_duration(r.get("staticDuration"))
    lines = []
    if duration is not None:
        lines.append(f"Duration with traffic: {duration / 60:.1f} min ({duration:.0f} s)")
    if static is not None:
        lines.append(f"Static duration (no traffic): {static / 60:.1f} min ({static:.0f} s)")
    if duration is not None and static is not None:
        delay = max(0.0, duration - static)
        lines.append(f"Delay: {delay / 60:.1f} min ({delay:.0f} s)")
    if r.get("distanceMeters") is not None:
        lines.append(f"Distance: {r['distanceMeters'] / T.METERS_PER_MILE:.1f} mi")

    raw_intervals = (r.get("travelAdvisory") or {}).get("speedReadingIntervals")
    encoded = (r.get("polyline") or {}).get("encodedPolyline")
    if raw_intervals is None:
        lines.append("No traffic intervals in the response (Pro-only call, or no traffic data).")
        return lines
    intervals = T.parse_speed_intervals(raw_intervals)
    jams = [iv for iv in intervals if iv.speed == T.TRAFFIC_JAM]
    lines.append(f"Traffic intervals: {len(intervals)} total, {len(jams)} TRAFFIC_JAM")
    if not jams:
        return lines
    points = T.decode_polyline(encoded) if encoded else []
    cum = T.cumulative_distances(points) if points else []
    last = len(points) - 1
    for iv in jams:
        if points:
            s, e = max(0, min(iv.start_index, last)), max(0, min(iv.end_index, last))
            lines.append(
                f"  TRAFFIC_JAM points {iv.start_index}-{iv.end_index}: starts {cum[s] / T.METERS_PER_MILE:.2f} mi in, "
                f"{(cum[e] - cum[s]) / T.METERS_PER_MILE:.2f} mi long, from {points[s][0]:.5f},{points[s][1]:.5f}"
            )
        else:
            lines.append(f"  TRAFFIC_JAM points {iv.start_index}-{iv.end_index} (no polyline to measure)")
    return lines


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("origin", nargs="?", help='address or "lat,lng"')
    ap.add_argument("destination", nargs="?", help='address or "lat,lng"')
    ap.add_argument("--pro-only", action="store_true", help="skip traffic on polyline (bills as Pro, not Enterprise)")
    ap.add_argument("--depart-in", type=float, default=0.0, metavar="MIN", help="forecast for a departure this many minutes from now")
    ap.add_argument("--dry-run", action="store_true", help="print the request and exit without calling Google")
    ap.add_argument("--from-file", type=Path, help="parse a saved JSON response instead of calling Google")
    ap.add_argument("--raw", action="store_true", help="also print the raw JSON response")
    args = ap.parse_args(argv)

    if args.from_file:
        data = json.loads(args.from_file.read_text())
        print("\n".join(summarize(data)))
        return 0
    if not args.origin or not args.destination:
        ap.error("origin and destination are required unless --from-file is used")
    if args.depart_in < 0:
        ap.error("--depart-in must be zero or positive")

    now = datetime.now(timezone.utc)
    traffic = not args.pro_only
    body, mask = build_request(args.origin, args.destination, traffic, args.depart_in, now)
    sku = T.ENTERPRISE if traffic else T.PRO

    if args.dry_run:
        print(f"POST {ENDPOINT}")
        print(f"X-Goog-FieldMask: {mask}")
        print(f"Expected SKU: Compute Routes {sku.title()}")
        print(json.dumps(body, indent=2))
        return 0

    api_key = os.environ.get("GOOGLE_MAPS_API_KEY", "").strip()
    if not api_key:
        print("Set GOOGLE_MAPS_API_KEY in your environment first.", file=sys.stderr)
        return 2

    budget = load_ledger()
    if not budget.can_spend(sku, now):
        month, day = budget.used(sku, now)
        print(f"Refusing: {sku} cap reached (today {day}, this month {month}).", file=sys.stderr)
        return 3
    budget.record(sku, now)  # count first: a failed call can still bill
    save_ledger(budget)

    data = call_api(body, mask, api_key)
    print("\n".join(summarize(data)))
    month, day = budget.used(sku, now)
    print(f"[{sku}] calls today {day}/{budget.limits.daily[sku]}, this month {month}/{budget.limits.monthly[sku]}")
    if args.raw:
        print(json.dumps(data, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
