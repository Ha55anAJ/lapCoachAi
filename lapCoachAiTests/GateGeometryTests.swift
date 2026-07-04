// GateGeometryTests.swift
// LapCoachAI - Pure crossing-geometry helpers extracted from LapTimingEngine / TrackStore (SP2 §5.7).

import Testing
import Foundation
@testable import lapCoachAi

// MARK: - Synthetic ENU frame → lat/lon (same origin & radius as LapTimingEngineTests)

private let kOriginLat = 25.0500
private let kOriginLon = 55.2416
private let kEarthRadius = 6_371_000.0

private func enuCoord(e: Double, n: Double) -> (lat: Double, lon: Double) {
    let lat = kOriginLat + (n / kEarthRadius) * 180 / .pi
    let lon = kOriginLon + (e / (kEarthRadius * cos(kOriginLat * .pi / 180))) * 180 / .pi
    return (lat, lon)
}

private func fix(t: Double, e: Double, n: Double, speed: Double = 10, hAcc: Double = 5) -> GPSSample {
    let c = enuCoord(e: e, n: n)
    return GPSSample(
        t: t, latitude: c.lat, longitude: c.lon, altitude: 0,
        speed: speed, speedAccuracy: 1, course: 0, courseAccuracy: 1,
        horizontalAccuracy: hAcc, verticalAccuracy: 5)
}

/// Start/finish line 20 m wide, perpendicular to due-north travel (expectedBearing = 0°); midpoint on the origin.
private func startFinishGate() -> GateLine {
    let a = enuCoord(e: -10, n: 0)
    let b = enuCoord(e:  10, n: 0)
    return GateLine(aLat: a.lat, aLon: a.lon, bLat: b.lat, bLon: b.lon, expectedBearing: 0)
}

@Suite struct GateGeometryTests {

    // Northbound straddle → one crossing, time refined by the constant-accel model (not naive linear).
    @Test func forwardCrossingDetectsNorthboundStraddleWithAccelInterpolation() throws {
        let t = GateGeometry.forwardCrossingTime(
            gate: startFinishGate(),
            fix1: fix(t: 10, e: 0, n: -10, speed: 10),
            fix2: fix(t: 12, e: 0, n:  30, speed: 30))   // 2 s gap, accelerates 10 → 30 m/s
        let tc = try #require(t)
        // Line is 10 m into the 40 m segment → s = 0.25; a = 10 m/s²; τ = −1 + √3 ≈ 0.7320508.
        #expect(abs(tc - 10.7320508) < 0.01)
        #expect(abs(tc - 10.5) > 0.1)   // provably NOT the linear estimate (10 + 0.25·2 = 10.5)
    }

    // When speeds are invalid (< 0) the crossing time falls back to the linear estimate.
    @Test func forwardCrossingFallsBackToLinearWhenSpeedInvalid() throws {
        let t = GateGeometry.forwardCrossingTime(
            gate: startFinishGate(),
            fix1: fix(t: 10, e: 0, n: -10, speed: -1),
            fix2: fix(t: 12, e: 0, n:  30, speed: -1))
        let tc = try #require(t)
        #expect(abs(tc - 10.5) < 0.01)   // linear: 10 + 0.25·2
    }

    // Reverse-direction geometric crossing (bearing 180° vs expected 0°) is rejected.
    @Test func reverseDirectionCrossingReturnsNil() {
        let t = GateGeometry.forwardCrossingTime(
            gate: startFinishGate(),
            fix1: fix(t: 1, e: 0, n:  5, speed: 10),
            fix2: fix(t: 2, e: 0, n: -5, speed: 10))
        #expect(t == nil)
    }

    // A segment that never reaches the line yields no crossing.
    @Test func nonCrossingSegmentReturnsNil() {
        let t = GateGeometry.forwardCrossingTime(
            gate: startFinishGate(),
            fix1: fix(t: 1, e: 0, n: 10, speed: 10),
            fix2: fix(t: 2, e: 0, n: 30, speed: 10))   // both north of the line
        #expect(t == nil)
    }

    // Equirectangular distance matches the ENU offsets that built the coordinates.
    @Test func distanceMetersMatchesEnuOffsets() {
        let a     = enuCoord(e: 0,   n: 0)
        let north = enuCoord(e: 0,   n: 100)
        let east  = enuCoord(e: 150, n: 0)
        #expect(abs(GateGeometry.distanceMeters(latA: a.lat, lonA: a.lon, latB: north.lat, lonB: north.lon) - 100) < 0.5)
        #expect(abs(GateGeometry.distanceMeters(latA: a.lat, lonA: a.lon, latB: east.lat,  lonB: east.lon)  - 150) < 0.5)
        #expect(GateGeometry.distanceMeters(latA: a.lat, lonA: a.lon, latB: a.lat, lonB: a.lon) == 0)
    }

    // gateEndpoints: `width` apart, centred on the point, and perpendicular to the course.
    @Test func gateEndpointsAreWidthApartCentredAndPerpendicular() {
        let width = 20.0
        let cosLat = cos(kOriginLat * .pi / 180)

        // Course 0° (northbound) → an east/west line.
        let e0 = GateGeometry.gateEndpoints(centerLat: kOriginLat, centerLon: kOriginLon,
                                            courseDegrees: 0, width: width)
        #expect(abs(GateGeometry.distanceMeters(latA: e0.aLat, lonA: e0.aLon, latB: e0.bLat, lonB: e0.bLon) - width) < 0.1)
        #expect(abs((e0.aLat + e0.bLat) / 2 - kOriginLat) < 1e-9)
        #expect(abs((e0.aLon + e0.bLon) / 2 - kOriginLon) < 1e-9)
        let a0 = GateGeometry.project(lat: e0.aLat, lon: e0.aLon, midLat: kOriginLat, midLon: kOriginLon, cosMidLat: cosLat)
        let b0 = GateGeometry.project(lat: e0.bLat, lon: e0.bLon, midLat: kOriginLat, midLon: kOriginLon, cosMidLat: cosLat)
        let brg0 = GateGeometry.bearing(east: b0.x - a0.x, north: b0.y - a0.y)
        #expect(abs(GateGeometry.angularDifference(brg0, 0) - 90) < 0.5)

        // Course 90° (eastbound) → a north/south line, still perpendicular.
        let e90 = GateGeometry.gateEndpoints(centerLat: kOriginLat, centerLon: kOriginLon,
                                             courseDegrees: 90, width: width)
        let a90 = GateGeometry.project(lat: e90.aLat, lon: e90.aLon, midLat: kOriginLat, midLon: kOriginLon, cosMidLat: cosLat)
        let b90 = GateGeometry.project(lat: e90.bLat, lon: e90.bLon, midLat: kOriginLat, midLon: kOriginLon, cosMidLat: cosLat)
        let brg90 = GateGeometry.bearing(east: b90.x - a90.x, north: b90.y - a90.y)
        #expect(abs(GateGeometry.angularDifference(brg90, 90) - 90) < 0.5)
    }
}
