import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public protocol HTTPClient {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionHTTPClient: HTTPClient {
    public let session: URLSession
    public init(session: URLSession = .shared) { self.session = session }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw RoutesError.badResponse }
        return (data, http)
    }
}

public enum RoutesError: Error, Equatable, LocalizedError {
    case missingKey
    case badResponse
    case noRoute
    case api(status: Int, message: String)

    public var errorDescription: String? {
        switch self {
        case .missingKey: return "No Google Maps API key is set."
        case .badResponse: return "Google sent a response the app couldn't read."
        case .noRoute: return "Google found no route. Check the destination."
        case let .api(status, message): return "Routes API error \(status): \(message)"
        }
    }
}

/// Google Routes API `computeRoutes`.
/// Billing (Google's SKU page, read 2026-11-26): TRAFFIC_AWARE routing is Pro;
/// adding TRAFFIC_ON_POLYLINE is Enterprise.
public final class GoogleRoutesProvider: TrafficProvider {
    public static let endpoint = URL(string: "https://routes.googleapis.com/directions/v2:computeRoutes")!

    private let apiKey: String
    private let bundleIdentifier: String?
    private let http: HTTPClient
    private let now: () -> Date

    /// When true, the next plain delay check also asks for the route shape (for the map),
    /// then turns itself off. Set it at trip start. The polyline field doesn't change the SKU:
    /// TRAFFIC_AWARE routing is what bills as Pro.
    public var routeShapeOnNextCheck = false

    /// `bundleIdentifier` is sent as X-Ios-Bundle-Identifier so an iOS-restricted key works.
    public init(apiKey: String, bundleIdentifier: String? = nil,
                http: HTTPClient = URLSessionHTTPClient(), now: @escaping () -> Date = Date.init) {
        self.apiKey = apiKey
        self.bundleIdentifier = bundleIdentifier
        self.http = http
        self.now = now
    }

    public func sku(for operation: TrafficOperation) -> BillingSKU {
        switch operation {
        case .checkDelay, .checkSegment: return .pro
        case .locateTraffic: return .enterprise
        }
    }

    public func checkDelay(origin: Place, destination: Place, alternatives: Bool) async throws -> RouteCheck {
        var body = baseBody(origin: Self.waypoint(origin), destination: Self.waypoint(destination))
        if alternatives { body["computeAlternativeRoutes"] = true }
        let wantShape = routeShapeOnNextCheck && !alternatives
        if wantShape { routeShapeOnNextCheck = false }
        let mask = "routes.duration,routes.staticDuration" + (wantShape ? ",routes.polyline.encodedPolyline" : "")
        let routes = try await send(body, fieldMask: mask)
        var check = try Self.summary(routes[0])
        if wantShape, let encoded = routes[0].polyline?.encodedPolyline {
            check.points = try Polyline.decode(encoded)
        }
        check.alternativeDurationsS = try routes.dropFirst().map { try RoutesDuration.parse($0.duration) ?? 0 }
        return check
    }

    public func locateTraffic(origin: Place, destination: Place) async throws -> RouteCheck {
        var body = baseBody(origin: Self.waypoint(origin), destination: Self.waypoint(destination))
        body["extraComputations"] = ["TRAFFIC_ON_POLYLINE"]
        let mask = "routes.duration,routes.staticDuration,routes.polyline.encodedPolyline,routes.travelAdvisory.speedReadingIntervals"
        let routes = try await send(body, fieldMask: mask)
        let route = routes[0]
        var check = try Self.summary(route)
        if let encoded = route.polyline?.encodedPolyline {
            check.points = try Polyline.decode(encoded)
        }
        check.intervals = (route.travelAdvisory?.speedReadingIntervals ?? []).map {
            SpeedInterval(start: $0.startPolylinePointIndex ?? 0,
                          end: $0.endPolylinePointIndex ?? 0,
                          speed: TrafficSpeed(rawValue: $0.speed ?? "") ?? .unspecified)
        }
        return check
    }

    public func checkSegment(start: Coordinate, end: Coordinate, departureOffsetS: Double) async throws -> RouteCheck {
        var body = baseBody(origin: Self.waypoint(.coordinate(start)), destination: Self.waypoint(.coordinate(end)))
        if departureOffsetS > 0 {
            // Must be in the future for driving (RFC 3339).
            body["departureTime"] = Self.rfc3339.string(from: now().addingTimeInterval(departureOffsetS))
        }
        let routes = try await send(body, fieldMask: "routes.duration,routes.staticDuration")
        return try Self.summary(routes[0])
    }

    // MARK: - Request building

    private func baseBody(origin: [String: Any], destination: [String: Any]) -> [String: Any] {
        ["origin": origin, "destination": destination, "travelMode": "DRIVE", "routingPreference": "TRAFFIC_AWARE"]
    }

    static func waypoint(_ place: Place) -> [String: Any] {
        switch place {
        case let .coordinate(c):
            return ["location": ["latLng": ["latitude": c.latitude, "longitude": c.longitude]]]
        case let .address(text):
            return ["address": text]
        }
    }

    static let rfc3339: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private func send(_ body: [String: Any], fieldMask: String) async throws -> [RoutesResponse.Route] {
        guard !apiKey.isEmpty else { throw RoutesError.missingKey }
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "X-Goog-Api-Key")
        request.setValue(fieldMask, forHTTPHeaderField: "X-Goog-FieldMask")
        if let bundleIdentifier { request.setValue(bundleIdentifier, forHTTPHeaderField: "X-Ios-Bundle-Identifier") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])

        let (data, response) = try await http.send(request)
        guard (200..<300).contains(response.statusCode) else {
            let message = (try? JSONDecoder().decode(GoogleErrorEnvelope.self, from: data))?.error?.message
            throw RoutesError.api(status: response.statusCode, message: message ?? "no details")
        }
        let decoded: RoutesResponse
        do { decoded = try JSONDecoder().decode(RoutesResponse.self, from: data) } catch { throw RoutesError.badResponse }
        guard let routes = decoded.routes, !routes.isEmpty else { throw RoutesError.noRoute }
        return routes
    }

    static func summary(_ route: RoutesResponse.Route) throws -> RouteCheck {
        let duration = try RoutesDuration.parse(route.duration) ?? 0
        let staticDuration = try RoutesDuration.parse(route.staticDuration) ?? 0
        return RouteCheck(durationS: duration, staticDurationS: staticDuration)
    }
}

// MARK: - Response shapes (only the fields the field masks ask for)

struct RoutesResponse: Decodable {
    let routes: [Route]?

    struct Route: Decodable {
        let duration: String?
        let staticDuration: String?
        let distanceMeters: Int?
        let polyline: EncodedPolyline?
        let travelAdvisory: TravelAdvisory?
    }

    struct EncodedPolyline: Decodable {
        let encodedPolyline: String?
    }

    struct TravelAdvisory: Decodable {
        let speedReadingIntervals: [Interval]?
    }

    struct Interval: Decodable {
        let startPolylinePointIndex: Int?
        let endPolylinePointIndex: Int?
        let speed: String?
    }
}

struct GoogleErrorEnvelope: Decodable {
    let error: Body?
    struct Body: Decodable { let message: String? }
}
