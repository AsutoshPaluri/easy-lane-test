#!/usr/bin/env python3
"""Cost model behind COSTS.md. Run it to regenerate the numbers:

    python3 cost_model.py

Prices: Google Maps Platform pricing page, read 2026-11-26 (page dated
2026-11-17). USD per 1,000 billable events after the monthly free cap.
Re-check https://developers.google.com/maps/billing-and-pricing/pricing
before relying on them.
"""

from __future__ import annotations

from dataclasses import dataclass

# (free cap, [(tier upper bound in events, price per 1,000), ...])
PRICES = {
    "pro": (5_000, [(100_000, 10.00), (500_000, 8.00), (1_000_000, 6.00), (5_000_000, 3.00), (float("inf"), 0.75)]),
    "enterprise": (1_000, [(100_000, 15.00), (500_000, 12.00), (1_000_000, 9.00), (5_000_000, 4.50), (float("inf"), 1.14)]),
    "essentials": (10_000, [(100_000, 5.00), (500_000, 4.00), (1_000_000, 3.00), (5_000_000, 1.50), (float("inf"), 0.38)]),
}

BUDGET = 50.00  # Asutosh's absolute monthly budget
APPLE_PER_MONTH = 99 / 12  # Apple Developer Program, $99 a year, needed for TestFlight / App Store
HOSTING_PER_MONTH = 0.0  # Cloudflare Workers free plan (100,000 requests a day); paid plan is $5/month
APPLE_COMMISSION = 0.15  # App Store Small Business Program rate
TRIPS_PER_MONTH = 44  # two commute trips a day, 22 workdays

# Maps (checked 2026-12-10). The map shows Routes results, so it must be Google's map.
# Web page: Maps JavaScript API, Dynamic Maps SKU, 10,000 free loads a month, then $7 per 1,000.
# iOS app: Maps SDK for iOS, "all mobile usage ... is unlimited" (no charge for map loads).
DYNAMIC_MAPS_FREE = 10_000
DYNAMIC_MAPS_PER_K = 7.00
MAP_LOADS_PER_TRIP_WEB = 1  # the page loads the map once, at Start, and reuses it


def web_map_cost(users: int, trips: int = TRIPS_PER_MONTH) -> float:
    loads = users * trips * MAP_LOADS_PER_TRIP_WEB
    return max(0.0, loads - DYNAMIC_MAPS_FREE) / 1000 * DYNAMIC_MAPS_PER_K


def sku_cost(sku: str, events: float) -> float:
    """Monthly cost for `events` billable events of one SKU.

    The free cap covers the first events; billing then runs from the cap up
    to 100,000 at the first-tier price (the table's first tier reads
    "Cap-100,000"), then each later tier at its own price.
    """
    free, tiers = PRICES[sku]
    if events <= free:
        return 0.0
    cost = 0.0
    lower = free
    for upper, per_k in tiers:
        if events <= lower:
            break
        in_tier = min(events, upper) - lower
        if in_tier > 0:
            cost += in_tier / 1000 * per_k
        lower = max(lower, upper)
    return cost


@dataclass(frozen=True)
class Profile:
    name: str
    watch_pro_per_trip: float  # Pro delay checks while driving
    locates_per_trip: float  # Enterprise calls (traffic on polyline)
    followup_pro_per_locate: float  # 1 alternatives call + clear-time probes (avg)

    @property
    def pro_per_month(self) -> float:
        return TRIPS_PER_MONTH * (self.watch_pro_per_trip + self.locates_per_trip * self.followup_pro_per_locate)

    @property
    def enterprise_per_month(self) -> float:
        return TRIPS_PER_MONTH * self.locates_per_trip

    def list_price(self) -> float:
        """Cost per user at list price with no free cap (the marginal cost at scale)."""
        return self.pro_per_month / 1000 * 10 + self.enterprise_per_month / 1000 * 15


PROFILES = [
    # 40-minute trip, Pro every 2 min, the 2-locate cap hit every trip, 3 follow-up Pro calls each.
    Profile("heavy (design as discussed)", 20, 2, 3),
    # Adaptive polling: every 4 min while clear, 2 min when building; a jam every other trip.
    Profile("typical (adaptive)", 12, 0.5, 3),
    # Lean: check at trip start, then every ~6 min; a jam every other trip.
    Profile("lean (subscription target)", 7, 0.5, 3),
]


def api_cost(users: int, p: Profile) -> float:
    return sku_cost("pro", users * p.pro_per_month) + sku_cost("enterprise", users * p.enterprise_per_month)


def max_users_under(budget_for_api: float, p: Profile) -> int:
    n = 0
    while api_cost(n + 1, p) <= budget_for_api + 1e-9:
        n += 1
        if n > 100_000:
            break
    return n


def max_users_under_personal_caps(p: Profile, pro_cap=4000, ent_cap=800) -> int:
    n = 0
    while (n + 1) * p.pro_per_month <= pro_cap and (n + 1) * p.enterprise_per_month <= ent_cap:
        n += 1
    return n


def shared_segment_pro_calls(segments: int, active_hours: float, checks_per_hour: float = 30) -> float:
    return segments * active_hours * checks_per_hour


def main() -> None:
    print("Per-user monthly calls and cost")
    for p in PROFILES:
        print(f"  {p.name}: {p.pro_per_month:.0f} Pro + {p.enterprise_per_month:.0f} Enterprise; "
              f"list price ${p.list_price():.2f}/user/month")

    print("\nPhases")
    heavy = PROFILES[0]
    for users, label in ((1, "phase 1 (you)"), (2, "phase 2 (you + 1 tester, one key)")):
        pro, ent = users * heavy.pro_per_month, users * heavy.enterprise_per_month
        print(f"  {label}: {pro:.0f} Pro, {ent:.0f} Enterprise -> API ${api_cost(users, heavy):.2f}")

    print("\nUsers that fit")
    api_budget = BUDGET - APPLE_PER_MONTH - HOSTING_PER_MONTH
    print(f"  API budget after Apple ${APPLE_PER_MONTH:.2f} and hosting ${HOSTING_PER_MONTH:.2f}: ${api_budget:.2f}")
    for p in PROFILES:
        n_caps = max_users_under_personal_caps(p)
        n_free = max_users_under(0.0, p)
        n_budget = max_users_under(api_budget, p)
        cost = api_cost(n_budget, p) + APPLE_PER_MONTH + HOSTING_PER_MONTH
        print(f"  {p.name}: {n_caps} under your 4,000/800 caps, {n_free} at $0 API (Google free caps), "
              f"{n_budget} under $50 total (${cost:.2f})")

    print("\nShared per-road checks (cost does not grow with users)")
    allowed_pro = 5_000 + api_budget / 10 * 1000
    print(f"  Pro calls allowed under $50: {allowed_pro:.0f} -> {allowed_pro / 30:.0f} segment-hours at one check per 2 min")
    for segs, hours in ((3, 88), (10, 88), (50, 88)):
        calls = shared_segment_pro_calls(segs, hours)
        typical = PROFILES[1]
        print(f"  {segs} segments x {hours} h: {calls:.0f} Pro -> ${sku_cost('pro', calls):.2f}; "
              f"break-even vs per-user at {calls / typical.pro_per_month:.0f} typical users")

    print("\nMap")
    print(f"  Web page: {MAP_LOADS_PER_TRIP_WEB} map load a trip -> {TRIPS_PER_MONTH} a month per user; "
          f"{DYNAMIC_MAPS_FREE // TRIPS_PER_MONTH} users fit in the {DYNAMIC_MAPS_FREE:,} free loads "
          f"(2 users: ${web_map_cost(2):.2f}, 50 users: ${web_map_cost(50):.2f})")
    print("  iOS app: Maps SDK for iOS map loads are free and unlimited -> $0")

    print("\nSubscriptions (Apple keeps 15%)")
    for price in (1.99, 2.99, 4.99):
        net = price * (1 - APPLE_COMMISSION)
        covered = [p.name.split(" ")[0] for p in PROFILES if p.list_price() <= net]
        print(f"  ${price:.2f} -> ${net:.2f} net per subscriber; covers list cost of: {', '.join(covered) or 'none'}")


if __name__ == "__main__":
    main()
