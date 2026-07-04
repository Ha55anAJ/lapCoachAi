// GateGeometry.swift
// LapCoachAI - Pure, non-isolated crossing geometry shared by the crossing engine and the
// sector engine. Extracted from LapTimingEngine (projection + directional intersection +
// constant-accel crossing time) and TrackStore (perpendicular gate endpoints) per SP2 §5.7.
// One earth radius (6_371_000, mean-Earth) unifies gate placement and crossing detection (§4.6).

import Foundation

enum GateGeometry {

    /// Local tangent-plane offset in metres. x = east, y = north.
    struct Vec2: Equatable { var x: Double; var y: Double }

    /// Mean-Earth radius used by every projection in the app's crossing geometry.
    static let earthRadius = 6_371_000.0

    // MARK: - Relocated low-level helpers (used by LapTimingEngine and by the public API below)

    /// Equirectangular projection of a lat/lon onto the plane tangent at (midLat, midLon).
    static func project(lat: Double, lon: Double,
                        midLat: Double, midLon: Double, cosMidLat: Double) -> Vec2 {
        let dLat = (lat - midLat) * .pi / 180
        let dLon = (lon - midLon) * .pi / 180
        return Vec2(x: dLon * cosMidLat * earthRadius, y: dLat * earthRadius)
    }

    /// Parameter s ∈ [0,1] along P1→P2 where it crosses gate segment A–B (all projected), or nil.
    static func intersectionParameter(p1: Vec2, p2: Vec2, gateA: Vec2, gateB: Vec2) -> Double? {
        let r = Vec2(x: p2.x - p1.x, y: p2.y - p1.y)            // fix segment direction
        let sv = Vec2(x: gateB.x - gateA.x, y: gateB.y - gateA.y)  // gate segment direction
        let denom = r.x * sv.y - r.y * sv.x
        guard abs(denom) > 1e-9 else { return nil }             // parallel / zero-length
        let qpx = gateA.x - p1.x
        let qpy = gateA.y - p1.y
        let s = (qpx * sv.y - qpy * sv.x) / denom               // along the fix segment
        let u = (qpx * r.y - qpy * r.x) / denom                 // along the gate segment
        guard s >= 0, s <= 1, u >= 0, u <= 1 else { return nil }
        return s
    }

    /// Compass bearing (0° = north, clockwise) of an east/north movement vector.
    static func bearing(east: Double, north: Double) -> Double {
        var deg = atan2(east, north) * 180 / .pi
        if deg < 0 { deg += 360 }
        return deg
    }

    /// Smallest absolute angular difference between two bearings, in [0, 180].
    static func angularDifference(_ a: Double, _ b: Double) -> Double {
        var d = abs(a - b).truncatingRemainder(dividingBy: 360)
        if d > 180 { d = 360 - d }
        return d
    }

    /// Crossing time: linear in the intersection parameter s, refined with a constant-acceleration
    /// model from v1,v2 when both speeds are valid; falls back to linear otherwise.
    static func crossingTime(t1: SessionTime, t2: SessionTime, s: Double, v1: Double, v2: Double) -> SessionTime {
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

    // MARK: - Public API (frozen SP2 contract)

    /// Endpoints of a `width`-metre line centred on `(centerLat, centerLon)` and perpendicular to
    /// `courseDegrees`. A lies at bearing `course + 90°`, B at `course − 90°`, each `width/2` metres
    /// from the centre, using the local equirectangular projection (east = R·cosφ·Δλ, north = R·Δφ).
    static func gateEndpoints(centerLat: Double, centerLon: Double,
                              courseDegrees: Double, width: Double)
        -> (aLat: Double, aLon: Double, bLat: Double, bLon: Double) {
        let halfWidth = width / 2.0
        let cosLat = cos(centerLat * .pi / 180.0)

        func destination(bearingDegrees: Double) -> (lat: Double, lon: Double) {
            let bearingRad = bearingDegrees * .pi / 180.0
            let dEast = halfWidth * sin(bearingRad)
            let dNorth = halfWidth * cos(bearingRad)
            let dLat = (dNorth / earthRadius) * 180.0 / .pi
            let dLon = (dEast / (earthRadius * cosLat)) * 180.0 / .pi
            return (centerLat + dLat, centerLon + dLon)
        }

        let a = destination(bearingDegrees: courseDegrees + 90.0)
        let b = destination(bearingDegrees: courseDegrees - 90.0)
        return (a.lat, a.lon, b.lat, b.lon)
    }

    /// Equirectangular ground distance in metres between two lat/lon points (about their midpoint).
    static func distanceMeters(latA: Double, lonA: Double, latB: Double, lonB: Double) -> Double {
        let midLat = (latA + latB) / 2
        let cosMidLat = cos(midLat * .pi / 180)
        let north = (latB - latA) * .pi / 180 * earthRadius
        let east = (lonB - lonA) * .pi / 180 * cosMidLat * earthRadius
        return (east * east + north * north).squareRoot()
    }

    /// The interpolated session time at which `fix1 → fix2` crosses `gate` in its forward direction,
    /// or nil if the segment does not cross the gate or the movement bearing is outside
    /// `bearingTolerance` of `gate.expectedBearing`. Projects both fixes and the gate about the gate
    /// midpoint, intersects, checks direction, then interpolates via `crossingTime`.
    static func forwardCrossingTime(gate: GateLine, fix1: GPSSample, fix2: GPSSample,
                                    bearingTolerance: Double = 60) -> SessionTime? {
        let midLat = (gate.aLat + gate.bLat) / 2
        let midLon = (gate.aLon + gate.bLon) / 2
        let cosMidLat = cos(midLat * .pi / 180)
        let gateA = project(lat: gate.aLat, lon: gate.aLon, midLat: midLat, midLon: midLon, cosMidLat: cosMidLat)
        let gateB = project(lat: gate.bLat, lon: gate.bLon, midLat: midLat, midLon: midLon, cosMidLat: cosMidLat)
        let p1 = project(lat: fix1.latitude, lon: fix1.longitude, midLat: midLat, midLon: midLon, cosMidLat: cosMidLat)
        let p2 = project(lat: fix2.latitude, lon: fix2.longitude, midLat: midLat, midLon: midLon, cosMidLat: cosMidLat)
        guard let s = intersectionParameter(p1: p1, p2: p2, gateA: gateA, gateB: gateB) else { return nil }
        let moveBearing = bearing(east: p2.x - p1.x, north: p2.y - p1.y)
        guard angularDifference(moveBearing, gate.expectedBearing) <= bearingTolerance else { return nil }
        return crossingTime(t1: fix1.t, t2: fix2.t, s: s, v1: fix1.speed, v2: fix2.speed)
    }
}
