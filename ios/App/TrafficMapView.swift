import CoreLocation
import GoogleMaps
import SwiftUI
import TrafficCore

/// Google's map (Maps SDK for iOS). The Routes terms forbid showing Routes results on a
/// non-Google map, so this is Google's map, not MapKit. Google's live traffic layer comes
/// with the map and makes no Routes calls.
struct TrafficMapView: UIViewRepresentable {
    var me: CLLocationCoordinate2D?
    var spans: [TrafficSpan]
    var hasTraffic: Bool
    var jam: Coordinate?
    var jamTitle: String
    var jamCaption: String
    @Binding var following: Bool

    static let routeColor = UIColor(red: 0.12, green: 0.44, blue: 0.92, alpha: 1)
    static let slowColor = UIColor(red: 0.94, green: 0.63, blue: 0.13, alpha: 1)
    static let jamColor = UIColor(red: 0.83, green: 0.18, blue: 0.18, alpha: 1)

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> GMSMapView {
        let options = GMSMapViewOptions()
        options.camera = GMSCameraPosition(latitude: 39.5, longitude: -98.35, zoom: 4)
        let map = GMSMapView(options: options)
        map.isTrafficEnabled = true
        map.isMyLocationEnabled = true // Google's blue dot, from the location permission the app already has
        map.settings.compassButton = true
        map.padding = UIEdgeInsets(top: 110, left: 0, bottom: 0, right: 0) // under the "Where to?" bar
        map.settings.rotateGestures = false
        map.settings.tiltGestures = false
        map.delegate = context.coordinator
        return map
    }

    func updateUIView(_ map: GMSMapView, context: Context) {
        let c = context.coordinator
        c.parent = self

        if c.drawnSpans != spans || c.drawnHasTraffic != hasTraffic {
            c.lines.forEach { $0.map = nil }
            c.lines = spans.map { span in
                let path = GMSMutablePath()
                span.points.forEach { path.add(CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)) }
                let line = GMSPolyline(path: path)
                line.strokeWidth = 7
                line.strokeColor = Self.color(span.speed).withAlphaComponent(hasTraffic ? 0.95 : 0.75)
                line.zIndex = span.speed == .trafficJam ? 3 : 2
                line.map = map
                return line
            }
            c.drawnSpans = spans
            c.drawnHasTraffic = hasTraffic
        }

        if let jam {
            let position = CLLocationCoordinate2D(latitude: jam.latitude, longitude: jam.longitude)
            let isNew = c.jamMarker == nil
            let marker = c.jamMarker ?? GMSMarker()
            marker.position = position
            marker.icon = GMSMarker.markerImage(with: Self.jamColor)
            marker.title = jamTitle
            marker.snippet = jamCaption
            marker.zIndex = 9
            marker.map = map
            c.jamMarker = marker
            if isNew {
                map.selectedMarker = marker // show the caption without a tap
                c.lastMe = nil // let the follow step below frame you and the jam
            } else if map.selectedMarker === marker {
                map.selectedMarker = marker // refresh the caption
            }
        } else if let marker = c.jamMarker {
            marker.map = nil
            c.jamMarker = nil
            c.centered = false // zoom back in on you once the jam is gone
        }

        // Follow the driver. While a jam is shown, keep you and the jam both in view, with room
        // above for the jam's caption and the speed badge, so the caption isn't cut off.
        if following, let me {
            let moved = c.lastMe.map { $0.latitude != me.latitude || $0.longitude != me.longitude } ?? true
            if let marker = c.jamMarker {
                if moved {
                    let bounds = GMSCoordinateBounds(coordinate: me, coordinate: marker.position)
                    // Wide side margins: the caption box is centred on the pin and can be ~200 pt wide.
                    let insets = UIEdgeInsets(top: 90, left: 120, bottom: 130, right: 120)
                    map.animate(with: GMSCameraUpdate.fit(bounds, with: insets))
                }
                c.centered = true
            } else if !c.centered {
                map.camera = GMSCameraPosition(target: me, zoom: 15)
                c.centered = true
            } else if moved {
                map.animate(toLocation: me)
            }
            c.lastMe = me
        }
    }

    static func color(_ speed: TrafficSpeed) -> UIColor {
        switch speed {
        case .slow: return slowColor
        case .trafficJam: return jamColor
        case .normal, .unspecified: return routeColor
        }
    }

    final class Coordinator: NSObject, GMSMapViewDelegate {
        var parent: TrafficMapView
        var lines: [GMSPolyline] = []
        var drawnSpans: [TrafficSpan] = []
        var drawnHasTraffic = false
        var jamMarker: GMSMarker?
        var centered = false
        var lastMe: CLLocationCoordinate2D?

        init(_ parent: TrafficMapView) { self.parent = parent }

        /// Panning by hand stops the map following you until Re-center is tapped.
        func mapView(_ mapView: GMSMapView, willMove gesture: Bool) {
            guard gesture else { return }
            DispatchQueue.main.async { self.parent.following = false }
        }
    }
}

/// The suggested speed, shown over the map. The number comes from `SpeedAdvisor`, which
/// enforces the rules (never above your speed or the limit, never below limit - 5).
struct SpeedBadge: View {
    let mph: Int

    var body: some View {
        VStack(spacing: 0) {
            Text("\(mph)").font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
            Text("MPH SUGGESTED").font(.caption2.weight(.semibold))
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.white, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.accentColor, lineWidth: 5))
        .shadow(radius: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Suggested speed \(mph) miles per hour")
    }
}
