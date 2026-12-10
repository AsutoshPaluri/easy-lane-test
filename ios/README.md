# EasyLane iPhone app (phase 1)

Phase 1 is Asutosh alone (then one tester) on his own Google key and free allowance.
No backend, no accounts, no subscription code.

**Status:** before the map was added, `swift test` passed (24 tests) and `EasyLane.xcodeproj`
built for the iOS simulator. The map (2026-12-10) and its 3 new tests were written without a
Mac, so run `swift test` and build once in Xcode to confirm. It has not yet been run on a
real iPhone or made a real call to Google.

## Layout

- `Package.swift`, `Sources/TrafficCore/`: the logic as a plain Swift package
  (speed advice with Asutosh's rules, polyline and jam finding, call budget,
  tiered monitor, `TrafficProvider` interface, Google Routes provider).
- `Tests/TrafficCoreTests/`: unit tests with a fake provider and a fake HTTP client.
  Nothing calls Google.
- `App/`: the SwiftUI app (screen, Core Location, voice prompts, config).

## Run the tests (Mac)

```
cd ios
swift test
```

## Run the app

The Xcode project is already set up: `EasyLane.xcodeproj` has the app target, links the
local `TrafficCore` package, and uses `App/Info.plist` (location and voice permissions,
background location and audio) and `App/Base.xcconfig`.

1. Copy `App/Secrets.example.xcconfig` to `App/Secrets.xcconfig` and paste your key after
   the `=`. `Base.xcconfig` includes it if it exists; without it the app builds and shows
   "No API key".
2. Open `ios/EasyLane.xcodeproj` in Xcode.
3. Simulator: pick an iPhone simulator and press Run. Features > Location > Freeway Drive
   in the Simulator menu gives it moving GPS.
4. Your iPhone: in the target's **Signing & Capabilities** tab, pick your Team (a free
   Apple account works for your own phone; the app expires after 7 days). If Xcode says the
   bundle ID is taken, change `com.asutosh.easylane` to something unique, and update the
   key's iOS restriction to match. Plug in the phone, pick it as the run target, and Run.
   TestFlight for the tester needs the $99 a year Apple Developer Program.

From the command line (no signing, simulator only):

```
cd ios
xcodebuild -project EasyLane.xcodeproj -scheme EasyLane \
  -destination 'platform=iOS Simulator,name=iPhone 17' CODE_SIGNING_ALLOWED=NO build
```

`App/Info.plist.keys.md` lists the Info.plist keys and why each is there. To run without
background location, remove `location` from `UIBackgroundModes` in `App/Info.plist`.

## The map

The top of the screen is Google's map (Maps SDK for iOS, added as a Swift package from
`https://github.com/googlemaps/ios-maps-sdk`, version 11.x, which needs iOS 17). Xcode
downloads it the first time you open the project (File > Packages > Resolve Package
Versions if it doesn't). It shows Google's live traffic, your position, the route colored
by traffic, the jam pin with when it should clear, and the suggested speed. Map loads are
free and unlimited on iOS, and the map makes no Routes calls of its own.

## Key safety

- Restrict the key to the Routes API and Maps SDK for iOS, and to iOS apps with this bundle ID.
  Enable "Maps SDK for iOS" in the Cloud project first; without it the map stays blank
  (the traffic advice still works).
- Set a Console quota on Compute Routes of about 160 a day as the hard backstop.
  The app's own caps (4,000 Pro and 800 Enterprise a month, 130 and 26 a day) are a
  second guard and count each call before sending it.
- `Secrets.xcconfig` is gitignored. Never put the key in a `.swift` file.

## What the app does on a trip

Every 2 minutes (4 when the road is clear) it asks Google for the traffic delay (Pro).
When the delay jumps by 2 minutes or more, it locates the jam once (Enterprise), checks
for a faster route once (Pro), then asks when the jam stretch clears (Pro, up to 4 calls).
From then on the speed suggestion runs from GPS with no more calls. It only ever
suggests easing off, never below 5 mph under your limit, and the lane hint is always
"when it's safe".
