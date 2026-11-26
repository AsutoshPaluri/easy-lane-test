import Foundation

public struct AdviceConfig: Equatable {
    /// Never suggest lower than (limit - this).
    public var floorBelowLimitMph: Double = 5
    /// Don't speak up for a change smaller than this.
    public var minChangeMph: Double = 2
    /// No advice below this speed (city streets, parking lots, already in traffic).
    public var minCurrentSpeedMph: Double = 20
    /// Driver-set distance ahead to care about.
    public var lookaheadM: Double = 5 * Units.metersPerMile

    public init() {}
}

public enum SpeedAdvice: Equatable {
    case quiet(reason: String)
    /// We know where the jam is but can't give a speed. Lane hint applies.
    case trafficAhead(distanceM: Double, reason: String)
    /// Consider easing off to `targetMph`. Lane hint applies.
    case easeOff(targetMph: Int, distanceM: Double)

    /// "Move to the right lane when it's safe" is shown with any jam advice, never on its own.
    public var laneHint: Bool {
        if case .quiet = self { return false }
        return true
    }
}

public enum SpeedAdvisor {
    /// target = distance to jam / time until clear, clamped by Asutosh's rules:
    /// - never above the speed limit
    /// - never above the driver's current speed
    /// - never below (limit - 5 mph)
    /// - never below traffic flow, when a flow speed is known
    /// Keep in step with prototype/trafficcore.py and web/core.js.
    public static func advise(distanceToJamM: Double,
                              secondsUntilClear: Double?,
                              currentSpeedMps: Double,
                              speedLimitMph: Double,
                              flowSpeedMph: Double? = nil,
                              config: AdviceConfig = AdviceConfig()) -> SpeedAdvice {
        let currentMph = Units.mpsToMph(max(0, currentSpeedMps))

        if distanceToJamM <= 0 { return .quiet(reason: "at or past the jam") }
        if distanceToJamM > config.lookaheadM { return .quiet(reason: "jam beyond lookahead") }
        if currentMph < config.minCurrentSpeedMph { return .quiet(reason: "driving too slowly for advice") }

        guard let secondsUntilClear else {
            return .trafficAhead(distanceM: distanceToJamM, reason: "clear time unknown")
        }
        if secondsUntilClear <= 0 { return .quiet(reason: "jam expected to have cleared") }

        let arrivalS = distanceToJamM / max(currentSpeedMps, 0.1)
        if arrivalS >= secondsUntilClear {
            return .quiet(reason: "you reach it after it clears at this speed")
        }

        let rawMph = Units.mpsToMph(distanceToJamM / secondsUntilClear)
        let upper = min(speedLimitMph, currentMph)
        var lower = speedLimitMph - config.floorBelowLimitMph
        if let flowSpeedMph { lower = max(lower, flowSpeedMph) }
        if lower > upper {
            return .trafficAhead(distanceM: distanceToJamM, reason: "already at or below the lowest allowed speed")
        }

        let target = max(lower, min(upper, rawMph))
        var rounded = Int((target + 0.5).rounded(.down)) // half rounds up, same as the other ports
        if Double(rounded) > upper { rounded = Int(upper.rounded(.down)) }
        if Double(rounded) < lower { rounded = Int(lower.rounded(.up)) }
        if Double(rounded) > upper {
            return .trafficAhead(distanceM: distanceToJamM, reason: "no whole-mph target fits the rules")
        }
        if currentMph - Double(rounded) < config.minChangeMph {
            return .quiet(reason: "change too small to be worth it")
        }
        return .easeOff(targetMph: rounded, distanceM: distanceToJamM)
    }
}
