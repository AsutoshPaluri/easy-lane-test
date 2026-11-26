import Foundation

public struct MonitorConfig: Equatable {
    public var watchIntervalS: Double = 120 // Pro check every 2 minutes when delay is building
    public var calmIntervalS: Double = 240 // adaptive: every 4 minutes while the road is clear
    public var calmDelayS: Double = 60 // below this the road counts as clear
    public var minDelayS: Double = 180 // feature stays off below this
    public var jumpS: Double = 120 // delay must grow this much over the trip's lowest
    public var maxLocatesPerTrip = 2
    public var locateCooldownS: Double = 600
    public var probeOffsetsS: [Double] = [300, 600, 900, 1200]
    public var clearedRatio = 0.2 // jam stretch counts as clear at <= 20% of free-flow time...
    public var clearedFloorS: Double = 30 // ...or <= 30 s, whichever is larger
    public var fasterRouteMinSavingS: Double = 300

    public init() {}
}

public struct TickInput {
    public var now: Date
    public var location: Place
    public var speedMps: Double
    /// Distance driven this trip, from the phone.
    public var odometerM: Double
    /// Driver-set per route in phase 1.
    public var speedLimitMph: Double
    /// Manual "locate the jam now" (testing).
    public var forceLocate: Bool

    public init(now: Date, location: Place, speedMps: Double, odometerM: Double,
                speedLimitMph: Double, forceLocate: Bool = false) {
        self.now = now
        self.location = location
        self.speedMps = speedMps
        self.odometerM = odometerM
        self.speedLimitMph = speedLimitMph
        self.forceLocate = forceLocate
    }
}

public enum MonitorEvent: Equatable {
    case delay(seconds: Double)
    case jamLocated(distanceM: Double, lengthM: Double)
    case noJamFound
    case fasterRoute(savingS: Double)
    case jamCleared
    case budgetExhausted(BillingSKU)
    case error(operation: String, message: String)
    case advice(SpeedAdvice, remainingM: Double, secondsLeft: Double?)
}

public struct TrackedJam: Equatable {
    public var jam: Jam
    public var odometerAtLocateM: Double
    public var clearAt: Date?
    public var probed = false

    public func distanceRemaining(odometerM: Double) -> Double {
        jam.distanceToStartM - (odometerM - odometerAtLocateM)
    }
}

/// Asutosh's tiered polling: Pro watches the delay; when it jumps, one Enterprise
/// call finds the jam; Pro probes on the jam stretch estimate when it clears;
/// speed advice then runs from GPS with no more calls.
/// Keep in step with prototype/trafficcore.py and web/core.js.
public final class TrafficMonitor {
    public let provider: TrafficProvider
    public let budget: CallBudget
    public let destination: Place
    public let config: MonitorConfig
    public let adviceConfig: AdviceConfig

    public private(set) var lastCheck: Date?
    public private(set) var lastDelay: Double?
    public private(set) var lowestDelay: Double?
    public private(set) var locatesThisTrip = 0
    public private(set) var lastLocate: Date?
    public private(set) var jam: TrackedJam?
    private var budgetWarned = false
    private var busy = false

    public init(provider: TrafficProvider, budget: CallBudget, destination: Place,
                config: MonitorConfig = MonitorConfig(), adviceConfig: AdviceConfig = AdviceConfig()) {
        self.provider = provider
        self.budget = budget
        self.destination = destination
        self.config = config
        self.adviceConfig = adviceConfig
    }

    /// Forces the next tick to run a delay check (manual "check now").
    public func checkSoon() { lastCheck = nil }

    public func tick(_ input: TickInput) async -> [MonitorEvent] {
        guard !busy else { return [] } // never overlap calls
        busy = true
        defer { busy = false }

        var events: [MonitorEvent] = []
        let due = lastCheck.map { input.now.timeIntervalSince($0) >= interval } ?? true

        if due {
            if spend(.checkDelay, at: input.now) {
                lastCheck = input.now
                do {
                    let check = try await provider.checkDelay(origin: input.location, destination: destination, alternatives: false)
                    let delay = check.delayS
                    let firstCheck = lowestDelay == nil
                    lastDelay = delay
                    lowestDelay = min(lowestDelay ?? delay, delay)
                    events.append(.delay(seconds: delay))
                    if jam != nil, delay < config.calmDelayS {
                        jam = nil
                        events.append(.jamCleared)
                    } else if jam == nil, shouldLocate(delay: delay, now: input.now, firstCheck: firstCheck) {
                        await locate(input, &events)
                    }
                } catch {
                    events.append(.error(operation: "checkDelay", message: error.localizedDescription))
                }
            } else if !budgetWarned {
                budgetWarned = true
                events.append(.budgetExhausted(provider.sku(for: .checkDelay)))
            }
        }

        if input.forceLocate, jam == nil {
            await locate(input, &events)
        }

        if let tracked = jam {
            let remaining = tracked.distanceRemaining(odometerM: input.odometerM)
            if remaining <= 0 {
                jam = nil
            } else {
                if !tracked.probed, remaining <= adviceConfig.lookaheadM {
                    await probeClearTime(now: input.now, &events)
                }
                let secondsLeft = jam?.clearAt.map { $0.timeIntervalSince(input.now) }
                let advice = SpeedAdvisor.advise(distanceToJamM: remaining, secondsUntilClear: secondsLeft,
                                                 currentSpeedMps: input.speedMps, speedLimitMph: input.speedLimitMph,
                                                 flowSpeedMph: nil, config: adviceConfig)
                events.append(.advice(advice, remainingM: remaining, secondsLeft: secondsLeft))
            }
        }
        return events
    }

    // MARK: - Helpers

    private var interval: Double {
        if let lastDelay, lastDelay < config.calmDelayS { return config.calmIntervalS }
        return config.watchIntervalS
    }

    /// Counts the call before it is sent: a failed call may still bill.
    private func spend(_ operation: TrafficOperation, at now: Date) -> Bool {
        let sku = provider.sku(for: operation)
        guard budget.canSpend(sku, at: now) else { return false }
        budget.record(sku, at: now)
        return true
    }

    private func shouldLocate(delay: Double, now: Date, firstCheck: Bool) -> Bool {
        if delay < config.minDelayS { return false }
        let jumped = lowestDelay.map { delay - $0 >= config.jumpS } ?? false
        // A trip that starts with a big delay has no "jump" to see.
        let startedBad = firstCheck && delay >= config.minDelayS + config.jumpS
        guard jumped || startedBad else { return false }
        if locatesThisTrip >= config.maxLocatesPerTrip { return false }
        if let lastLocate, now.timeIntervalSince(lastLocate) < config.locateCooldownS { return false }
        return true
    }

    private func locate(_ input: TickInput, _ events: inout [MonitorEvent]) async {
        guard spend(.locateTraffic, at: input.now) else {
            events.append(.budgetExhausted(provider.sku(for: .locateTraffic)))
            return
        }
        locatesThisTrip += 1
        lastLocate = input.now
        let check: RouteCheck
        do {
            check = try await provider.locateTraffic(origin: input.location, destination: destination)
        } catch {
            events.append(.error(operation: "locateTraffic", message: error.localizedDescription))
            return
        }
        guard let found = JamFinder.firstJam(points: check.points, intervals: check.intervals) else {
            events.append(.noJamFound)
            return
        }
        jam = TrackedJam(jam: found, odometerAtLocateM: input.odometerM)
        events.append(.jamLocated(distanceM: found.distanceToStartM, lengthM: found.lengthM))

        // One Pro call with alternatives: is another route clearly faster?
        guard spend(.checkDelay, at: input.now) else { return }
        do {
            let alt = try await provider.checkDelay(origin: input.location, destination: destination, alternatives: true)
            if let best = alt.alternativeDurationsS.min() {
                let saving = alt.durationS - best
                if saving >= config.fasterRouteMinSavingS { events.append(.fasterRoute(savingS: saving)) }
            }
        } catch {
            events.append(.error(operation: "alternatives", message: error.localizedDescription))
        }
    }

    private func probeClearTime(now: Date, _ events: inout [MonitorEvent]) async {
        guard var tracked = jam else { return }
        tracked.probed = true
        jam = tracked
        for offset in config.probeOffsetsS {
            guard spend(.checkSegment, at: now) else {
                events.append(.budgetExhausted(provider.sku(for: .checkSegment)))
                return
            }
            do {
                let check = try await provider.checkSegment(start: tracked.jam.startPoint, end: tracked.jam.endPoint,
                                                            departureOffsetS: offset)
                let allowed = max(config.clearedFloorS, config.clearedRatio * check.staticDurationS)
                if check.delayS <= allowed {
                    tracked.clearAt = now.addingTimeInterval(offset)
                    jam = tracked
                    return
                }
            } catch {
                events.append(.error(operation: "checkSegment", message: error.localizedDescription))
                return
            }
        }
        // Not clear within the longest probe: clear time stays unknown (awareness only).
    }
}
