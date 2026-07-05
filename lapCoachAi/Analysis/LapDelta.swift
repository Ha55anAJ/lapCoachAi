// LapDelta.swift
// LapCoachAI (SP3a) — lap-vs-lap time delta. The continuous Δt(s) is the VBOX/MoTeC
// time-vs-reference-distance APPROXIMATION (shape only); the authoritative per-sector delta
// is the measured SectorTimingEngine difference (sectors tile → they sum to the lap time).
// Per-corner delta is a corner-span decomposition, not a lap-total tiling. Spec §4.1/§5.3.

import Foundation

struct LapDelta: Equatable {
    var grid: [Double]
    var dt: [Double]
    var crossTrack: [Double]
    var sectorDeltas: [Double?]
    var sectorResiduals: [Double?]
}

enum LapDeltaCalculator {

    static func compute(analyzed: [AlongTrack.ProjectedFix], reference: [AlongTrack.ProjectedFix],
                        analyzedSectors: LapSectorTimes, referenceSectors: LapSectorTimes,
                        gateStations: [Double], ds: Double = 1, epsilon: Double = 0.5) -> LapDelta {
        // Common station range = overlap of the two projected laps.
        let sMax = min(analyzed.last?.s ?? 0, reference.last?.s ?? 0)
        let sMin = max(analyzed.first?.s ?? 0, reference.first?.s ?? 0)
        guard sMax > sMin else {
            return LapDelta(grid: [], dt: [], crossTrack: [],
                            sectorDeltas: sectorDeltas(analyzedSectors, referenceSectors),
                            sectorResiduals: [])
        }

        var grid: [Double] = []
        var s = sMin
        while s <= sMax { grid.append(s); s += ds }

        // Integrand f(s) = 1/v_analyzed − 1/v_ref, holding its last valid value at v ≤ ε so the
        // integral stays additive across a near-stopped sample (§5.3). Precompute in one pass.
        var f = [Double](repeating: 0, count: grid.count)
        var crossTrack = [Double](repeating: 0, count: grid.count)
        var lastValid = 0.0
        for i in grid.indices {
            let vA = speed(at: grid[i], in: analyzed)
            let vR = speed(at: grid[i], in: reference)
            f[i] = (vA > epsilon && vR > epsilon) ? (1 / vA - 1 / vR) : lastValid
            lastValid = f[i]
            crossTrack[i] = max(abs(crossTrackAt(grid[i], analyzed)), abs(crossTrackAt(grid[i], reference)))
        }
        // Trapezoidal cumulative integral, anchored Δt = 0 at grid[0].
        var dt = [Double](repeating: 0, count: grid.count)
        for i in 1..<grid.count { dt[i] = dt[i - 1] + (f[i - 1] + f[i]) / 2 * ds }

        let secDeltas = sectorDeltas(analyzedSectors, referenceSectors)
        var residuals: [Double?] = []
        var cumulativeMeasured = 0.0
        for (k, gs) in gateStations.enumerated() {
            let continuous = interpolate(dt, over: grid, at: gs)
            if k < secDeltas.count, let sd = secDeltas[k] {
                cumulativeMeasured += sd
                residuals.append(continuous - cumulativeMeasured)
            } else {
                residuals.append(nil)
            }
        }

        return LapDelta(grid: grid, dt: dt, crossTrack: crossTrack,
                        sectorDeltas: secDeltas, sectorResiduals: residuals)
    }

    /// Per-corner delta = Δt(exitS) − Δt(entryS). A decomposition of each corner span ONLY —
    /// corners do not tile the lap, so these do not sum to the lap-time difference (spec §5.3).
    static func perCornerDeltas(_ corners: [Corner], delta: LapDelta) -> [Double] {
        corners.map { c in
            interpolate(delta.dt, over: delta.grid, at: c.exitS) - interpolate(delta.dt, over: delta.grid, at: c.entryS)
        }
    }

    // MARK: - Helpers

    private static func sectorDeltas(_ a: LapSectorTimes, _ r: LapSectorTimes) -> [Double?] {
        [zipDelta(a.s1, r.s1), zipDelta(a.s2, r.s2), zipDelta(a.s3, r.s3)]
    }
    private static func zipDelta(_ a: Double?, _ r: Double?) -> Double? {
        guard let a, let r else { return nil }
        return a - r
    }

    /// Linear-interpolated Doppler speed at station `s` (clamped to the series ends).
    private static func speed(at s: Double, in fixes: [AlongTrack.ProjectedFix]) -> Double {
        interpolateField(s, fixes) { $0.speed }
    }
    private static func crossTrackAt(_ s: Double, _ fixes: [AlongTrack.ProjectedFix]) -> Double {
        interpolateField(s, fixes) { $0.crossTrack }
    }
    private static func interpolateField(_ s: Double, _ fixes: [AlongTrack.ProjectedFix],
                                         _ field: (AlongTrack.ProjectedFix) -> Double) -> Double {
        guard let first = fixes.first, let last = fixes.last else { return 0 }
        if s <= first.s { return field(first) }
        if s >= last.s { return field(last) }
        for i in 1..<fixes.count where fixes[i].s >= s {
            let a = fixes[i - 1], b = fixes[i]
            let span = b.s - a.s
            let f = span > 0 ? (s - a.s) / span : 0
            return field(a) + (field(b) - field(a)) * f
        }
        return field(last)
    }

    /// Linear interpolation of a value series sampled on `grid` at station `s`.
    private static func interpolate(_ values: [Double], over grid: [Double], at s: Double) -> Double {
        guard let first = grid.first, let last = grid.last, !values.isEmpty else { return 0 }
        if s <= first { return values.first! }
        if s >= last { return values.last! }
        for i in 1..<grid.count where grid[i] >= s {
            let f = (s - grid[i - 1]) / (grid[i] - grid[i - 1])
            return values[i - 1] + (values[i] - values[i - 1]) * f
        }
        return values.last!
    }
}
