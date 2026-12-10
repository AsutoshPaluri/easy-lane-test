import CoreLocation
import Foundation
import TrafficCore

@MainActor
final class TripViewModel: ObservableObject {
    // Settings (kept between launches)
    @Published var destination: String = UserDefaults.standard.string(forKey: "destination") ?? "" {
        didSet { UserDefaults.standard.set(destination, forKey: "destination") }
    }
    @Published var speedLimitMph: Int = {
        let saved = UserDefaults.standard.integer(forKey: "speedLimitMph")
        return saved == 0 ? 65 : saved
    }() {
        didSet { UserDefaults.standard.set(speedLimitMph, forKey: "speedLimitMph") }
    }
    @Published var voiceOn: Bool = !UserDefaults.standard.bool(forKey: "voiceOff") {
        didSet {
            UserDefaults.standard.set(!voiceOn, forKey: "voiceOff")
            announcer.enabled = voiceOn
        }
    }
    @Published var acceptedSafetyNotice = UserDefaults.standard.bool(forKey: "acceptedSafetyNotice") {
        didSet { UserDefaults.standard.set(acceptedSafetyNotice, forKey: "acceptedSafetyNotice") }
    }

    // Trip state
    @Published private(set) var running = false
    @Published private(set) var headline = "Not running"
    @Published private(set) var detail = ""
    @Published private(set) var laneHint = false
    @Published private(set) var currentMph: Int?
    @Published private(set) var lastDelayText = "-"
    @Published private(set) var log: [String] = []
    @Published private(set) var proUsed = (month: 0, day: 0)
    @Published private(set) var enterpriseUsed = (month: 0, day: 0)
    @Published var errorMessage: String?

    // Map state
    @Published private(set) var myCoordinate: CLLocationCoordinate2D?
    @Published private(set) var routeSpans: [TrafficSpan] = []
    /// True once the spans carry Google's traffic colors (Enterprise call), false for the plain route shape.
    @Published private(set) var routeHasTraffic = false
    @Published private(set) var jamPoint: Coordinate?
    @Published private(set) var jamTitle = ""
    @Published private(set) var jamCaption = ""
    /// The speed suggestion shown on the map; only ever an ease-off number from SpeedAdvisor.
    @Published private(set) var suggestedMph: Int?

    let budget = CallBudget(limits: .asutosh, store: UserDefaultsBudgetStore())
    var hasKey: Bool { AppConfig.googleMapsAPIKey != nil }

    private let location = LocationService()
    private let announcer = Announcer()
    private var monitor: TrafficMonitor?
    private var lastFix: LocationFix?
    private var lastTick: Date?
    private var tickTask: Task<Void, Never>?
    private var forceLocateNext = false

    init() {
        announcer.enabled = voiceOn
        refreshUsage()
        location.onFix = { [weak self] fix in
            Task { @MainActor in self?.handle(fix) }
        }
    }

    func start() {
        errorMessage = nil
        guard let key = AppConfig.googleMapsAPIKey else {
            errorMessage = "No API key. Put it in Secrets.xcconfig (see ios/README.md)."
            return
        }
        let dest = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dest.isEmpty else {
            errorMessage = "Enter a destination first."
            return
        }
        let google = GoogleRoutesProvider(apiKey: key, bundleIdentifier: AppConfig.bundleIdentifier)
        google.routeShapeOnNextCheck = true // route line for the map from the trip's first check (no extra call)
        let provider = MapRecordingProvider(inner: google) { [weak self] check, hasTraffic in
            Task { @MainActor in self?.showRoute(check, hasTraffic: hasTraffic) }
        }
        monitor = TrafficMonitor(provider: provider, budget: budget, destination: Self.place(from: dest))
        clearMap()
        location.requestPermission()
        location.start()
        lastTick = nil
        running = true
        headline = "Waiting for GPS"
        detail = ""
        laneHint = false
        append("Trip started to \(dest)")
    }

    func stop() {
        location.stop()
        tickTask?.cancel()
        tickTask = nil
        monitor = nil
        running = false
        headline = "Not running"
        detail = ""
        laneHint = false
        currentMph = nil
        lastDelayText = "-"
        clearMap() // route line and jam go with the trip
        append("Trip stopped")
    }

    /// Manual Pro check on the next GPS fix (testing).
    func checkNow() {
        monitor?.checkSoon()
        lastTick = nil
    }

    /// Manual Enterprise locate on the next GPS fix (testing). Costs one Enterprise call.
    func locateNow() {
        forceLocateNext = true
        lastTick = nil
    }

    // MARK: - Ticks

    private func handle(_ fix: LocationFix) {
        lastFix = fix
        myCoordinate = fix.coordinate
        currentMph = Int(Units.mpsToMph(fix.speedMps).rounded())
        guard running, let monitor else { return }
        // Throttle: the monitor runs at most every 5 s; it decides itself when to call Google.
        if let lastTick, fix.timestamp.timeIntervalSince(lastTick) < 5 { return }
        guard tickTask == nil else { return }
        lastTick = fix.timestamp
        let input = TickInput(now: Date(),
                              location: .coordinate(Coordinate(latitude: fix.coordinate.latitude,
                                                               longitude: fix.coordinate.longitude)),
                              speedMps: fix.speedMps,
                              odometerM: fix.odometerM,
                              speedLimitMph: Double(speedLimitMph),
                              forceLocate: forceLocateNext)
        forceLocateNext = false
        tickTask = Task { [weak self] in
            let events = await monitor.tick(input)
            // Drop results from a trip that was stopped (or replaced) meanwhile.
            guard let self, self.monitor === monitor else { return }
            self.tickTask = nil
            self.apply(events)
        }
    }

    private func apply(_ events: [MonitorEvent]) {
        refreshUsage()
        if headline == "Waiting for GPS" { headline = "Watching traffic" }
        for event in events {
            switch event {
            case let .delay(seconds):
                lastDelayText = Self.minutes(seconds)
                if seconds < 60, monitor?.jam == nil { headline = "Watching traffic"; detail = "Road looks clear" }
            case let .jamLocated(distanceM, lengthM):
                append("Jam \(Self.miles(distanceM)) ahead, \(Self.miles(lengthM)) long")
            case .noJamFound:
                append("Delay is spread out, no single jam found")
            case let .fasterRoute(savingS):
                append("Another route may save \(Self.minutes(savingS))")
                announcer.say("A faster route may be available. Check your maps app when it's safe.")
            case .jamCleared:
                clearJam()
                headline = "Watching traffic"
                detail = "Jam has cleared"
                laneHint = false
                append("Jam cleared")
            case let .budgetExhausted(sku):
                append("Daily or monthly \(sku.rawValue) cap reached, no more calls")
                errorMessage = "Call cap reached for \(sku.rawValue). The app stops calling Google until it resets."
            case let .error(operation, message):
                append("\(operation) failed: \(message)")
            case let .advice(advice, remainingM, _):
                show(advice, remainingM: remainingM)
                showJamOnMap(advice, remainingM: remainingM)
            }
        }
        if monitor?.jam == nil { clearJam() } // passed it, or it cleared
    }

    // MARK: - Map

    private func showRoute(_ check: RouteCheck, hasTraffic: Bool) {
        guard running, !check.points.isEmpty else { return }
        routeSpans = TrafficSpans.split(points: check.points, intervals: check.intervals)
        routeHasTraffic = hasTraffic
    }

    private func showJamOnMap(_ advice: SpeedAdvice, remainingM: Double) {
        guard let tracked = monitor?.jam else { return }
        jamPoint = tracked.jam.startPoint
        let when: String
        if let clearAt = tracked.clearAt {
            when = "should clear around \(clearAt.formatted(date: .omitted, time: .shortened))"
        } else {
            when = tracked.probed ? "clear time unknown" : "checking clear time"
        }
        jamTitle = "Jam in \(Self.miles(remainingM))"
        jamCaption = when.prefix(1).uppercased() + when.dropFirst() // short lines keep the caption narrow
        if case let .easeOff(target, _) = advice { suggestedMph = target } else { suggestedMph = nil }
    }

    private func clearJam() {
        jamPoint = nil
        jamTitle = ""
        jamCaption = ""
        suggestedMph = nil
    }

    private func clearMap() {
        clearJam()
        routeSpans = []
        routeHasTraffic = false
    }

    private func show(_ advice: SpeedAdvice, remainingM: Double) {
        laneHint = advice.laneHint
        switch advice {
        case .quiet:
            headline = "Traffic \(Self.miles(remainingM)) ahead"
            detail = "Keep your speed"
        case .trafficAhead:
            headline = "Traffic \(Self.miles(remainingM)) ahead"
            detail = "Clear time unknown"
            // Same words each time, so the 2-minute repeat guard holds.
            announcer.say("Traffic ahead. Move to the right lane when it's safe.")
        case let .easeOff(target, _):
            headline = "Consider \(target) mph"
            detail = "Jam \(Self.miles(remainingM)) ahead should clear as you arrive"
            announcer.say("Traffic ahead. Consider easing off to \(target). Move to the right lane when it's safe.")
        }
    }

    private func refreshUsage() {
        let now = Date()
        proUsed = budget.used(.pro, at: now)
        enterpriseUsed = budget.used(.enterprise, at: now)
    }

    private func append(_ line: String) {
        let time = Date().formatted(date: .omitted, time: .shortened)
        log.insert("\(time)  \(line)", at: 0)
        if log.count > 50 { log.removeLast() }
    }

    // MARK: - Formatting

    static func place(from text: String) -> Place {
        let parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 2, let lat = Double(parts[0]), let lng = Double(parts[1]),
           (-90...90).contains(lat), (-180...180).contains(lng) {
            return .coordinate(Coordinate(latitude: lat, longitude: lng))
        }
        return .address(text)
    }

    static func miles(_ meters: Double) -> String {
        let miles = meters / Units.metersPerMile
        return miles < 0.95 ? String(format: "%.1f mi", miles) : String(format: "%.0f mi", miles)
    }

    static func minutes(_ seconds: Double) -> String {
        seconds < 60 ? "\(Int(seconds)) s" : "\(Int((seconds / 60).rounded())) min"
    }
}

/// Passes calls straight to Google and hands any route shape to the map.
/// Adds no calls: the monitor still counts every call through CallBudget first.
final class MapRecordingProvider: TrafficProvider {
    let inner: GoogleRoutesProvider
    let onRoute: (RouteCheck, Bool) -> Void

    init(inner: GoogleRoutesProvider, onRoute: @escaping (RouteCheck, Bool) -> Void) {
        self.inner = inner
        self.onRoute = onRoute
    }

    func sku(for operation: TrafficOperation) -> BillingSKU { inner.sku(for: operation) }

    func checkDelay(origin: Place, destination: Place, alternatives: Bool) async throws -> RouteCheck {
        let check = try await inner.checkDelay(origin: origin, destination: destination, alternatives: alternatives)
        if !check.points.isEmpty { onRoute(check, false) }
        return check
    }

    func locateTraffic(origin: Place, destination: Place) async throws -> RouteCheck {
        let check = try await inner.locateTraffic(origin: origin, destination: destination)
        onRoute(check, true)
        return check
    }

    func checkSegment(start: Coordinate, end: Coordinate, departureOffsetS: Double) async throws -> RouteCheck {
        try await inner.checkSegment(start: start, end: end, departureOffsetS: departureOffsetS)
    }
}
