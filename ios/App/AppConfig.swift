import Foundation

/// The Google key comes from Secrets.xcconfig (gitignored) via Info.plist, never from source.
enum AppConfig {
    static var googleMapsAPIKey: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "GOOGLE_MAPS_API_KEY") as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        // An unset build setting leaves the literal "$(GOOGLE_MAPS_API_KEY)" behind.
        if trimmed.isEmpty || trimmed.hasPrefix("$(") { return nil }
        return trimmed
    }

    static var bundleIdentifier: String? { Bundle.main.bundleIdentifier }

    /// Only true when Info.plist lists "location" under UIBackgroundModes.
    /// Setting allowsBackgroundLocationUpdates without it crashes the app.
    static var hasBackgroundLocationMode: Bool {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        return modes.contains("location")
    }
}
