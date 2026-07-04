// ReferenceLapSelectorTests.swift
// LapCoachAI - SP2: reference-lap selection (fastest analyzable lap) tests.

import Testing
import Foundation
@testable import lapCoachAi

// MARK: - Synthetic fixes (local metres about the equator, cos(lat) = 1)

private let kEarthRadius = 6_371_000.0   // matches GateGeometry.distanceMeters

/// `count` 1 Hz fixes heading due north, `stepMeters` apart.
/// Along-track distance ≈ (count - 1) * stepMeters (lat-only change reverses the projection exactly).
private func northLine(count: Int, stepMeters: Double, speed: Double = 20) -> [GPSSample] {
    (0..<count).map { i in
        let latDeg = (Double(i) * stepMeters / kEarthRadius) * 180 / .pi
        return GPSSample(t: Double(i), latitude: latDeg, longitude: 0, altitude: 0,
                         speed: speed, speedAccuracy: 1, course: 0, courseAccuracy: 1,
                         horizontalAccuracy: 5, verticalAccuracy: 5)
    }
}

/// `count` 1 Hz fixes all at the same coordinate — a stationary / idling stint (distance ≈ 0).
private func idleFixes(count: Int) -> [GPSSample] {
    (0..<count).map { i in
        GPSSample(t: Double(i), latitude: 0, longitude: 0, altitude: 0,
                  speed: 0, speedAccuracy: 1, course: -1, courseAccuracy: -1,
                  horizontalAccuracy: 5, verticalAccuracy: 5)
    }
}

private func makeLap(_ n: Int, lapTime: Double,
                     isComplete: Bool = true, isOutLap: Bool = false,
                     startT: Double? = 0, endT: Double? = 100) -> LapData {
    LapData(lapNumber: n, lapTime: lapTime, maxSpeed: 30, avgSpeed: 20,
            startT: startT, endT: endT, isComplete: isComplete, isOutLap: isOutLap)
}

/// A clearly-analyzable GPS slice: 30 fixes × 20 m ≈ 580 m, well over the 200 m / 10-fix floors.
private func validSlice() -> [GPSSample] { northLine(count: 30, stepMeters: 20) }

@Suite struct ReferenceLapSelectorTests {

    // (1) Among several valid laps, the lowest lapTime wins.
    @Test func picksFastestAnalyzableLap() {
        let laps = [makeLap(1, lapTime: 65),
                    makeLap(2, lapTime: 60),
                    makeLap(3, lapTime: 62)]
        let gps = [1: validSlice(), 2: validSlice(), 3: validSlice()]

        let ref = ReferenceLapSelector.select(laps: laps, gpsByLap: gps)
        #expect(ref?.lapNumber == 2)
    }

    // (2) The out-lap is never the reference, even when it is the fastest.
    @Test func rejectsOutLapEvenIfFastest() {
        let laps = [makeLap(0, lapTime: 40, isOutLap: true),
                    makeLap(1, lapTime: 60)]
        let gps = [0: validSlice(), 1: validSlice()]

        let ref = ReferenceLapSelector.select(laps: laps, gpsByLap: gps)
        #expect(ref?.lapNumber == 1)
    }

    // (3) A stop-mid-lap partial (isComplete == false) is excluded, even when fastest.
    @Test func rejectsPartialLapEvenIfFastest() {
        let laps = [makeLap(1, lapTime: 30, isComplete: false),
                    makeLap(2, lapTime: 60)]
        let gps = [1: validSlice(), 2: validSlice()]

        let ref = ReferenceLapSelector.select(laps: laps, gpsByLap: gps)
        #expect(ref?.lapNumber == 2)
    }

    // (4) A lap with fewer than minFixes GPS fixes is excluded.
    @Test func rejectsTooFewFixes() {
        let laps = [makeLap(1, lapTime: 30),
                    makeLap(2, lapTime: 60)]
        let gps = [1: northLine(count: 8, stepMeters: 40),   // 8 < 10 fixes (but ~280 m)
                   2: validSlice()]

        let ref = ReferenceLapSelector.select(laps: laps, gpsByLap: gps)
        #expect(ref?.lapNumber == 2)
    }

    // (5) An idling lap (many fixes, long duration, ~0 distance) is excluded by the distance floor.
    @Test func rejectsIdlingLap() {
        let laps = [makeLap(1, lapTime: 25),                 // "fastest" but stationary
                    makeLap(2, lapTime: 60)]
        let gps = [1: idleFixes(count: 60),                  // 60 fixes, ~0 m travelled
                   2: validSlice()]

        let ref = ReferenceLapSelector.select(laps: laps, gpsByLap: gps)
        #expect(ref?.lapNumber == 2)
    }

    // (6) When nothing qualifies (out / partial / idle / too-few / missing endT), returns nil.
    @Test func returnsNilWhenNoAnalyzableLap() {
        let laps = [makeLap(0, lapTime: 40, isOutLap: true),
                    makeLap(1, lapTime: 30, isComplete: false),
                    makeLap(2, lapTime: 25),                 // idle slice below
                    makeLap(3, lapTime: 55),                 // too-few-fixes slice below
                    makeLap(4, lapTime: 58, endT: nil)]      // unbounded slice
        let gps = [0: validSlice(),
                   1: validSlice(),
                   2: idleFixes(count: 60),
                   3: northLine(count: 5, stepMeters: 50),
                   4: validSlice()]

        #expect(ReferenceLapSelector.select(laps: laps, gpsByLap: gps) == nil)
        // Empty input is also nil.
        #expect(ReferenceLapSelector.select(laps: [], gpsByLap: [:]) == nil)
    }
}
