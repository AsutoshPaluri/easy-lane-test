import XCTest
@testable import TrafficCore

final class CoreTests: XCTestCase {
    func testParseDuration() throws {
        XCTAssertEqual(try RoutesDuration.parse("2420s"), 2420)
        XCTAssertEqual(try RoutesDuration.parse("3.5s"), 3.5)
        XCTAssertNil(try RoutesDuration.parse(nil))
        XCTAssertThrowsError(try RoutesDuration.parse("12"))
    }

    func testDecodeGooglesDocumentedExample() throws {
        let points = try Polyline.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@")
        XCTAssertEqual(points.count, 3)
        XCTAssertEqual(points[0].latitude, 38.5, accuracy: 1e-9)
        XCTAssertEqual(points[0].longitude, -120.2, accuracy: 1e-9)
        XCTAssertEqual(points[1].latitude, 40.7, accuracy: 1e-9)
        XCTAssertEqual(points[1].longitude, -120.95, accuracy: 1e-9)
        XCTAssertEqual(points[2].latitude, 43.252, accuracy: 1e-9)
        XCTAssertEqual(points[2].longitude, -126.453, accuracy: 1e-9)
    }

    func testDecodeTruncatedThrows() {
        XCTAssertThrowsError(try Polyline.decode("_p~iF~ps|"))
    }

    func testFirstJamMergesTouchingIntervals() throws {
        let intervals = [
            SpeedInterval(start: 0, end: 20, speed: .normal),
            SpeedInterval(start: 20, end: 25, speed: .trafficJam),
            SpeedInterval(start: 25, end: 30, speed: .trafficJam),
            SpeedInterval(start: 30, end: 50, speed: .slow),
        ]
        let jam = try XCTUnwrap(JamFinder.firstJam(points: line, intervals: intervals))
        XCTAssertEqual(jam.distanceToStartM, 2 * mile, accuracy: 5)
        XCTAssertEqual(jam.lengthM, 1 * mile, accuracy: 5)
    }

    func testFirstJamIgnoresTinyJams() {
        XCTAssertNil(JamFinder.firstJam(points: line, intervals: [SpeedInterval(start: 10, end: 11, speed: .trafficJam)]))
    }

    // MARK: Map traffic spans

    func testTrafficSpansSplitAndMergeBySpeed() {
        let spans = TrafficSpans.split(points: line, intervals: [
            SpeedInterval(start: 0, end: 20, speed: .normal),
            SpeedInterval(start: 20, end: 25, speed: .trafficJam),
            SpeedInterval(start: 25, end: 30, speed: .trafficJam),
            SpeedInterval(start: 30, end: 50, speed: .slow),
        ])
        XCTAssertEqual(spans.map(\.speed), [.normal, .trafficJam, .slow])
        XCTAssertEqual(spans.map(\.points.count), [21, 11, 21])
        XCTAssertEqual(spans[0].points.last, spans[1].points.first) // no gap in the line
    }

    func testTrafficSpansGapsUnspecifiedAndIndicesClamp() {
        XCTAssertEqual(TrafficSpans.split(points: line, intervals: [SpeedInterval(start: 10, end: 20, speed: .slow)]).map(\.speed),
                       [.unspecified, .slow, .unspecified])
        XCTAssertEqual(TrafficSpans.split(points: line, intervals: []).map(\.speed), [.unspecified])
        XCTAssertEqual(TrafficSpans.split(points: Array(line.prefix(1)), intervals: []), [])
        let clamped = TrafficSpans.split(points: line, intervals: [SpeedInterval(start: 40, end: 999, speed: .trafficJam)])
        XCTAssertEqual(clamped.last?.speed, .trafficJam)
        XCTAssertEqual(clamped.last?.points.last, line.last)
    }

    // MARK: Speed advice (Asutosh's rules)

    func testEaseOffToReachJamAsItClears() {
        // 3 miles ahead, clears in 190 s, driving 65 in a 65: raw 56.8 mph, floor 60.
        let a = SpeedAdvisor.advise(distanceToJamM: 3 * mile, secondsUntilClear: 190,
                                    currentSpeedMps: mph(65), speedLimitMph: 65)
        XCTAssertEqual(a, .easeOff(targetMph: 60, distanceM: 3 * mile))
        XCTAssertTrue(a.laneHint)
    }

    func testNeverBelowLimitMinusFive() {
        let a = SpeedAdvisor.advise(distanceToJamM: mile, secondsUntilClear: 600,
                                    currentSpeedMps: mph(65), speedLimitMph: 65)
        XCTAssertEqual(a, .easeOff(targetMph: 60, distanceM: mile))
    }

    func testNeverAboveCurrentSpeedOrLimit() {
        let a = SpeedAdvisor.advise(distanceToJamM: 3 * mile, secondsUntilClear: 175,
                                    currentSpeedMps: mph(70), speedLimitMph: 65)
        guard case let .easeOff(target, _) = a else { return XCTFail("expected ease off, got \(a)") }
        XCTAssertLessThanOrEqual(target, 65)
    }

    func testQuietWhenYouArriveAfterItClears() {
        let a = SpeedAdvisor.advise(distanceToJamM: 3 * mile, secondsUntilClear: 100,
                                    currentSpeedMps: mph(65), speedLimitMph: 65)
        guard case .quiet = a else { return XCTFail("expected quiet, got \(a)") }
        XCTAssertFalse(a.laneHint)
    }

    func testAlreadyAtFloorGivesAwarenessOnly() {
        let a = SpeedAdvisor.advise(distanceToJamM: 3 * mile, secondsUntilClear: 600,
                                    currentSpeedMps: mph(58), speedLimitMph: 65)
        guard case .trafficAhead = a else { return XCTFail("expected traffic ahead, got \(a)") }
    }

    func testSmallChangeIsSkipped() {
        let a = SpeedAdvisor.advise(distanceToJamM: 3 * mile, secondsUntilClear: 600,
                                    currentSpeedMps: mph(61), speedLimitMph: 65)
        guard case .quiet = a else { return XCTFail("expected quiet, got \(a)") }
    }

    func testNeverBelowTrafficFlow() {
        let a = SpeedAdvisor.advise(distanceToJamM: 3 * mile, secondsUntilClear: 600,
                                    currentSpeedMps: mph(65), speedLimitMph: 65, flowSpeedMph: 62)
        XCTAssertEqual(a, .easeOff(targetMph: 62, distanceM: 3 * mile))
    }

    func testUnknownClearTimeLookaheadAndSlowDriving() {
        guard case .trafficAhead = SpeedAdvisor.advise(distanceToJamM: 2 * mile, secondsUntilClear: nil,
                                                       currentSpeedMps: mph(65), speedLimitMph: 65) else {
            return XCTFail("unknown clear time should give traffic ahead")
        }
        guard case .quiet = SpeedAdvisor.advise(distanceToJamM: 9 * mile, secondsUntilClear: 300,
                                                currentSpeedMps: mph(65), speedLimitMph: 65) else {
            return XCTFail("beyond lookahead should be quiet")
        }
        guard case .quiet = SpeedAdvisor.advise(distanceToJamM: 2 * mile, secondsUntilClear: 300,
                                                currentSpeedMps: mph(10), speedLimitMph: 65) else {
            return XCTFail("slow driving should be quiet")
        }
    }

    // MARK: Budget

    func testBudgetEnforcesDailyAndMonthlyCapsAndResets() {
        let b = CallBudget(limits: BudgetLimits(monthly: [.pro: 3], daily: [.pro: 2]))
        let d1 = date("2026-11-26T10:00:00Z")
        XCTAssertTrue(b.canSpend(.pro, at: d1)); b.record(.pro, at: d1)
        XCTAssertTrue(b.canSpend(.pro, at: d1)); b.record(.pro, at: d1)
        XCTAssertFalse(b.canSpend(.pro, at: d1)) // daily cap
        let d2 = date("2026-11-27T10:00:00Z")
        XCTAssertTrue(b.canSpend(.pro, at: d2)); b.record(.pro, at: d2)
        XCTAssertFalse(b.canSpend(.pro, at: d2)) // monthly cap
        let d3 = date("2026-12-01T00:00:01Z")
        XCTAssertTrue(b.canSpend(.pro, at: d3)) // new month
        XCTAssertFalse(b.canSpend(.enterprise, at: d3)) // no limit set means zero
    }

    func testBudgetPersistsThroughStore() {
        let store = InMemoryBudgetStore()
        let now = date("2026-11-26T10:00:00Z")
        CallBudget(store: store).record(.enterprise, at: now)
        XCTAssertEqual(CallBudget(store: store).used(.enterprise, at: now).day, 1)
    }

    func testAsutoshCaps() {
        XCTAssertEqual(BudgetLimits.asutosh.monthly[.pro], 4000)
        XCTAssertEqual(BudgetLimits.asutosh.monthly[.enterprise], 800)
        XCTAssertEqual(BudgetLimits.asutosh.daily[.pro], 130)
        XCTAssertEqual(BudgetLimits.asutosh.daily[.enterprise], 26)
    }
}
