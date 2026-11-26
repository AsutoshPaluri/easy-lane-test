import XCTest
@testable import TrafficCore

final class MonitorTests: XCTestCase {
    private let home = Place.address("Home")
    private let here = Place.coordinate(Coordinate(latitude: 37, longitude: -121))

    private func input(_ now: Date, odometer: Double, speedMps: Double = mph(65), force: Bool = false) -> TickInput {
        TickInput(now: now, location: here, speedMps: speedMps, odometerM: odometer, speedLimitMph: 65, forceLocate: force)
    }

    func testTieredFlow() async {
        var delay = 30.0
        let p = FakeProvider()
        p.delay = { RouteCheck(durationS: 1800 + delay, staticDurationS: 1800) }
        p.alternatives = { RouteCheck(durationS: 2300, staticDurationS: 1800, alternativeDurationsS: [1900]) }
        p.locate = {
            RouteCheck(durationS: 2300, staticDurationS: 1800, points: line,
                       intervals: [SpeedInterval(start: 0, end: 30, speed: .normal),
                                   SpeedInterval(start: 30, end: 40, speed: .trafficJam)])
        }
        p.segment = { offset in
            offset >= 600 ? RouteCheck(durationS: 100, staticDurationS: 90) : RouteCheck(durationS: 400, staticDurationS: 90)
        }
        let budget = CallBudget()
        let m = TrafficMonitor(provider: p, budget: budget, destination: home)
        let t0 = date("2026-11-26T17:00:00Z")
        func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

        var events = await m.tick(input(at(0), odometer: 0))
        XCTAssertEqual(events, [.delay(seconds: 30)])
        // Calm road: next check after 240 s, not 120.
        events = await m.tick(input(at(130), odometer: 100))
        XCTAssertEqual(events, [])

        delay = 400 // jump of 370 s over the lowest (30)
        events = await m.tick(input(at(250), odometer: 200))
        XCTAssertTrue(events.contains { if case .jamLocated = $0 { return true }; return false })
        XCTAssertTrue(events.contains(.fasterRoute(savingS: 400)))
        XCTAssertEqual(p.calls, ["checkDelay", "checkDelay", "locateTraffic", "alternatives",
                                 "checkSegment:300", "checkSegment:600"])
        guard case let .advice(advice, _, secondsLeft)? = events.last else { return XCTFail("no advice") }
        XCTAssertEqual(secondsLeft ?? -1, 600, accuracy: 0.001)
        guard case let .easeOff(target, _) = advice else { return XCTFail("expected ease off, got \(advice)") }
        XCTAssertEqual(target, 60)
        XCTAssertEqual(budget.used(.enterprise, at: at(250)).day, 1)
        XCTAssertEqual(budget.used(.pro, at: at(250)).day, 5)

        // Driving past the jam start drops it.
        events = await m.tick(input(at(260), odometer: 200 + 3 * mile + 10))
        XCTAssertFalse(events.contains { if case .advice = $0 { return true }; return false })
        XCTAssertNil(m.jam)
    }

    func testStopsCallingWhenBudgetUsedUp() async {
        let p = FakeProvider()
        let budget = CallBudget(limits: BudgetLimits(monthly: [.pro: 1, .enterprise: 0], daily: [.pro: 1, .enterprise: 0]))
        let m = TrafficMonitor(provider: p, budget: budget, destination: home)
        _ = await m.tick(input(date("2026-11-26T17:00:00Z"), odometer: 0, speedMps: 30))
        let events = await m.tick(input(date("2026-11-26T17:10:00Z"), odometer: 0, speedMps: 30))
        XCTAssertEqual(events, [.budgetExhausted(.pro)])
        XCTAssertEqual(p.calls, ["checkDelay"])
    }

    func testTripStartingInAJamLocatesOnFirstCheck() async {
        let p = FakeProvider()
        p.delay = { RouteCheck(durationS: 2400, staticDurationS: 1800) }
        p.locate = { RouteCheck(durationS: 2400, staticDurationS: 1800, points: line, intervals: []) }
        let m = TrafficMonitor(provider: p, budget: CallBudget(), destination: home)
        let events = await m.tick(input(Date(), odometer: 0, speedMps: 30))
        XCTAssertEqual(events, [.delay(seconds: 600), .noJamFound])
    }
}
