import Foundation

public enum Polyline {
    public enum DecodeError: Error, Equatable { case truncated }

    /// Decodes Google's encoded polyline format (precision 5).
    public static func decode(_ encoded: String) throws -> [Coordinate] {
        let bytes = Array(encoded.utf8)
        var index = 0
        var lat = 0
        var lng = 0
        var points: [Coordinate] = []
        while index < bytes.count {
            var deltas: [Int] = []
            for _ in 0..<2 {
                var result = 0
                var shift = 0
                var byte = 0
                repeat {
                    guard index < bytes.count else { throw DecodeError.truncated }
                    byte = Int(bytes[index]) - 63
                    index += 1
                    result |= (byte & 0x1F) << shift
                    shift += 5
                } while byte >= 0x20
                deltas.append((result & 1) != 0 ? ~(result >> 1) : (result >> 1))
            }
            lat += deltas[0]
            lng += deltas[1]
            points.append(Coordinate(latitude: Double(lat) / 1e5, longitude: Double(lng) / 1e5))
        }
        return points
    }

    /// Great-circle distance in metres.
    public static func distance(_ a: Coordinate, _ b: Coordinate) -> Double {
        let r = 6_371_008.8
        let rad = Double.pi / 180
        let lat1 = a.latitude * rad
        let lat2 = b.latitude * rad
        let dLat = lat2 - lat1
        let dLon = (b.longitude - a.longitude) * rad
        let h = pow(sin(dLat / 2), 2) + cos(lat1) * cos(lat2) * pow(sin(dLon / 2), 2)
        return 2 * r * asin(min(1, h.squareRoot()))
    }

    /// Distance from the first point to each point, in metres.
    public static func cumulativeDistances(_ points: [Coordinate]) -> [Double] {
        guard !points.isEmpty else { return [] }
        var out = [Double](repeating: 0, count: points.count)
        for i in 1..<points.count {
            out[i] = out[i - 1] + distance(points[i - 1], points[i])
        }
        return out
    }
}

public struct Jam: Equatable {
    /// Metres from the route's origin (the driver when the call was made).
    public var distanceToStartM: Double
    public var lengthM: Double
    public var startPoint: Coordinate
    public var endPoint: Coordinate
}

public enum JamFinder {
    /// The first TRAFFIC_JAM stretch along the route, merging touching jam intervals.
    /// Jams shorter than `minLengthM` count as noise.
    public static func firstJam(points: [Coordinate], intervals: [SpeedInterval], minLengthM: Double = 200) -> Jam? {
        guard points.count >= 2 else { return nil }
        let cum = Polyline.cumulativeDistances(points)
        let last = points.count - 1
        func clampIndex(_ i: Int) -> Int { max(0, min(i, last)) }
        let ordered = intervals.sorted { $0.start < $1.start }
        var i = 0
        while i < ordered.count {
            let interval = ordered[i]
            guard interval.speed == .trafficJam else {
                i += 1
                continue
            }
            let start = clampIndex(interval.start)
            var end = clampIndex(interval.end)
            var j = i + 1
            while j < ordered.count, ordered[j].speed == .trafficJam, ordered[j].start <= end {
                end = max(end, clampIndex(ordered[j].end))
                j += 1
            }
            let length = cum[end] - cum[start]
            if length >= minLengthM {
                return Jam(distanceToStartM: cum[start], lengthM: length,
                           startPoint: points[start], endPoint: points[end])
            }
            i = j
        }
        return nil
    }
}
