# CLAUDE.md: Traffic Speed App (Easy Lane)

Context for Claude Code sessions in this repo. Read SPEC.md and COSTS.md before you change any logic.

## What this is
This is an iPhone app (with a phone web test page and a Python prototype). It watches traffic on a driver's route and, when a jam is close ahead, suggests easing off so the driver reaches it as it clears. It never suggests speeding up. Owner: Asutosh.

## Layout
- `SPEC.md`: the design, rules, architecture and open questions
- `COSTS.md`: the cost model; numbers come from `prototype/cost_model.py`
- `prototype/`: Python reference logic (`trafficcore.py`), the Routes checker (`routes_check.py`) and tests
- `web/`: the single-page phone test. Edit `core.js` and `index.src.html`, then run `python3 web/build.py` to produce `web/index.html` and the root `index.html` (served by GitHub Pages)
- `ios/`: Swift package `TrafficCore` (logic and tests), the SwiftUI app sources in `ios/App/`, and `ios/EasyLane.xcodeproj` (the app target, linked to the local package)

The logic exists three times: `trafficcore.py`, `web/core.js` and `ios/Sources/TrafficCore`. When you change a rule, change all three and their tests in the same commit.

## Hard rules
- **Budget:** the whole app (APIs, hosting and Apple) costs at most **$50 a month**. Don't add a paid service, SKU or polling change without updating COSTS.md and showing it stays under $50.
- **Call caps:** 4,000 Pro and 800 Enterprise calls a month, which is 130 and 26 a day. All API calls go through `CallBudget`, counted *before* the request. Never bypass it, never raise the caps without Asutosh's say-so, and never add a retry loop that can spend calls.
- **Cloud Console quotas** are the real backstop. Don't tell Asutosh the in-app counter alone is enough.
- **Never hard-code API keys.**
  - Prototype: the `GOOGLE_MAPS_API_KEY` environment variable.
  - Web page: pasted into the page and kept only in that browser.
  - iOS: `ios/App/Secrets.xcconfig`, which is gitignored. Only `Secrets.example.xcconfig` is committed.
  - Never put a key in code, tests, fixtures, logs or commit messages.
- **Don't call Google from tests.** Tests use fakes and saved fixtures. Run real calls by hand only, with `routes_check.py`.
- **No backend or subscription code** until Asutosh says phase 1–2 testing is done.

## Speed-advice guardrails (Asutosh's rules, don't loosen)
- Assume the speed limit (driver-set per route for now).
- Never suggest lower than 5 mph below the limit.
- Never suggest above the driver's current speed, and never above the limit.
- Never suggest below traffic flow (when known).
- Lane advice only ever as "move to the right lane when it's safe".
- No advice under 20 mph, with poor GPS, or when the change is under 2 mph.
- Spoken prompts at most once every 45 s. Phrase them as suggestions ("consider easing off"), never commands.
- Every rule has a unit test. Keep it that way.

## Google facts to respect (re-check the docs before relying on them)
- `TRAFFIC_AWARE` bills as Pro. `extraComputations: ["TRAFFIC_ON_POLYLINE"]` bills as Enterprise.
- Use field masks. Ask for `speedReadingIntervals` only on Enterprise calls. The polyline is asked for on Enterprise calls and on the trip's first Pro check only (for the map's route line; Asutosh agreed 2026-12-10).
- The map must be Google's (Maps JavaScript API on the web, Maps SDK for iOS in the app), never MapKit or another map, because it shows Routes results.
- Durations come back as `"123s"` strings. A missing `startPolylinePointIndex` means 0.
- For driving, `departureTime` must be in the future.
- Don't store or share route or traffic results across users. Google allows caching only place IDs and lat/lng (30 days).
- Don't show Routes results on a non-Google map. Show "Google Maps" attribution where results appear without a Google map.

## Git
- Commits show **only Asutosh's name**. Never add `Co-Authored-By: Claude` or any session or Claude trailer to commit messages, now or later.
- Before committing, run every test and make sure nothing you changed is broken:
  - `cd prototype && python3 -m unittest discover -s tests`
  - `node --test web/core.test.js`
  - `cd ios && swift test` (on a Mac)
- Don't start the next big task until Asutosh says so; he pushes and deploys first.

## Running things
- Python tests: `cd prototype && python3 -m unittest discover -s tests`
- One real check: `export GOOGLE_MAPS_API_KEY=...; python3 prototype/routes_check.py "Origin" "Destination"` (add `--pro-only` for a cheaper call, or `--dry-run` for no call)
- Costs: `python3 prototype/cost_model.py`
- Web page: `python3 web/build.py`, then push; GitHub Pages serves the root `index.html`
- iOS logic tests (Mac): `cd ios && swift test`. See `ios/README.md` for the Xcode app setup.
