# Costs: keeping the whole app at or under $50 a month

Asutosh's budget: **$50 a month, absolute**, covering APIs, hosting and Apple.
Every number below comes from `prototype/cost_model.py`. Run `python3 prototype/cost_model.py` after changing any assumption.

## 1. Prices used (checked 2026-11-26)

Google Maps Platform pricing page (dated 2026-11-17), in USD per 1,000 billable events:

| SKU | What triggers it | Free each month | First tier (up to 100k) | Next tier (100k–500k) |
|---|---|---|---|---|
| Compute Routes Essentials | basic routes, ≤ 10 waypoints | 10,000 | $5.00 | $4.00 |
| Compute Routes **Pro** | `routingPreference` `TRAFFIC_AWARE` or `TRAFFIC_AWARE_OPTIMAL` (verbatim on the SKU page) | 5,000 | $10.00 | $8.00 |
| Compute Routes **Enterprise** | traffic on polylines (from the SKU page summary, not verbatim, so confirm on the first bill) | 1,000 | $15.00 | $12.00 |
| Navigation SDK, Navigation Request | each destination (per the SKU page summary) | 1,000 | $25.00 | $20.00 |
| Roads, Speed Limits | Asset Tracking customers only | not available | | |
| Dynamic Maps (Maps JavaScript API, web page map) | each map load (checked 2026-12-10) | 10,000 | $7.00 | |
| Maps SDK for iOS (app map) | map loads | unlimited, no charge ("all mobile usage of the Maps SDK for iOS is unlimited") | | |

- One request bills one SKU, the highest-priced feature it uses (SKU page).
- Free caps reset every month and are shared across the whole billing account.

Other fixed costs:

| Item | Cost | Needed when |
|---|---|---|
| Apple Developer Program | $99 a year = **$8.25 a month** | TestFlight for a second tester, and the App Store. A free Apple account can install on your own phone, but the install expires after 7 days and allows 3 devices. |
| GitHub Pages (test web page) | $0 for a public repo | Phases 1–2 |
| Cloudflare Workers, free plan | $0, 100,000 requests a day, 10 ms CPU per request | Phase 3 backend. The paid plan is $5 a month. |
| App Store commission | 15% (Small Business Program) | Phase 3 subscriptions |

**Hosting assumed: $0.** That means GitHub Pages now and the Cloudflare Workers free plan in phase 3.

## 2. Calls per user (derivation)

Assumptions:
- 44 trips a month (2 a day × 22 workdays)
- 40 minutes a trip
- every located jam costs 3 more Pro calls on average (1 for alternatives, plus about 2 clear-time probes out of a maximum of 4)

| Profile | Pro calls per trip | Enterprise per trip | Pro a month | Enterprise a month | Cost per user at list price |
|---|---|---|---|---|---|
| **Heavy** (design as discussed: Pro every 2 min, the 2-locate cap hit every trip) | 20 + 2×3 = 26 | 2 | 44 × 26 = **1,144** | 44 × 2 = **88** | 1,144 × $0.010 + 88 × $0.015 = **$12.76** |
| **Typical** (adaptive: 4 min while clear, a jam every other trip) | 12 + 0.5×3 = 13.5 | 0.5 | **594** | **22** | $5.94 + $0.33 = **$6.27** |
| **Lean** (start of trip, then about every 6 min) | 7 + 1.5 = 8.5 | 0.5 | **374** | **22** | $3.74 + $0.33 = **$4.07** |

"List price" means the cost once the free allowance is used up. That is the real marginal cost at scale.

## 3. Phase by phase

| Phase | Users | Calls a month (heavy) | API cost | Fixed cost | **Total** |
|---|---|---|---|---|---|
| 1: you | 1 | 1,144 Pro, 88 Ent | $0 (under your 4,000 / 800 caps) | $0 (web page, or a free Apple account) | **$0** |
| 2: you + 1 tester, **one key** | 2 | 2,288 Pro, 176 Ent | $0 (still under your caps) | $0 on the web page; $8.25 if you use TestFlight | **$0–$8.25** |

Two testers on one key share the **same** free allowance and your caps. At the heavy profile, your 4,000 Pro cap fits **3 people**.

## 4. How many users fit under $50, without sharing

API money left = $50 − $8.25 (Apple) − $0 (hosting) = **$41.75**.

Pro cost for N users is (N × Pro calls − 5,000) / 1,000 × $10 when that's positive. Enterprise works the same way with 1,000 free and $15.

| Profile | Under your caps (4,000 / 800) | At $0 API (Google free caps) | **Under $50 total** |
|---|---|---|---|
| Heavy | 3 | 4 | **8** ($49.77) |
| Typical | 6 | 8 | **15** ($47.35) |
| Lean | 10 | 13 | **24** ($48.01) |

Worked check for the heavy profile with 8 users:
- Pro: 8 × 1,144 = 9,152 calls. 9,152 − 5,000 = 4,152 billed → $41.52.
- Enterprise: 8 × 88 = 704 calls, under 1,000 → $0.
- Total: $41.52 + $8.25 = **$49.77**.

A 9th user takes it to $61.21.

## 5. With per-road sharing

With sharing, the backend checks each **road segment** once every 2 minutes while anyone is driving toward it, and every user on that segment reuses the answer. Cost then depends on segments × hours, not on users.

- Pro calls allowed under $50: 5,000 free + $41.75 / $10 × 1,000 = **9,175**. At 30 checks an hour that is **306 segment-hours a month**.
- Example: 3 segments × 88 hours (4 commute hours × 22 days) = 7,920 Pro calls, about $29. That covers **any number of users** on those 3 segments. It beats per-user checks from about 13 typical users.
- 10 segments × 88 h = 26,400 Pro calls = $214. That only beats per-user checks above about 44 users.

**Blocker:** Google's policies appear to forbid storing or sharing route results across users. Only place IDs and lat/lng (30 days) are cacheable. Sharing probably needs TomTom or HERE, whose prices and terms are **not yet checked**. Treat this section as a plan, not a promise.

## 6. When subscriptions must pay for it

At list price, subscriptions have to cover the overage from **user 9** (heavy), **user 16** (typical) or **user 25** (lean). Apple keeps 15%:

| Price | You keep | Covers per-user Google cost for |
|---|---|---|
| $1.99 | $1.69 | none |
| $2.99 | $2.54 | none |
| $4.99 | $4.24 | the lean profile only |

At Google list prices, a **$2–3 subscription does not pay for per-user polling**. Ways to close the gap, roughly in order:

1. **Poll less.** Lean polling plus Enterprise only on a jump brings the cost to about $4 per user.
2. **Charge $4.99**, or offer a free tier limited to a few trips a week.
3. **Use a cheaper or shareable provider** behind the `TrafficProvider` interface (TomTom or HERE; prices to check).
4. **Share per road** once the terms allow it (section 5).
5. **Rely on volume tiers.** Pro drops to $8 per 1,000 after 100k calls, which is about 90 heavy users, and to $3 after 1M.

## 7. The map

The screen shows Google's map: your position, Google's live traffic layer, the route line, the jam pin and the suggested speed. It has to be Google's map, because the Routes terms forbid showing Routes results on a non-Google map (so not Apple Maps).

- **Map loads.** The web page loads the map once per page, at the first Start, so about 1 load a trip: 44 a month per user. The 10,000 free Dynamic Maps loads fit about 227 users, so the web map is **$0** at every phase above. The iOS app's Maps SDK map loads are free and unlimited: **$0**.
- **Live traffic layer.** Part of the map. It makes no Routes calls and adds nothing to `CallBudget`.
- **Route line.** The trip's first Pro check also asks for the route shape (`routes.polyline.encodedPolyline` in the field mask). That doesn't change the SKU (traffic-aware routing is what makes it Pro) and adds no call. The traffic colors on the route come from the Enterprise call the app already makes when a jam builds.
- **So the map adds $0** and no calls. The call caps and totals in sections 2 to 6 are unchanged.
- Keys: add "Maps JavaScript API" to the web key's API restrictions, and "Maps SDK for iOS" to the iOS key's. A daily quota on the Maps JavaScript API (for example 300 loads a day) is a cheap extra backstop.

## 8. Guardrails that keep the bill at $0 in phases 1–2

- In-app `CallBudget`: 130 Pro and 26 Enterprise a day; 4,000 and 800 a month. It refuses calls past the cap.
- Cloud Console daily quota on the Routes API, about 160 a day. This is the hard stop.
- Cloud Billing budget alerts at $1 and $10. Alerts only notify you.
- Restrict the API key to the Routes API and the map API (Maps JavaScript API on the web key, Maps SDK for iOS on the iOS key), plus the site (web page) or the bundle ID (iOS app).
- Use field masks so nothing extra comes back. The polyline is asked for only on Enterprise calls and on the trip's first Pro check (for the map's route line).
