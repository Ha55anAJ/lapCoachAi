// ReferenceLapSelector.swift
// LapCoachAI - SP2: pick the fastest analyzable lap to derive a session's track geometry.

import Foundation

/// Chooses the *reference lap* for a session: the fastest lap clean enough to derive
/// sector geometry from. An **analyzable** lap must be complete, not an out-lap, carry
/// both crossing times, have at least `minFixes` GPS fixes, and cover at least
/// `minDistanceMeters` of along-track distance — the last guard rejects a stationary /
/// idling lap that has a long duration but ~0 distance. Returns `nil` when none qualifies.
enum ReferenceLapSelector {

    static func select(laps: [LapData],
                       gpsByLap: [Int: [GPSSample]],
                       minFixes: Int = 10,
                       minDistanceMeters: Double = 200) -> LapData? {
        laps
            .filter { lap in
                guard lap.isComplete,
                      !lap.isOutLap,
                      lap.startT != nil,
                      lap.endT != nil
                else { return false }
                let fixes = gpsByLap[lap.lapNumber] ?? []
                guard fixes.count >= minFixes else { return false }
                return alongTrackDistanceMeters(fixes) >= minDistanceMeters
            }
            .min { $0.lapTime < $1.lapTime }
    }

    /// Cumulative equirectangular distance along consecutive fixes (metres).
    private static func alongTrackDistanceMeters(_ fixes: [GPSSample]) -> Double {
        guard fixes.count >= 2 else { return 0 }
        var total = 0.0
        for i in 1..<fixes.count {
            total += GateGeometry.distanceMeters(latA: fixes[i - 1].latitude,
                                                 lonA: fixes[i - 1].longitude,
                                                 latB: fixes[i].latitude,
                                                 lonB: fixes[i].longitude)
        }
        return total
    }
}
