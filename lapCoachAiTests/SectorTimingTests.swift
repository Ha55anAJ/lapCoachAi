// SectorTimingTests.swift
// LapCoachAI - Per-lap sector splits from gate crossings + within-session ideal lap.

import Testing
import Foundation
@testable import lapCoachAi

// MARK: - Synthetic-stream helpers (local ENU frame → lat/lon), mirroring LapTimingEngineTests.

private let kOriginLat = 25.0500
private let kOriginLon = 55.2416
private let kEarthRadius = 6_371_000.0

/// East/north metres about the origin → (lat, lon). Motion here is purely north (e = 0),
/// so every fix re-projects to its north coordinate exactly about any north-line gate midpoint.
private func enuCoord(e: Double, n: Double) -> (lat: Double, lon: Double) {
    let lat = kOriginLat + (n / kEarthRadius) * 180 / .pi
    let lon = kOriginLon + (e / (kEarthRadius * cos(kOriginLat * .pi / 180))) * 180 / .pi
    return (lat, lon)
}

private func fix(t: Double, e: Double, n: Double, speed: Double = 10) -> GPSSample {
    let c = enuCoord(e: e, n: n)
    return GPSSample(
        t: t,
        latitude: c.lat,
        longitude: c.lon,
        altitude: 0,
        speed: speed,
        speedAccuracy: 1,
        course: 0,
        courseAccuracy: 1,
        horizontalAccuracy: 5,
        verticalAccuracy: 5
    )
}

/// A 20 m-wide gate (e: −10…10) at north `n`, forward direction = due north (bearing 0).
private func northGate(atNorth n: Double) -> GateLine {
    let a = enuCoord(e: -10, n: n)
    let b = enuCoord(e:  10, n: n)
    return GateLine(aLat: a.lat, aLon: a.lon, bLat: b.lat, bLon: b.lon, expectedBearing: 0)
}

@Suite struct SectorTimingEngineTests {

    // A clean monotonic northbound lap: crossings land at known half-second times.
    // s1 @ n=105 → t=10.5, s2 @ n=205 → t=20.5. lapStart=0, lapEnd=30.
    @Test func cleanLapYieldsKnownSectorTimes() throws {
        let s1 = northGate(atNorth: 105)
        let s2 = northGate(atNorth: 205)
        var lap: [GPSSample] = []
        for i in 0...30 { lap.append(fix(t: Double(i), e: 0, n: 10 * Double(i))) }   // n: 0 → 300

        let times = SectorTimingEngine.sectorTimes(lap: lap, lapStart: 0, lapEnd: 30, s1: s1, s2: s2)

        let a1 = try #require(times.s1)
        let a2 = try #require(times.s2)
        let a3 = try #require(times.s3)
        #expect(abs(a1 - 10.5) < 0.01)   // t(s1)=10.5 − lapStart 0
        #expect(abs(a2 - 10.0) < 0.01)   // t(s2)=20.5 − t(s1)=10.5
        #expect(abs(a3 -  9.5) < 0.01)   // lapEnd 30 − t(s2)=20.5
    }

    // Directional check rejects a return/reverse pass. Within the slice the car first runs
    // SOUTH through both gate lines (reverse — s2 @ t=9.5, s1 @ t=14.5), then NORTH through
    // them (forward — s1 @ t=25.5, s2 @ t=30.5). Sector times must come from the FORWARD
    // crossings only. (A non-directional "first geometric crossing" would instead pick the
    // earlier reverse passes and produce s1=14.5, s2=−5.0 — provably rejected here.)
    @Test func reverseReturnPassIsRejected() throws {
        let s1 = northGate(atNorth: 55)
        let s2 = northGate(atNorth: 105)
        var lap: [GPSSample] = []
        for i in 0...20  { lap.append(fix(t: Double(i), e: 0, n: 200 - 10 * Double(i))) }  // t 0–20: south 200→0
        for i in 21...40 { lap.append(fix(t: Double(i), e: 0, n: 10 * Double(i) - 200)) }  // t 21–40: north 10→200

        let times = SectorTimingEngine.sectorTimes(lap: lap, lapStart: 0, lapEnd: 40, s1: s1, s2: s2)

        let a1 = try #require(times.s1)
        let a2 = try #require(times.s2)
        let a3 = try #require(times.s3)
        #expect(abs(a1 - 25.5) < 0.01)   // forward s1 @25.5 − lapStart 0  (reverse s1 @14.5 rejected)
        #expect(abs(a2 -  5.0) < 0.01)   // forward s2 @30.5 − forward s1 @25.5  (reverse s2 @9.5 rejected)
        #expect(abs(a3 -  9.5) < 0.01)   // lapEnd 40 − forward s2 @30.5
    }

    // A gate never crossed forward yields nil for the sectors that depend on it.
    // s1 @ n=55 crossed at t=5.5; s2 @ n=305 is beyond the lap's reach (peaks at n=250).
    @Test func uncrossedGateYieldsNilSectors() throws {
        let s1 = northGate(atNorth: 55)
        let s2 = northGate(atNorth: 305)
        var lap: [GPSSample] = []
        for i in 0...25 { lap.append(fix(t: Double(i), e: 0, n: 10 * Double(i))) }   // n: 0 → 250

        let times = SectorTimingEngine.sectorTimes(lap: lap, lapStart: 0, lapEnd: 25, s1: s1, s2: s2)

        let a1 = try #require(times.s1)
        #expect(abs(a1 - 5.5) < 0.01)   // s1 crossed forward at t=5.5
        #expect(times.s2 == nil)        // s2 never crossed forward
        #expect(times.s3 == nil)        // s3 depends on s2
    }
}

@Suite struct IdealLapCalculatorTests {

    // Best-of-each-sector composite, tracking the source lap for every best sector.
    @Test func idealLapIsMinPerSectorSumWithSourceLaps() {
        let perLap: [(lap: Int, times: LapSectorTimes)] = [
            (1, LapSectorTimes(s1: 30, s2: 25, s3: 28)),
            (2, LapSectorTimes(s1: 29, s2: 26, s3: 27)),
            (3, LapSectorTimes(s1: 31, s2: 24, s3: 26))
        ]
        let ideal = IdealLapCalculator.compute(perLap)
        #expect(ideal == IdealLap(s1: 29, s2: 24, s3: 26, total: 79,
                                  s1Lap: 2, s2Lap: 3, s3Lap: 3))
    }

    // Missing (nil) sector times in some laps are skipped; a sector still filled elsewhere resolves.
    @Test func idealLapSkipsNilSectorsPerLap() {
        let perLap: [(lap: Int, times: LapSectorTimes)] = [
            (1, LapSectorTimes(s1: 30, s2: 25, s3: nil)),
            (2, LapSectorTimes(s1: nil, s2: 26, s3: 27))
        ]
        let ideal = IdealLapCalculator.compute(perLap)
        #expect(ideal == IdealLap(s1: 30, s2: 25, s3: 27, total: 82,
                                  s1Lap: 1, s2Lap: 1, s3Lap: 2))
    }

    // If any sector has no valid time across all laps, the ideal lap is undefined.
    @Test func idealLapIsNilWhenASectorIsNeverTimed() {
        let perLap: [(lap: Int, times: LapSectorTimes)] = [
            (1, LapSectorTimes(s1: 30, s2: nil, s3: 28)),
            (2, LapSectorTimes(s1: 29, s2: nil, s3: 27))
        ]
        #expect(IdealLapCalculator.compute(perLap) == nil)
    }

    // No laps at all → nil.
    @Test func idealLapIsNilForEmptyInput() {
        #expect(IdealLapCalculator.compute([]) == nil)
    }
}
