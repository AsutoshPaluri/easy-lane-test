# Traffic Speed App: Spec

Working name: **Easy Lane** (change it freely). Written 2026-11-26.

## 1. What it does

A driver is on a familiar trip, for example work to home. When the app sees a traffic jam forming within a set distance ahead, it suggests **easing off**, never speeding up, so the driver reaches the jam as it clears instead of braking into the back of it. This is called jam-absorption driving. When another route is clearly faster, the app says so instead.

What the driver gets:
- smoother driving with less hard braking
- less fuel or battery used
- less stress
- a small part in breaking up stop-and-go waves for the cars behind

What the app does **not** promise: a shorter trip. It usually won't make the trip any faster, and the app should never say it will.

### How much the 5 mph floor allows (worked out)

Asutosh's rule is that the app never suggests going more than 5 mph below the limit. At a 65 mph limit:

- At 65 mph, one mile takes 3600 / 65 = 55.4 s.
- At 60 mph, one mile takes 3600 / 60 = 60.0 s.
- So easing off buys **4.6 s per mile**, which is about **23 s over a 5-mile look-ahead**.

Most jams take minutes to clear, so in practice the suggested speed will often sit at the floor (limit − 5). The real benefit is that the driver stops racing up to a wall of brake lights, eases off early and coasts. That is still worth having, but the copy and marketing should promise "smoother", not "you'll miss the jam". See open question Q1.

## 2. Phases

| Phase | Who | What gets built | Cost |
|---|---|---|---|
| 1 | Asutosh, on his commute | Phone web test page (`web/`), Python checker (`prototype/`), iPhone app source (`ios/`) | $0 |
| 2 | Asutosh plus one tester he knows | The same build, both on Asutosh's key. Both people share one free allowance. | $0 to $8.25 a month |
| 3 | Subscribers | Small backend, key off the device, subscriptions, possibly shared per-road checks | Must stay ≤ $50 a month or be covered by subscriptions (see COSTS.md) |

The design stays ready for phase 3 from the start: traffic comes from a swappable provider, the budget is enforced in one place, and the logic is pure code with tests. No backend or subscription code is written until testing is done.

## 3. User flow (phase 1)

1. Set up once: home and work addresses, the usual speed limit on the main road, and the look-ahead distance (5 mi by default).
2. Before driving, open the app and tap **Start trip**. The app watches traffic in the background, with audio only.
3. While driving, the app speaks only when something changes, for example:
   - "Traffic in 2.4 miles. Consider easing off to 60. Move to the right lane when it's safe."
   - "A different route looks 7 minutes faster." With the Navigation SDK this offers to switch. Without it, the driver taps a big button that hands the trip off to Google Maps.
4. Arriving or tapping **Stop** ends the trip and stops the calls.

The screen shows Google's map on top and one large line of advice below it, with the current speed, the delay in minutes, the distance to the jam, and the calls used today against the cap. The driver never has to touch the screen while moving.

### The map (added 2026-12-10)

- **Google's map only**: Maps JavaScript API on the web page, Maps SDK for iOS in the app. The Routes terms forbid showing Routes results on a non-Google map, so Apple Maps is out.
- **Live traffic layer** on (Google's colors on every road). It comes with the map and makes no Routes calls.
- **Your position**, followed by the camera until you pan; a Re-center button brings it back.
- **The route line** from the trip's first Pro check (route shape only, same SKU, no extra call). When a jam builds, the Enterprise call redraws it colored by Google's speed readings: blue normal, orange slow, red jam.
- **The jam pin** at the start of the located jam, with "jam in 2.4 mi, should clear around 5:42 PM" (or "checking clear time" / "clear time unknown"). The first time it appears, the map zooms out to show you and the jam.
- **The speed badge**: a big "60 mph suggested" over the map, shown only for ease-off advice. The number comes straight from `adviseSpeed`, so every rule in section 4 still holds (never above current speed or the limit, never below limit − 5). The spoken prompt is unchanged.
- The map loads once per trip on the web page (at Start); see COSTS.md section 7.

## 4. Speed advice

### Formula

```
target = distance_to_jam / time_until_clear          (raw, in mph)
upper  = min(speed_limit, current_speed)
lower  = max(speed_limit − 5, traffic_flow_speed)     (flow only when known)
advice = clamp(round(target), lower, upper)
```

No advice is given when:
- the driver would reach the jam after it clears at their current speed (`distance / current_speed ≥ time_until_clear`)
- `lower > upper`, because the driver is already at or below the floor. The app may still say "traffic ahead" with the lane hint.
- the change would be under 2 mph
- the driver is under 20 mph (city streets, parking lots, already in traffic)
- the jam is beyond the look-ahead distance, or already passed
- GPS accuracy is poor (worse than 50 m) or speed is unknown

If the app knows where the jam is but not when it clears, it says "traffic ahead" with no speed.

### Asutosh's rules (his words, kept as written)

- "Assume the speed limit" (driver-set per route in phase 1).
- "Never suggest lower than 5 mph below the limit."
- "Suggest moving to the right lane only as 'when it's safe'."
- Never suggest a speed above the driver's current speed.
- Never suggest a speed below traffic flow.
- The app suggests easing off and never tells anyone to speed up ("won't be faster but slower").

### Safety guardrails

- **Audio first.** Spoken prompts, at most one every 45 s, and never the same prompt twice within 2 minutes. No pop-ups and no taps needed while moving.
- **Advice, never commands.** Wording is "consider easing off to 60". Road signs, conditions and the driver's judgement always win. This is said in a first-run notice the driver has to accept.
- **Never below the floor, never above current speed or the limit.** These are enforced in one function (`adviseSpeed` / `advise_speed`), and there are unit tests for each rule.
- **Lane advice** is only ever "move to the right lane when it's safe".
- **Phone-in-mount only.** The app tells the driver not to handle the phone, and phase 1 testing is done as a passenger.
- **Fail quiet.** On any error (network, budget, GPS) the app goes silent and shows why. It never guesses advice.
- **Check Google's Safety Requirements before release.** Google's Service Specific Terms say customers whose apps are "used during real-time driving" must follow its Safety Requirements. That page hasn't been read yet (see Q4).

## 5. Data sources

| Need | Source | Notes |
|---|---|---|
| Driver speed and position | Phone GPS (iOS Core Location; browser Geolocation on the test page) | Free. iOS needs location permission, the background location mode, and attention to battery. |
| Speed limit | Driver-set per route (phase 1); OpenStreetMap `maxspeed` (later) | Google's Roads API Speed Limits is "available only to Asset Tracking customers" (Routes usage page), so it's out. |
| Delay (traffic vs free-flow) | Routes API `computeRoutes`, `routingPreference: TRAFFIC_AWARE`, `duration − staticDuration` | Bills as **Compute Routes Pro** (SKU page, verbatim). |
| Where the jam is | Routes API with `extraComputations: ["TRAFFIC_ON_POLYLINE"]` → `routes.travelAdvisory.speedReadingIntervals` (`NORMAL` / `SLOW` / `TRAFFIC_JAM`) | Bills as **Enterprise**. The SKU page summary lists "traffic information on polylines" under Enterprise, and the traffic page says these requests are "billed at a higher rate". Confirm on the first bill. |
| When the jam clears | Routes API Pro on the jam stretch only (start → end of the jam) with a future `departureTime` (+5, +10, +15, +20 min). The first offset where the delay is ≤ max(30 s, 20% of free-flow time) is the clear time. | `departureTime` must be in the future for driving and uses RFC 3339 format. |
| Faster route | Routes API Pro with `computeAlternativeRoutes: true`, once per located jam | Suggest it only if it saves ≥ 5 minutes. |
| Non-traffic jobs (geocoding saved places, plain routes) | Compute Routes **Essentials** | 10,000 free a month. |

Facts on the response format (Routes docs):
- Durations are strings such as `"2420s"`.
- In a speed interval, a missing `startPolylinePointIndex` means 0. Start is inclusive and end is exclusive.
- Intervals cover the whole polyline with no overlap.
- Traffic is not available at the step level.

## 6. Tiered polling (Asutosh's design)

```
        every 2 min (4 min while the road is clear)
  ┌──────────────► Pro check: delay = duration − staticDuration
  │                        │
  │       delay < 3 min or no jump  ──► stay quiet
  │                        │
  │   delay ≥ 3 min AND it has grown ≥ 2 min over the trip's lowest
  │   (or the trip starts with ≥ 5 min delay)
  │                        ▼
  │      ONE Enterprise call (traffic on polyline) → find the first TRAFFIC_JAM ≥ 200 m
  │                        │
  │      + 1 Pro call with alternatives → faster route?
  │                        │
  │      when the jam is inside the look-ahead: up to 4 Pro probes on the jam stretch
  │      with future departureTime → time until clear
  │                        ▼
  └──── speed advice every 5 s from GPS (no calls), until the jam is passed or the delay drops
```

Limits per trip: at most 2 Enterprise calls, at least 10 minutes apart. Every call is counted before it is sent, because a failed call can still bill, and it is refused once the cap is reached.

## 7. Call budget and quotas

- **Asutosh's caps:** 4,000 Pro and 800 Enterprise calls a month. That is about 130 and 26 a day, which leaves a 20% buffer under Google's free caps (5,000 and 1,000).
- **In the app:** `CallBudget` counts calls per SKU per UTC day and month and refuses calls past the cap.
- **In Google Cloud Console (the real backstop):** set a daily quota on the Routes API. Quotas apply to the API method, so this cap probably can't tell Pro from Enterprise. Set it to about 160 a day (130 + 26, plus a little room) and check the Quotas page to confirm. Also set a billing budget alert at $1 and $10. Alerts only notify you; they don't stop spending.
- Free caps reset monthly and are shared by everything on the billing account: you, the tester and any other project.

## 8. Architecture

```
iPhone app (SwiftUI)                                 later (phase 3)
┌───────────────────────────────────────────┐      ┌──────────────────────────────┐
│ LocationService (Core Location)            │      │ Backend (Cloudflare Worker)  │
│ TripViewModel  → TrafficMonitor (tiers)    │─────►│ - holds the Google key       │
│                   ├ CallBudget             │      │ - per-road shared checks*    │
│                   ├ SpeedAdvisor (rules)   │      │ - subscription status        │
│                   └ TrafficProvider ◄──────┼──┐   │   (App Store server API)     │
│ Announcer (AVSpeechSynthesizer)            │  │   └──────────────────────────────┘
│ TrafficMapView (Maps SDK for iOS)          │  │
└───────────────────────────────────────────┘  │
       GoogleRoutesProvider (now) ─────────────┘   TomTom / HERE provider (later)
```

- **`TrafficProvider`** has three operations: `checkDelay` (Pro), `locateTraffic` (Enterprise) and `checkSegment` (Pro). Each reports which SKU it bills, so the budget works with any provider. Swapping Google for TomTom or HERE means writing one new file.
- **Pure logic** (`TrafficCore` Swift package, `trafficcore.py`, `web/core.js`) has no UI and no network, so it is unit-tested. The three copies must stay in step. `trafficSpans` / `traffic_spans` / `TrafficSpans.split` cut the route into stretches by speed for the map.
- **Map**: the app wraps the Google provider in `MapRecordingProvider`, which hands any route shape to the map and adds no calls (the monitor still counts every call first).
- **Backend (phase 3 only):** Cloudflare Workers free plan (100,000 requests a day) with D1 or KV for state. Jobs:
  - keep the API key off the phone
  - check subscription status
  - share per-road checks, *only if the provider's terms allow it (see Q3)*

  *With Google's data this probably isn't allowed. The Maps Platform policies list only place IDs and lat/lng (up to 30 days) as cacheable, and they say not to "pre-fetch, index, store, or redistribute" Google Maps content.
- **Subscriptions (phase 3):** StoreKit 2 auto-renewing subscription, $2 to $3 discussed. COSTS.md shows that price doesn't cover Google list prices per user. Apple's Small Business Program commission is 15%.

### Google Maps integration options

Third parties can't add features inside the Google Maps app, so the options are:

1. **Navigation SDK** (main option for later): Google's turn-by-turn inside this app, so the advice and the route live in one place. It costs 1,000 free Navigation Requests a month, then $25 per 1,000. Billing is per destination, per Google's SKU page summary. Phase 2 or later.
2. **Side-by-side audio app** (phase 1): the driver runs Google Maps as usual, and this app speaks over it from the background. No extra cost.
3. **Hand-off by link:** a "faster route" button opens Google Maps with the destination. Simple, and needs no SDK.

Terms that matter (Maps Service Specific Terms, Routes API section):
- Routes content may be used without a Google map, but must not be used "in conjunction with a non-Google map". The app's map is Google's own (Maps JavaScript API on the web, Maps SDK for iOS in the app), which complies.
- Attribution ("Google Maps" text or logo) is required where Routes results are shown without a Google map. The map carries Google's logo; the readout below it keeps its small "Google Maps" label.

## 9. Open questions

- **Q1. Is a 5 mph floor enough to matter?** It absorbs about 23 s over 5 miles (section 1). Keep it, since it's Asutosh's rule and the safe choice. Measure in phase 1 whether drivers feel the smoother ride anyway.
- **Q2. Traffic flow speed.** Google gives only NORMAL, SLOW or TRAFFIC_JAM per stretch, with no speed number. So "never below flow" currently uses the limit − 5 floor alone. TomTom and HERE give flow speeds. Should phase 3 use one of them?
- **Q3. Sharing checks across users.** This is the big cost lever. Google's caching rules appear to forbid it. Check Google's terms in full, and the TomTom and HERE terms and prices, before building it.
- **Q4. Safety Requirements.** Google's terms point real-time driving apps to a Safety Requirements page. Read it before release.
- **Q5. Is traffic on polyline really Enterprise?** It's confirmed only from a page summary. The first month's bill will settle it.
- **Q6. iOS key restriction.** A key inside the app can be pulled out. In phases 1 and 2, restrict it to the bundle ID and the Routes API. Calls send the `X-Ios-Bundle-Identifier` header; check in Console that Routes accepts iOS-restricted keys. In phase 3, move the key to the backend.
- **Q7. Clear-time accuracy.** Do Google's future-departure predictions on a short jam stretch change minute to minute? Phase 1 logs will show it.
- **Q8. Background audio while Google Maps speaks.** Use an audio session that ducks other audio, and test it on a real drive.
