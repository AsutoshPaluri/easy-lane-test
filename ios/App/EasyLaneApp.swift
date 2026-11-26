import SwiftUI

@main
struct EasyLaneApp: App {
    @StateObject private var trip = TripViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(trip)
        }
    }
}
