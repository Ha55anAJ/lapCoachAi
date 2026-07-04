// SectorGatingTests.swift
// LapCoachAI - Sector-gate auto-placement: equal-thirds along-track, perpendicular to heading, degeneracy guard.

import Testing
import Foundation
@testable import lapCoachAi

// MARK: - Synthetic loop helpers (local ENU frame ↔ lat/lon)

private let kOriginLat = 25.0500
private let kOriginLon = 55.2416
private let kEarthRadius = 6_371_000.0

private func enuCoord(e: Double, n: Double) -> (lat: Double, lon: Double) {
    let lat = kOriginLat + (n / kEarthRadius) * 180 / .pi
    let lon = kOriginLon + (e / (kEarthRadius * cos(kOriginLat * .pi / 180))) * 180 / .pi
    return (lat, lon)
}

/// Inverse of `enuCoord`: recover east/north metres about the origin from a coordinate.
private func enuOf(lat: Double, lon: Double) -> (e: Double, n: Double) {
    let n = (lat - kOriginLat) * .pi / 180 * kEarthRadius
    let e = (lon - kOriginLon) * .pi / 180 * kEarthRadius * cos(kOriginLat * .pi / 180)
    return (e, n)
}

private func fix(t: Double, e: Double, n: Double, speed: Double = 15) -> GPSSample {
    let c = enuCoord(e: e, n: n)
    return GPSSample(t: t, latitude: c.lat, longitude: c.lon, altitude: 0,
                     speed: speed, speedAccuracy: 1, course: 0, courseAccuracy: 1,
                     horizontalAccuracy: 5, verticalAccuracy: 5)
}

/// A 300 m square loop (perimeter ~1200 m), one fix every 50 m, closing back to the origin.
/// ⅓ (400 m) lands on the eastbound leg (bearing 90°); ⅔ (800 m) on the southbound leg (bearing 180°).
private func squareLoop() -> [GPSSample] {
    var samples: [GPSSample] = []
    var t = 0.0
    func leg(from: (e: Double, n: Double), to: (e: Double, n: Double)) {
        let steps = 6                       // 6 × 50 m = one 300 m leg; the endpoint is owned by the next leg
        for s in 0..<steps {
            let f = Double(s) / Double(steps)
            samples.append(fix(t: t,
                               e: from.e + (to.e - from.e) * f,
                               n: from.n + (to.n - from.n) * f))
            t += 1
        }
    }
    leg(from: (0, 0),     to: (0, 300))     // north
    leg(from: (0, 300),   to: (300, 300))   // east
    leg(from: (300, 300), to: (300, 0))     // south
    leg(from: (300, 0),   to: (0, 0))       // west
    samples.append(fix(t: t, e: 0, n: 0))   // close the loop
    return samples
}

/// Smallest unsigned angle between two compass bearings (degrees).
private func angularDiff(_ a: Double, _ b: Double) -> Double {
    var d = abs(a - b).truncatingRemainder(dividingBy: 360)
    if d > 180 { d = 360 - d }
    return d
}

@Suite struct SectorGatingTests {

    // (1) Two gates land at ⅓ / ⅔ along-track distance and are perpendicular to the local heading.
    @Test func placesTwoPerpendicularGatesAtThirds() throws {
        let gates = try #require(SectorGating.sectorGates(referenceLap: squareLoop()))

        // ── sector-1 boundary near (e=100, n=300), heading due-east (90°) ──
        let c1 = enuOf(lat: (gates.s1.aLat + gates.s1.bLat) / 2,
                       lon: (gates.s1.aLon + gates.s1.bLon) / 2)
        #expect(abs(c1.e - 100) < 10)
        #expect(abs(c1.n - 300) < 10)
        #expect(angularDiff(gates.s1.expectedBearing, 90) < 5)

        // ── sector-2 boundary near (e=300, n=100), heading due-south (180°) ──
        let c2 = enuOf(lat: (gates.s2.aLat + gates.s2.bLat) / 2,
                       lon: (gates.s2.aLon + gates.s2.bLon) / 2)
        #expect(abs(c2.e - 300) < 10)
        #expect(abs(c2.n - 100) < 10)
        #expect(angularDiff(gates.s2.expectedBearing, 180) < 5)

        // ── s1 line spans ~20 m and is perpendicular to travel (projection onto heading ≈ 0) ──
        let a = enuOf(lat: gates.s1.aLat, lon: gates.s1.aLon)
        let b = enuOf(lat: gates.s1.bLat, lon: gates.s1.bLon)
        let gateE = a.e - b.e
        let gateN = a.n - b.n
        let travelE = sin(gates.s1.expectedBearing * .pi / 180)
        let travelN = cos(gates.s1.expectedBearing * .pi / 180)
        #expect(abs(hypot(gateE, gateN) - 20) < 1.5)               // ~20 m wide
        #expect(abs(gateE * travelE + gateN * travelN) < 1.0)      // ⟂ to travel direction
    }

    // (2) A stationary lap (all fixes coincident, D ≈ 0) trips the degeneracy guard → nil.
    @Test func returnsNilForStationaryLap() {
        let stationary = (0..<20).map { fix(t: Double($0), e: 0, n: 0) }
        #expect(SectorGating.sectorGates(referenceLap: stationary) == nil)
    }

    // (3) A lap shorter than minDistanceMeters (100 m line < 200 m) → nil.
    @Test func returnsNilForTooShortLap() {
        let shortLine = (0...4).map { fix(t: Double($0), e: 0, n: Double($0) * 25) }  // 100 m total
        #expect(SectorGating.sectorGates(referenceLap: shortLine) == nil)
    }

    // (4) Fewer than two fixes → nil.
    @Test func returnsNilForFewerThanTwoFixes() {
        #expect(SectorGating.sectorGates(referenceLap: []) == nil)
        #expect(SectorGating.sectorGates(referenceLap: [fix(t: 0, e: 0, n: 0)]) == nil)
    }
}
