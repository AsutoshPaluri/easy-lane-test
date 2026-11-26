import Foundation

public enum TrafficOperation {
    /// Traffic-aware delay for the whole trip (Google: Compute Routes Pro).
    case checkDelay
    /// Where the jams are along the route (Google: Compute Routes Enterprise, traffic on polyline).
    case locateTraffic
    /// Forecast for just the jam stretch at a future departure (Google: Compute Routes Pro).
    case checkSegment
}

/// Any traffic source implements this: Google now, TomTom or HERE later.
/// Each operation reports which billing SKU it lands on so `CallBudget` works for any provider.
public protocol TrafficProvider: AnyObject {
    func sku(for operation: TrafficOperation) -> BillingSKU
    func checkDelay(origin: Place, destination: Place, alternatives: Bool) async throws -> RouteCheck
    func locateTraffic(origin: Place, destination: Place) async throws -> RouteCheck
    func checkSegment(start: Coordinate, end: Coordinate, departureOffsetS: Double) async throws -> RouteCheck
}
