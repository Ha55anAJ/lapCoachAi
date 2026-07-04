//
//  ClockSync.swift
//  lapCoachAi
//
//  One monotonic session clock. Captures the wall/uptime anchor at session start
//  and maps every sensor's timestamps onto session-relative seconds. See design
//  spec §6.2. Pure value type — clock reads are injected so it is fully testable.
//

import Foundation

/// Immutable anchor that maps sensor timestamps onto a single monotonic session
/// clock where t = 0 is the moment recording started.
///
/// - `anchorWallEpoch` is `Date().timeIntervalSince1970` at t = 0 — the wall-time
///   anchor future video sync aligns against, stored in the header and on `LapSession`.
/// - `anchorUptime` is `ProcessInfo.systemUptime` at t = 0 — the monotonic anchor all
///   session times are derived from.
///
/// Session time is always `uptime − anchorUptime`, so it is immune to wall-clock
/// (NTP / user) steps. GPS fixes carry a wall-clock `location.timestamp`; they are
/// corrected for delivery latency via `fixAge` but stay grounded on the uptime axis.
struct ClockSync: Equatable {
    let anchorWallEpoch: Double
    let anchorUptime: Double

    init(anchorWallEpoch: Double, anchorUptime: Double) {
        self.anchorWallEpoch = anchorWallEpoch
        self.anchorUptime = anchorUptime
    }

    /// Captures the anchor pair at session start. Inject `now` in tests; in production
    /// pass `{ (Date().timeIntervalSince1970, ProcessInfo.processInfo.systemUptime) }`.
    static func start(now: () -> (wall: Double, uptime: Double)) -> ClockSync {
        let anchor = now()
        return ClockSync(anchorWallEpoch: anchor.wall, anchorUptime: anchor.uptime)
    }

    /// `CMDeviceMotion.timestamp` is boot-relative (uptime domain), so the session
    /// time is a direct subtraction of the anchor.
    func sessionTimeForMotion(motionTimestamp: Double) -> SessionTime {
        motionTimestamp - anchorUptime
    }

    /// A GPS fix is stamped with `arrivalUptime` on delivery; `fixAge`
    /// (`Date().timeIntervalSince1970 − location.timestamp` measured at arrival) removes
    /// the delivery latency. The result rides the monotonic session clock and is robust
    /// to wall-clock steps: a step cancels inside `fixAge` and uptime never steps.
    func sessionTimeForGPS(arrivalUptime: Double, fixAge: Double) -> SessionTime {
        (arrivalUptime - anchorUptime) - fixAge
    }

    /// Snapshot of the current wall/uptime pair, written to the `.lct` blob every ~30 s
    /// so offline tooling can reconstruct the wall↔uptime relationship piecewise.
    func reanchor(now: () -> (wall: Double, uptime: Double)) -> ReanchorRecord {
        let sample = now()
        return ReanchorRecord(wallEpoch: sample.wall, uptime: sample.uptime)
    }
}

extension ClockSync {

    /// What happened on the session's time axis between two consecutive reanchor records.
    enum ReanchorInterval: Equatable {
        /// Wall and uptime advanced together at the nominal cadence — nothing to correct.
        case stable
        /// The wall clock (NTP / user) jumped while uptime stayed continuous. `seconds` is
        /// the signed step magnitude. Session time is uptime-derived, so recorded laps are
        /// unaffected; only the wall↔uptime mapping for video sync is re-fit past this point.
        case wallStep(seconds: Double)
        /// Both axes advanced together but the record cadence stalled far beyond nominal —
        /// the app was suspended / sensor delivery paused. `seconds` is the gap length on the
        /// monotonic uptime axis; downstream masks this window rather than re-fitting.
        case deliveryGap(seconds: Double)
    }

    /// Offline reconstruction step. Replaying the reanchor stream, each adjacent pair is
    /// classified so a wall-clock STEP (uptime continuous, wall diverges) is separated from a
    /// DELIVERY GAP (both axes jump together because records stalled). The distinction matters:
    /// a wall step leaves session time and lap times correct — they live on the uptime axis —
    /// and only re-fits the wall mapping; a delivery gap is missing data to be masked.
    ///
    /// - Parameters:
    ///   - earlier / later: consecutive reanchor records in write order.
    ///   - nominalInterval: the writer's reanchor cadence (~30 s).
    ///   - tolerance: max wall/uptime divergence still treated as stable (drift slack, seconds).
    static func classifyReanchorInterval(from earlier: ReanchorRecord,
                                         to later: ReanchorRecord,
                                         nominalInterval: Double = 30,
                                         tolerance: Double = 0.5) -> ReanchorInterval {
        let wallDelta = later.wallEpoch - earlier.wallEpoch
        let uptimeDelta = later.uptime - earlier.uptime
        let stepMagnitude = wallDelta - uptimeDelta
        // Divergence between the axes is a wall-clock step regardless of interval length.
        if abs(stepMagnitude) > tolerance {
            return .wallStep(seconds: stepMagnitude)
        }
        // Axes tracked, but the cadence stalled well beyond nominal → a delivery gap.
        if uptimeDelta > nominalInterval * 2 {
            return .deliveryGap(seconds: uptimeDelta)
        }
        return .stable
    }
}
