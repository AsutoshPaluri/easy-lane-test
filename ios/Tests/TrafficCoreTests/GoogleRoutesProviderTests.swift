import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import TrafficCore

final class GoogleRoutesProviderTests: XCTestCase {
    private func fixture() throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "traffic_response", withExtension: "json",
                                                  subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    private func jsonBody(_ request: URLRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testLocateTrafficParsesFixtureAndBillsEnterprise() async throws {
        let http = FakeHTTPClient()
        http.body = try fixture()
        let provider = GoogleRoutesProvider(apiKey: "test-key", bundleIdentifier: "com.example.easylane", http: http)
        XCTAssertEqual(provider.sku(for: .locateTraffic), .enterprise)
        XCTAssertEqual(provider.sku(for: .checkDelay), .pro)

        let check = try await provider.locateTraffic(origin: .coordinate(Coordinate(latitude: 37, longitude: -121)),
                                                     destination: .address("Home"))
        XCTAssertEqual(check.delayS, 500)
        XCTAssertEqual(check.intervals.first, SpeedInterval(start: 0, end: 30, speed: .normal)) // omitted start = 0
        let jam = try XCTUnwrap(JamFinder.firstJam(points: check.points, intervals: check.intervals))
        XCTAssertEqual(jam.distanceToStartM, 3 * mile, accuracy: 50)

        let request = try XCTUnwrap(http.requests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Goog-Api-Key"), "test-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier"), "com.example.easylane")
        XCTAssertTrue(request.value(forHTTPHeaderField: "X-Goog-FieldMask")?.contains("speedReadingIntervals") ?? false)
        let body = try jsonBody(request)
        XCTAssertEqual(body["routingPreference"] as? String, "TRAFFIC_AWARE")
        XCTAssertEqual(body["extraComputations"] as? [String], ["TRAFFIC_ON_POLYLINE"])
    }

    func testCheckDelayAsksOnlyForDurations() async throws {
        let http = FakeHTTPClient()
        http.body = Data(#"{"routes":[{"duration":"2000s","staticDuration":"1800s"},{"duration":"1900s"}]}"#.utf8)
        let provider = GoogleRoutesProvider(apiKey: "k", http: http)
        let check = try await provider.checkDelay(origin: .address("A"), destination: .address("B"), alternatives: true)
        XCTAssertEqual(check.delayS, 200)
        XCTAssertEqual(check.alternativeDurationsS, [1900])
        let request = try XCTUnwrap(http.requests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Goog-FieldMask"), "routes.duration,routes.staticDuration")
        XCTAssertNil(request.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier"))
        let body = try jsonBody(request)
        XCTAssertNil(body["extraComputations"])
        XCTAssertEqual(body["computeAlternativeRoutes"] as? Bool, true)
    }

    func testRouteShapeOnlyOnTheFirstPlainCheck() async throws {
        let http = FakeHTTPClient()
        http.body = Data(#"{"routes":[{"duration":"2000s","staticDuration":"1800s","polyline":{"encodedPolyline":"_p~iF~ps|U_ulLnnqC_mqNvxq`@"}}]}"#.utf8)
        let provider = GoogleRoutesProvider(apiKey: "k", http: http)
        provider.routeShapeOnNextCheck = true
        let first = try await provider.checkDelay(origin: .address("A"), destination: .address("B"), alternatives: false)
        XCTAssertEqual(first.points.count, 3)
        XCTAssertEqual(http.requests[0].value(forHTTPHeaderField: "X-Goog-FieldMask"),
                       "routes.duration,routes.staticDuration,routes.polyline.encodedPolyline")
        XCTAssertNil(try jsonBody(http.requests[0])["extraComputations"]) // still a Pro call
        _ = try await provider.checkDelay(origin: .address("A"), destination: .address("B"), alternatives: false)
        XCTAssertEqual(http.requests[1].value(forHTTPHeaderField: "X-Goog-FieldMask"), "routes.duration,routes.staticDuration")
        XCTAssertFalse(provider.routeShapeOnNextCheck)
    }

    func testCheckSegmentSendsFutureDepartureTime() async throws {
        let http = FakeHTTPClient()
        http.body = Data(#"{"routes":[{"duration":"100s","staticDuration":"90s"}]}"#.utf8)
        let now = date("2026-11-26T17:00:00Z")
        let provider = GoogleRoutesProvider(apiKey: "k", http: http, now: { now })
        _ = try await provider.checkSegment(start: line[30], end: line[40], departureOffsetS: 600)
        let body = try jsonBody(try XCTUnwrap(http.requests.first))
        XCTAssertEqual(body["departureTime"] as? String, "2026-11-26T17:10:00Z")
    }

    func testGoogleErrorMessageIsPassedThrough() async {
        let http = FakeHTTPClient()
        http.status = 403
        http.body = Data(#"{"error":{"code":403,"message":"API key not valid."}}"#.utf8)
        let provider = GoogleRoutesProvider(apiKey: "k", http: http)
        do {
            _ = try await provider.checkDelay(origin: .address("A"), destination: .address("B"), alternatives: false)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? RoutesError, .api(status: 403, message: "API key not valid."))
        }
    }

    func testMissingKeySendsNothing() async {
        let http = FakeHTTPClient()
        let provider = GoogleRoutesProvider(apiKey: "", http: http)
        do {
            _ = try await provider.checkDelay(origin: .address("A"), destination: .address("B"), alternatives: false)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? RoutesError, .missingKey)
        }
        XCTAssertTrue(http.requests.isEmpty)
    }
}
