import Foundation
@testable import TrafficCore

let mile = Units.metersPerMile
let stepDeg = 0.1 * mile / 111_195 // degrees of latitude per 0.1 mile

/// A straight north-south line, points about 0.1 mile apart (same as the JS and Python tests).
let line: [Coordinate] = (0...50).map { Coordinate(latitude: 37 + Double($0) * stepDeg, longitude: -121) }

func mph(_ value: Double) -> Double { Units.mphToMps(value) }

func date(_ iso: String) -> Date {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: iso)!
}

final class FakeProvider: TrafficProvider {
    var calls: [String] = []
    var delay: () -> RouteCheck = { RouteCheck(durationS: 100, staticDurationS: 100) }
    var alternatives: () -> RouteCheck = { RouteCheck(durationS: 100, staticDurationS: 100) }
    var locate: () -> RouteCheck = { RouteCheck(durationS: 100, staticDurationS: 100) }
    var segment: (Double) -> RouteCheck = { _ in RouteCheck(durationS: 100, staticDurationS: 100) }

    func sku(for operation: TrafficOperation) -> BillingSKU {
        operation == .locateTraffic ? .enterprise : .pro
    }

    func checkDelay(origin: Place, destination: Place, alternatives: Bool) async throws -> RouteCheck {
        calls.append(alternatives ? "alternatives" : "checkDelay")
        return alternatives ? self.alternatives() : delay()
    }

    func locateTraffic(origin: Place, destination: Place) async throws -> RouteCheck {
        calls.append("locateTraffic")
        return locate()
    }

    func checkSegment(start: Coordinate, end: Coordinate, departureOffsetS: Double) async throws -> RouteCheck {
        calls.append("checkSegment:\(Int(departureOffsetS))")
        return segment(departureOffsetS)
    }
}

final class FakeHTTPClient: HTTPClient {
    var status = 200
    var body = Data()
    private(set) var requests: [URLRequest] = []

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (body, response)
    }
}
