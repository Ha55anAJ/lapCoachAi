// CornerOwnBest.swift
// LapCoachAI (SP3a) — your-own-best per corner: the best min-speed and fastest through-corner
// time across the session's analyzable laps. SP3a's only "should-have" reference (spec §5.4).

import Foundation

struct CornerBest: Equatable {
    var cornerIndex: Int
    var bestMinSpeed: Double
    var bestMinSpeedLap: Int
    var fastestTime: Double?
    var fastestTimeLap: Int?
}

enum CornerOwnBest {

    static func compute(corners: [Corner], projectedByLap: [Int: [AlongTrack.ProjectedFix]]) -> [CornerBest] {
        corners.map { corner in
            var bestMinSpeed = -Double.greatestFiniteMagnitude
            var bestMinSpeedLap = -1
            var fastestTime: Double?
            var fastestTimeLap: Int?

            for (lapNumber, fixes) in projectedByLap {
                let inSpan = fixes.filter { $0.s >= corner.entryS && $0.s <= corner.exitS && $0.speed >= 0 }
                if let minV = inSpan.map({ $0.speed }).min(), minV > bestMinSpeed {
                    bestMinSpeed = minV; bestMinSpeedLap = lapNumber
                }
                if let tEntry = time(at: corner.entryS, in: fixes),
                   let tExit = time(at: corner.exitS, in: fixes), tExit > tEntry {
                    let elapsed = tExit - tEntry
                    if fastestTime == nil || elapsed < fastestTime! {
                        fastestTime = elapsed; fastestTimeLap = lapNumber
                    }
                }
            }

            return CornerBest(cornerIndex: corner.index,
                              bestMinSpeed: bestMinSpeedLap >= 0 ? bestMinSpeed : 0,
                              bestMinSpeedLap: bestMinSpeedLap,
                              fastestTime: fastestTime, fastestTimeLap: fastestTimeLap)
        }
    }

    /// Interpolated session time at station `s`, or nil when `s` is outside the lap's span.
    private static func time(at s: Double, in fixes: [AlongTrack.ProjectedFix]) -> SessionTime? {
        guard let first = fixes.first, let last = fixes.last, s >= first.s, s <= last.s else { return nil }
        for i in 1..<fixes.count where fixes[i].s >= s {
            let a = fixes[i - 1], b = fixes[i]
            let span = b.s - a.s
            let f = span > 0 ? (s - a.s) / span : 0
            return a.t + (b.t - a.t) * f
        }
        return last.t
    }
}
