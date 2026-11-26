import Foundation

/// Units: metres, seconds and metres per second inside; mph only at the edges.
public enum Units {
    public static let mpsPerMph = 0.44704
    public static let metersPerMile = 1609.344

    public static func mphToMps(_ mph: Double) -> Double { mph * mpsPerMph }
    public static func mpsToMph(_ mps: Double) -> Double { mps / mpsPerMph }
}

public struct Coordinate: Equatable, Codable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// A route endpoint: the phone's position, or an address the driver typed.
public enum Place: Equatable {
    case coordinate(Coordinate)
    case address(String)
}

/// Google's speed categories for a stretch of the route polyline.
public enum TrafficSpeed: String, Equatable {
    case normal = "NORMAL"
    case slow = "SLOW"
    case trafficJam = "TRAFFIC_JAM"
    case unspecified = "SPEED_UNSPECIFIED"
}

public struct SpeedInterval: Equatable {
    /// Inclusive polyline point index. Omitted in Google's JSON means 0.
    public var start: Int
    /// Exclusive polyline point index.
    public var end: Int
    public var speed: TrafficSpeed

    public init(start: Int, end: Int, speed: TrafficSpeed) {
        self.start = start
        self.end = end
        self.speed = speed
    }
}

/// Which Google billing SKU a call lands on. Other providers map their own calls onto these.
public enum BillingSKU: String, CaseIterable, Codable {
    case essentials, pro, enterprise
}

public struct RouteCheck: Equatable {
    public var durationS: Double
    public var staticDurationS: Double
    public var points: [Coordinate]
    public var intervals: [SpeedInterval]
    public var alternativeDurationsS: [Double]

    public init(durationS: Double, staticDurationS: Double, points: [Coordinate] = [],
                intervals: [SpeedInterval] = [], alternativeDurationsS: [Double] = []) {
        self.durationS = durationS
        self.staticDurationS = staticDurationS
        self.points = points
        self.intervals = intervals
        self.alternativeDurationsS = alternativeDurationsS
    }

    /// Extra time caused by traffic, never negative.
    public var delayS: Double { max(0, durationS - staticDurationS) }
}

public enum RoutesDuration {
    public struct FormatError: Error, Equatable { public let value: String }

    /// Routes API durations are strings like "2420s" or "3.5s".
    public static func parse(_ value: String?) throws -> Double? {
        guard let value else { return nil }
        let text = value.trimmingCharacters(in: .whitespaces)
        guard text.hasSuffix("s"), let number = Double(text.dropLast()) else {
            throw FormatError(value: value)
        }
        return number
    }
}
