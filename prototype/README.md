# Prototype

- `trafficcore.py`: the reference logic. It covers speed advice with Asutosh's rules, finding the jam on the polyline, the call budget and the tiered monitor. The web page (`web/core.js`) and the iOS package mirror it.
- `routes_check.py`: makes one traffic-aware `computeRoutes` call and prints the duration, static duration, delay and any `TRAFFIC_JAM` stretches (where each starts and how long it is).
- `cost_model.py`: produces every number in COSTS.md.

## Setup
Python 3.9+ and `requests` (`python3 -m pip install requests`).

## Run
```
export GOOGLE_MAPS_API_KEY=your-key        # from Google Cloud Console; never save it in this repo
python3 routes_check.py "Lathrop, CA" "Tracy, CA"            # Enterprise: shows jams
python3 routes_check.py "Lathrop, CA" "Tracy, CA" --pro-only # Pro: delay only, cheaper
python3 routes_check.py "37.81,-121.28" "Tracy, CA" --depart-in 15   # forecast 15 min out
python3 routes_check.py A B --dry-run                        # show the request, no call
python3 routes_check.py --from-file tests/fixtures/traffic_response.json   # parse offline
```
Each real call is counted in `.call_ledger.json`, which is gitignored. The script refuses to run once you pass 130 Pro / 26 Enterprise calls a day or 4,000 / 800 a month.

Exit codes:
- 0: OK
- 2: no API key set
- 3: cap reached

An API error prints Google's message.

## Tests
`python3 -m unittest discover -s tests`. These run offline, and `requests.post` is replaced by a fake.

The script has never made a real call to Google: the key wasn't available when it was written. If Google rejects the field mask, compare the field names with the Routes API reference.
