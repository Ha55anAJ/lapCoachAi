// LapTimingEngine.swift
// LapCoachAI - Pure line-crossing lap detection (Foundation only).
// One value type over (fix stream, gate): unit-tested against synthetic streams and
// re-run by SessionRecoveryService over a stored blob to rebuild laps after a crash.

import Foundation

// MARK: - Gate & crossing value types

struct GateLine: Equatable {
    var aLat: Double
    var aLon: Double
    var bLat: Double
    var bLon: Double
    var expectedBearing: Double   // degrees, 0..<360
}

struct LapCrossing: Equatable {
    var sessionTime: SessionTime
    var lapNumber: Int            // 0 == out-lap boundary → lap 1 start
    var isOutLap: Bool
}

// MARK: - Lap timing engine

struct LapTimingEngine {

    // Configuration
    private let gate: GateLine
    private let minLapTime: TimeInterval
    private let minLapDistance: Double
    private let accuracyThreshold: Double
    private let degradedAfter: TimeInterval
    private let degradedThreshold: Double

    // Acceptance constants (§6.1)
    private let minCrossingSpeed: Double = 3.0    // m/s
    private let maxBearingDelta: Double = 60.0    // degrees

    // Projected gate (ENU metres about the gate midpoint)
    private let midLat: Double
    private let midLon: Double
    private let cosMidLat: Double
    private let gateA: Vec2
    private let gateB: Vec2

    // Mutable state
    private var prevFix: GPSSample?
    private var firstFixT: SessionTime?
    private var lastCrossingT: SessionTime?
    private var distanceSinceCrossing: Double = 0
    private var crossingCount: Int = 0
    private var degradedEngaged: Bool = false

    // Read-only state
    var isArmed: Bool { crossingCount == 0 }
    var currentLapNumber: Int { crossingCount }
    var isDegraded: Bool { degradedEngaged }

    init(gate: GateLine,
         minLapTime: TimeInterval = 10,
         minLapDistance: Double = 100,
         accuracyThreshold: Double = 15,
         degradedAfter: TimeInterval = 180,
         degradedThreshold: Double = 20) {
        self.gate = gate
        self.minLapTime = minLapTime
        self.minLapDistance = minLapDistance
        self.accuracyThreshold = accuracyThreshold
        self.degradedAfter = degradedAfter
        self.degradedThreshold = degradedThreshold

        let mLat = (gate.aLat + gate.bLat) / 2
        let mLon = (gate.aLon + gate.bLon) / 2
        self.midLat = mLat
        self.midLon = mLon
        let cLat = cos(mLat * .pi / 180)
        self.cosMidLat = cLat
        self.gateA = LapTimingEngine.project(lat: gate.aLat, lon: gate.aLon,
                                             midLat: mLat, midLon: mLon, cosMidLat: cLat)
        self.gateB = LapTimingEngine.project(lat: gate.bLat, lon: gate.bLon,
                                             midLat: mLat, midLon: mLon, cosMidLat: cLat)
    }

    /// Feed each structurally-valid fix in time order. Returns a crossing when one is accepted.
    mutating func ingest(_ fix: GPSSample) -> LapCrossing? {
        if firstFixT == nil { firstFixT = fix.t }

        // Degraded latch (§6.1): once degradedAfter seconds pass with no crossing since the
        // reference (last crossing, or the first fix), widen the accuracy gate and stay widened.
        let reference = lastCrossingT ?? firstFixT ?? fix.t
        if !degradedEngaged, fix.t - reference >= degradedAfter {
            degradedEngaged = true
        }
        let threshold = degradedEngaged ? degradedThreshold : accuracyThreshold

        guard let prev = prevFix else {
            prevFix = fix
            return nil
        }
        let dt = fix.t - prev.t
        guard dt > 0 else { return nil }   // out-of-order / duplicate timestamp: ignore, keep prev

        let p1 = project(lat: prev.latitude, lon: prev.longitude)
        let p2 = project(lat: fix.latitude, lon: fix.longitude)
        let segDx = p2.x - p1.x
        let segDy = p2.y - p1.y
        let segLen = (segDx * segDx + segDy * segDy).squareRoot()

        defer { prevFix = fix }

        guard let s = intersectionParameter(p1: p1, p2: p2) else {
            distanceSinceCrossing += segLen
            return nil
        }

        // Acceptance gates (§6.1): accuracy (possibly widened), speed, direction, debounce.
        let accOK = prev.horizontalAccuracy > 0 && prev.horizontalAccuracy <= threshold
            && fix.horizontalAccuracy > 0 && fix.horizontalAccuracy <= threshold
        let speedOK = (segLen / dt) > minCrossingSpeed
        let moveBearing = bearing(east: segDx, north: segDy)
        let dirOK = angularDifference(moveBearing, gate.expectedBearing) <= maxBearingDelta

        let tCross = crossingTime(t1: prev.t, t2: fix.t, s: s, v1: prev.speed, v2: fix.speed)

        let distToCrossing = distanceSinceCrossing + s * segLen
        let debounceOK: Bool
        if let last = lastCrossingT {
            debounceOK = (tCross - last) >= minLapTime && distToCrossing >= minLapDistance
        } else {
            debounceOK = true   // the out-lap boundary is never debounced
        }

        guard accOK, speedOK, dirOK, debounceOK else {
            distanceSinceCrossing += segLen
            return nil
        }

        let closingLap = crossingCount             // 0 closes the out-lap, then 1..N close laps
        let isOut = crossingCount == 0
        crossingCount += 1
        lastCrossingT = tCross
        distanceSinceCrossing = (1 - s) * segLen   // carry the post-crossing remainder
        return LapCrossing(sessionTime: tCross, lapNumber: closingLap, isOutLap: isOut)
    }

    // MARK: - Geometry

    private struct Vec2 { var x: Double; var y: Double }   // x = east metres, y = north metres
    private static let earthRadius = 6_371_000.0

    private static func project(lat: Double, lon: Double,
                                midLat: Double, midLon: Double, cosMidLat: Double) -> Vec2 {
        let dLat = (lat - midLat) * .pi / 180
        let dLon = (lon - midLon) * .pi / 180
        return Vec2(x: dLon * cosMidLat * earthRadius, y: dLat * earthRadius)
    }

    private func project(lat: Double, lon: Double) -> Vec2 {
        LapTimingEngine.project(lat: lat, lon: lon, midLat: midLat, midLon: midLon, cosMidLat: cosMidLat)
    }

    /// Parameter s ∈ [0,1] along P1→P2 where it crosses gate segment A–B, or nil if no crossing.
    private func intersectionParameter(p1: Vec2, p2: Vec2) -> Double? {
        let r = Vec2(x: p2.x - p1.x, y: p2.y - p1.y)          // fix segment direction
        let sv = Vec2(x: gateB.x - gateA.x, y: gateB.y - gateA.y)  // gate segment direction
        let denom = r.x * sv.y - r.y * sv.x
        guard abs(denom) > 1e-9 else { return nil }           // parallel / zero-length
        let qpx = gateA.x - p1.x
        let qpy = gateA.y - p1.y
        let s = (qpx * sv.y - qpy * sv.x) / denom             // along the fix segment
        let u = (qpx * r.y - qpy * r.x) / denom               // along the gate segment
        guard s >= 0, s <= 1, u >= 0, u <= 1 else { return nil }
        return s
    }

    /// Compass bearing (0° = north, clockwise) of an east/north movement vector.
    private func bearing(east: Double, north: Double) -> Double {
        var deg = atan2(east, north) * 180 / .pi
        if deg < 0 { deg += 360 }
        return deg
    }

    /// Smallest absolute angular difference between two bearings, in [0, 180].
    private func angularDifference(_ a: Double, _ b: Double) -> Double {
        var d = abs(a - b).truncatingRemainder(dividingBy: 360)
        if d > 180 { d = 360 - d }
        return d
    }

    /// Crossing time: linear in the intersection parameter, refined with a constant-acceleration
    /// model from v1,v2 when both speeds are valid. Falls back to linear otherwise.
    private func crossingTime(t1: SessionTime, t2: SessionTime, s: Double, v1: Double, v2: Double) -> SessionTime {
        let dt = t2 - t1
        if v1 >= 0, v2 >= 0, dt > 0 {
            let a = (v2 - v1) / dt
            if abs(a) > 1e-6 {
                let dNorm = v1 * dt + 0.5 * a * dt * dt     // constant-accel arc length (normaliser)
                let disc = v1 * v1 + 2 * a * s * dNorm      // = v(at s)² ≥ 0 when v2 ≥ 0
                if disc >= 0 {
                    let tau = (-v1 + disc.squareRoot()) / a
                    if tau >= 0, tau <= dt {
                        return t1 + tau
                    }
                }
            }
        }
        return t1 + s * dt
    }
}
