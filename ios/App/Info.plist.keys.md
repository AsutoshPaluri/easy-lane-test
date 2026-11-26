# Info.plist keys (already set in `App/Info.plist`)

| Key | Value |
| --- | --- |
| `GOOGLE_MAPS_API_KEY` | `$(GOOGLE_MAPS_API_KEY)` (filled from Secrets.xcconfig at build time) |
| `NSLocationWhenInUseUsageDescription` | `EasyLane uses your location to check traffic on your route and measure your speed.` |
| `NSLocationAlwaysAndWhenInUseUsageDescription` | `EasyLane keeps checking traffic while the screen is off during a trip.` |
| `UIBackgroundModes` | array with `location` and `audio` (optional: only add when you want it to run with the screen off) |

`LocationService` only turns on background updates when `location` is in `UIBackgroundModes`, so leaving it out is safe.
