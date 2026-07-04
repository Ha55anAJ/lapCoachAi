// SectorTiming.swift
// LapCoachAI - Per-lap sector splits from gate crossings + within-session ideal lap.

import Foundation

/// Sector 1/2/3 durations for a single lap. A component is `nil` when the bounding
/// gate was not cleanly crossed in its forward direction (GPS dropout, missed gate).
struct LapSectorTimes: Equatable {
    var s1: Double?
    var s2: Double?
    var s3: Double?
}

/// Computes per-lap sector times from the two interior sector gates.
///
/// The lap is bounded by `lapStart`/`lapEnd` — the start/finish crossing times, i.e.
/// `LapData.startT` / `LapData.endT`. Using the first *forward* crossing of each gate
/// (`GateGeometry.forwardCrossingTime`, whose directional check rejects a return pass):
///   S1 = t(s1) − lapStart,  S2 = t(s2) − t(s1),  S3 = lapEnd − t(s2).
/// Any gate not cleanly crossed yields `nil` for the sectors that depend on it (§5.4).
enum SectorTimingEngine {
    static func sectorTimes(lap: [GPSSample],
                            lapStart: SessionTime,
                            lapEnd: SessionTime,
                            s1: GateLine,
                            s2: GateLine) -> LapSectorTimes {
        let t1 = firstForwardCrossing(lap: lap, gate: s1)
        let t2 = firstForwardCrossing(lap: lap, gate: s2)

        let sector1 = t1.map { $0 - lapStart }
        let sector2: Double? = (t1 != nil && t2 != nil) ? t2! - t1! : nil
        let sector3 = t2.map { lapEnd - $0 }

        return LapSectorTimes(s1: sector1, s2: sector2, s3: sector3)
    }

    /// The first consecutive fix pair that crosses `gate` in its forward direction.
    /// Reverse/return passes are rejected by `forwardCrossingTime`'s directional check.
    private static func firstForwardCrossing(lap: [GPSSample], gate: GateLine) -> SessionTime? {
        guard lap.count >= 2 else { return nil }
        for i in 0..<(lap.count - 1) {
            if let t = GateGeometry.forwardCrossingTime(gate: gate, fix1: lap[i], fix2: lap[i + 1]) {
                return t
            }
        }
        return nil
    }
}

/// The within-session theoretical best: the fastest sector 1, 2, and 3 seen across the
/// analyzable laps, summed. Records which lap contributed each best sector (§5.5).
struct IdealLap: Equatable {
    var s1: Double
    var s2: Double
    var s3: Double
    var total: Double
    var s1Lap: Int
    var s2Lap: Int
    var s3Lap: Int
}

enum IdealLapCalculator {
    /// Best (minimum) available S1/S2/S3 independently across laps, summed. Returns `nil`
    /// if any sector has no valid (non-nil) time in any lap (or the input is empty).
    static func compute(_ perLap: [(lap: Int, times: LapSectorTimes)]) -> IdealLap? {
        func best(_ sector: (LapSectorTimes) -> Double?) -> (value: Double, lap: Int)? {
            var winner: (value: Double, lap: Int)?
            for entry in perLap {
                guard let v = sector(entry.times) else { continue }
                if winner == nil || v < winner!.value {
                    winner = (v, entry.lap)
                }
            }
            return winner
        }

        guard let b1 = best({ $0.s1 }),
              let b2 = best({ $0.s2 }),
              let b3 = best({ $0.s3 }) else { return nil }

        return IdealLap(s1: b1.value, s2: b2.value, s3: b3.value,
                        total: b1.value + b2.value + b3.value,
                        s1Lap: b1.lap, s2Lap: b2.lap, s3Lap: b3.lap)
    }
}
