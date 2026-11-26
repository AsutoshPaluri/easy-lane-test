# Easy Lane (traffic speed app)

When a traffic jam is forming ahead on your commute, Easy Lane suggests easing off so you reach it as it clears. It never suggests speeding up.

- **SPEC.md**: the design, rules, architecture and open questions
- **COSTS.md**: the costs, which stay under $50 a month total, phase by phase
- **CLAUDE.md**: rules for Claude Code sessions
- **web/**: a phone test page you can host on GitHub Pages and use tonight. `index.html` at the repo root is its built copy, so Pages serves it straight from `main`.
- **prototype/**: Python reference logic, a Routes API checker and the cost model
- **ios/**: the iPhone app. The Swift logic package has tests, and the SwiftUI app files go in an Xcode project. Open `ios/EasyLane.xcodeproj` in Xcode: it builds and runs in the simulator (see `ios/README.md`).

Tests:
- `cd prototype && python3 -m unittest discover -s tests` (needs `requests`: `python3 -m pip install requests`)
- `node --test web/core.test.js`
- `cd ios && swift test` (on a Mac)
