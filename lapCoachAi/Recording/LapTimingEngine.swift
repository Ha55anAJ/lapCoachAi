// LapTimingEngine.swift
// LapCoachAI - Pure line-crossing lap detection (Foundation only).
// One value type over (fix stream, gate): unit-tested against synthetic streams and
// re-run by SessionRecoveryService over a stored blob to rebuild laps after a crash.
// Geometry (projection / directional intersection / crossing-time interpolation) lives in
// the shared, non-isolated GateGeometry (SP2 §5.7); this type owns the stateful acceptance policy.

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
    private let gateA: GateGeometry.Vec2
    private let gateB: GateGeometry.Vec2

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
        self.gateA = GateGeometry.project(lat: gate.aLat, lon: gate.aLon,
                                          midLat: mLat, midLon: mLon, cosMidLat: cLat)
        self.gateB = GateGeometry.project(lat: gate.bLat, lon: gate.bLon,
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

        let p1 = GateGeometry.project(lat: prev.latitude, lon: prev.longitude,
                                      midLat: midLat, midLon: midLon, cosMidLat: cosMidLat)
        let p2 = GateGeometry.project(lat: fix.latitude, lon: fix.longitude,
                                      midLat: midLat, midLon: midLon, cosMidLat: cosMidLat)
        let segDx = p2.x - p1.x
        let segDy = p2.y - p1.y
        let segLen = (segDx * segDx + segDy * segDy).squareRoot()

        defer { prevFix = fix }

        guard let s = GateGeometry.intersectionParameter(p1: p1, p2: p2, gateA: gateA, gateB: gateB) else {
            distanceSinceCrossing += segLen
            return nil
        }

        // Acceptance gates (§6.1): accuracy (possibly widened), speed, direction, debounce.
        let accOK = prev.horizontalAccuracy > 0 && prev.horizontalAccuracy <= threshold
            && fix.horizontalAccuracy > 0 && fix.horizontalAccuracy <= threshold
        let speedOK = (segLen / dt) > minCrossingSpeed
        let moveBearing = GateGeometry.bearing(east: segDx, north: segDy)
        let dirOK = GateGeometry.angularDifference(moveBearing, gate.expectedBearing) <= maxBearingDelta

        let tCross = GateGeometry.crossingTime(t1: prev.t, t2: fix.t, s: s, v1: prev.speed, v2: fix.speed)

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
}
