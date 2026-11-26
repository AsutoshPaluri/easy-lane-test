import CoreLocation
import Foundation

struct LocationFix {
    var coordinate: CLLocationCoordinate2D
    var speedMps: Double
    var odometerM: Double
    var timestamp: Date
}

/// Core Location for driving: best accuracy, an odometer for the trip, and fixes worse
/// than 50 m dropped so the jam distance doesn't drift.
final class LocationService: NSObject, CLLocationManagerDelegate {
    var onFix: ((LocationFix) -> Void)?
    var onAuthorizationChange: ((CLAuthorizationStatus) -> Void)?

    private let manager = CLLocationManager()
    private var last: CLLocation?
    private(set) var odometerM: Double = 0

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .automotiveNavigation
        manager.distanceFilter = 10
        manager.pausesLocationUpdatesAutomatically = false
    }

    var authorization: CLAuthorizationStatus { manager.authorizationStatus }

    func requestPermission() {
        manager.requestWhenInUseAuthorization()
    }

    func start() {
        odometerM = 0
        last = nil
        if AppConfig.hasBackgroundLocationMode {
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
        }
        manager.startUpdatingLocation()
    }

    func stop() {
        manager.stopUpdatingLocation()
        if AppConfig.hasBackgroundLocationMode {
            manager.allowsBackgroundLocationUpdates = false
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onAuthorizationChange?(manager.authorizationStatus)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for location in locations where location.horizontalAccuracy >= 0 && location.horizontalAccuracy <= 50 {
            if let last {
                let step = location.distance(from: last)
                // Ignore GPS jitter while stopped.
                if step >= 3 { odometerM += step }
            }
            last = location
            let speed = location.speed >= 0 ? location.speed : 0
            onFix?(LocationFix(coordinate: location.coordinate, speedMps: speed,
                               odometerM: odometerM, timestamp: location.timestamp))
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Keep going: Core Location retries by itself. The view model shows stale GPS.
    }
}
