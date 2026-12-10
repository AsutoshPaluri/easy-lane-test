import GoogleMaps
import SwiftUI

@main
struct EasyLaneApp: App {
    @StateObject private var trip = TripViewModel()

    init() {
        // Same key as the Routes calls. Its API restrictions must include "Maps SDK for iOS".
        if let key = AppConfig.googleMapsAPIKey { GMSServices.provideAPIKey(key) }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(trip)
        }
    }
}
