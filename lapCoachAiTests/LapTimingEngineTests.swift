// LapTimingEngineTests.swift
// LapCoachAI - Golden synthetic fix streams proving line-crossing timing correctness.

import Testing
import Foundation
@testable import lapCoachAi

// MARK: - Synthetic-stream helpers (local ENU frame → lat/lon)

private let kOriginLat = 25.0500
private let kOriginLon = 55.2416
private let kEarthRadius = 6_371_000.0

/// Convert east/north metres about the origin into a (lat, lon) pair.
/// The engine projects about the gate midpoint, which for the gate below sits
/// exactly on the origin, so a fix built here re-projects to (e, n) to full precision.
private func enuCoord(e: Double, n: Double) -> (lat: Double, lon: Double) {
    let lat = kOriginLat + (n / kEarthRadius) * 180 / .pi
    let lon = kOriginLon + (e / (kEarthRadius * cos(kOriginLat * .pi / 180))) * 180 / .pi
    return (lat, lon)
}

private func fix(t: Double, e: Double, n: Double, speed: Double = 10, hAcc: Double = 5) -> GPSSample {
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
        horizontalAccuracy: hAcc,
        verticalAccuracy: 5
    )
}

/// Start/finish line 20 m wide, perpendicular to due-north travel (expectedBearing = 0°).
private func startFinishGate() -> GateLine {
    let a = enuCoord(e: -10, n: 0)
    let b = enuCoord(e:  10, n: 0)
    return GateLine(aLat: a.lat, aLon: a.lon, bLat: b.lat, bLon: b.lon, expectedBearing: 0)
}

@Suite struct LapTimingEngineTests {

    // (1) Clean out-lap + three flying laps: crossings 1,2,3 close laps 1,2,3.
    @Test func cleanThreeLapRunYieldsLapsOneTwoThree() throws {
        var engine = LapTimingEngine(gate: startFinishGate())

        var fixes: [GPSSample] = []
        func straddle(_ c: Double) {                       // northbound crossing centred at time c
            fixes.append(fix(t: c - 0.5, e: 0, n: -5, speed: 10))
            fixes.append(fix(t: c + 0.5, e: 0, n:  5, speed: 10))
        }
        func returnLoop(after c: Double, before next: Double) {   // route back without re-crossing the gate
            let start = c + 0.5
            let span = (next - 0.5) - start
            fixes.append(fix(t: start + span * 0.2, e:  0, n: 120, speed: 15))
            fixes.append(fix(t: start + span * 0.4, e: 60, n: 120, speed: 15))
            fixes.append(fix(t: start + span * 0.6, e: 60, n: -20, speed: 15))
            fixes.append(fix(t: start + span * 0.8, e:  0, n: -20, speed: 15))
        }

        fixes.append(fix(t: 3.0, e: 0, n: -20, speed: 10))   // out-lap approach from the pit
        straddle(5.0)
        returnLoop(after: 5.0, before: 25.0)
        straddle(25.0)
        returnLoop(after: 25.0, before: 45.0)
        straddle(45.0)
        returnLoop(after: 45.0, before: 65.0)
        straddle(65.0)

        var crossings: [LapCrossing] = []
        for f in fixes { if let c = engine.ingest(f) { crossings.append(c) } }

        #expect(crossings.count == 4)

        #expect(crossings[0].lapNumber == 0)
        #expect(crossings[0].isOutLap == true)
        #expect(abs(crossings[0].sessionTime - 5.0) < 0.05)

        #expect(crossings[1].lapNumber == 1 && crossings[1].isOutLap == false)
        #expect(abs(crossings[1].sessionTime - 25.0) < 0.05)
        #expect(crossings[2].lapNumber == 2 && crossings[2].isOutLap == false)
        #expect(abs(crossings[2].sessionTime - 45.0) < 0.05)
        #expect(crossings[3].lapNumber == 3 && crossings[3].isOutLap == false)
        #expect(abs(crossings[3].sessionTime - 65.0) < 0.05)

        // currentLapNumber == crossingCount: after 4 crossings (out-lap + laps 1–3),
        // lap 4 is now in progress. See test (6) which pins the same == crossingCount contract.
        #expect(engine.currentLapNumber == 4)
        #expect(engine.isArmed == false)
        #expect(engine.isDegraded == false)
    }

    // (2) The out-lap is tagged isOutLap / lapNumber 0 and excluded from the real laps.
    @Test func outLapIsTaggedAndExcluded() throws {
        var engine = LapTimingEngine(gate: startFinishGate())
        #expect(engine.isArmed == true)
        #expect(engine.currentLapNumber == 0)

        var fixes: [GPSSample] = []
        func straddle(_ c: Double) {
            fixes.append(fix(t: c - 0.5, e: 0, n: -5, speed: 10))
            fixes.append(fix(t: c + 0.5, e: 0, n:  5, speed: 10))
        }
        fixes.append(fix(t: 3.0, e: 0, n: -20, speed: 10))
        straddle(5.0)
        fixes.append(fix(t: 9.0,  e:  0, n: 120, speed: 15))
        fixes.append(fix(t: 13.0, e: 60, n: 120, speed: 15))
        fixes.append(fix(t: 17.0, e: 60, n: -20, speed: 15))
        fixes.append(fix(t: 21.0, e:  0, n: -20, speed: 15))
        straddle(25.0)

        var crossings: [LapCrossing] = []
        for f in fixes { if let c = engine.ingest(f) { crossings.append(c) } }

        #expect(crossings.count == 2)
        #expect(crossings[0].isOutLap == true)
        #expect(crossings[0].lapNumber == 0)
        #expect(crossings[1].isOutLap == false)
        #expect(crossings[1].lapNumber == 1)

        let realLaps = crossings.filter { !$0.isOutLap }.map { $0.lapNumber }
        #expect(realLaps == [1])
        #expect(engine.isArmed == false)
    }

    // (3) A single fix pair straddling the line across a 2 s gap detects one crossing,
    //     with the time refined by the constant-acceleration model (not naive linear).
    @Test func straddlingPairWithGapDetectsOneInterpolatedCrossing() throws {
        var engine = LapTimingEngine(gate: startFinishGate())
        let fixes: [GPSSample] = [
            fix(t: 8,  e: 0, n: -40, speed: 10),
            fix(t: 10, e: 0, n: -10, speed: 10),   // 2 s gap; accelerates 10 → 30 m/s over the segment
            fix(t: 12, e: 0, n:  30, speed: 30)
        ]
        var crossings: [LapCrossing] = []
        for f in fixes { if let c = engine.ingest(f) { crossings.append(c) } }

        #expect(crossings.count == 1)
        let c = try #require(crossings.first)
        #expect(c.lapNumber == 0)
        #expect(c.isOutLap == true)
        // s = 0.25 (line is 10 m into the 40 m segment). With a = 10 m/s², D = 40 m:
        // τ = (−v1 + √(v1² + 2·a·s·D)) / a = (−10 + √300)/10 = −1 + √3 ≈ 0.7320508.
        #expect(abs(c.sessionTime - 10.7320508) < 0.01)
        // Provably NOT the linear estimate (10 + 0.25·2 = 10.5).
        #expect(abs(c.sessionTime - 10.5) > 0.1)
    }

    // (4) GPS jitter that re-touches near the line without ever crossing it produces no lap.
    @Test func gpsJitterNearLineDoesNotProduceALap() throws {
        var engine = LapTimingEngine(gate: startFinishGate())
        let fixes: [GPSSample] = [
            fix(t: 1, e:  0.0, n: -2.0, speed: 6),
            fix(t: 2, e:  1.5, n: -0.5, speed: 6),
            fix(t: 3, e: -1.0, n: -1.5, speed: 6),
            fix(t: 4, e:  1.0, n: -0.5, speed: 6),
            fix(t: 5, e:  0.0, n: -2.5, speed: 6)
        ]
        var crossings: [LapCrossing] = []
        for f in fixes { if let c = engine.ingest(f) { crossings.append(c) } }

        #expect(crossings.isEmpty)
        #expect(engine.isArmed == true)
        #expect(engine.currentLapNumber == 0)
    }

    // (5) A geometric crossing in the reverse direction (heading south) is rejected.
    @Test func reverseDirectionCrossingIsRejected() throws {
        var engine = LapTimingEngine(gate: startFinishGate())
        let fixes: [GPSSample] = [
            fix(t: 1, e: 0, n:  20, speed: 10),
            fix(t: 2, e: 0, n:   5, speed: 10),
            fix(t: 3, e: 0, n:  -5, speed: 10)   // crosses the line, but bearing 180° vs expected 0°
        ]
        var crossings: [LapCrossing] = []
        for f in fixes { if let c = engine.ingest(f) { crossings.append(c) } }

        #expect(crossings.isEmpty)
        #expect(engine.isArmed == true)
    }

    // (6) A second valid crossing < minLapTime after the first is rejected by debounce.
    @Test func debounceRejectsSecondCrossingWithinMinLapTime() throws {
        var engine = LapTimingEngine(gate: startFinishGate())
        var fixes: [GPSSample] = []
        // out-lap approach + first (accepted) northbound crossing at t = 5.0
        fixes.append(fix(t: 3.0, e: 0, n: -20, speed: 10))
        fixes.append(fix(t: 4.5, e: 0, n:  -5, speed: 10))
        fixes.append(fix(t: 5.5, e: 0, n:   5, speed: 10))
        // tight loop back to a SECOND northbound crossing only ~3.5 s / ~60 m later
        fixes.append(fix(t: 6.0, e: 20, n:   5, speed: 10))
        fixes.append(fix(t: 7.0, e: 20, n:  -5, speed: 10))
        fixes.append(fix(t: 8.0, e:  0, n:  -5, speed: 10))
        fixes.append(fix(t: 9.0, e:  0, n:   5, speed: 10))   // crossing at ~8.5 s — must be debounced away

        var crossings: [LapCrossing] = []
        for f in fixes { if let c = engine.ingest(f) { crossings.append(c) } }

        #expect(crossings.count == 1)
        #expect(crossings[0].lapNumber == 0)
        #expect(abs(crossings[0].sessionTime - 5.0) < 0.05)
        #expect(engine.currentLapNumber == 1)   // only the out-lap has closed
    }

    // (7) After degradedAfter seconds with no crossing, the accuracy gate widens to
    //     degradedThreshold; an 18 m crossing rejected early is then accepted.
    @Test func degradedFallbackEngagesAfter180sAndDetectsAt18m() throws {
        var engine = LapTimingEngine(gate: startFinishGate(),
                                     minLapTime: 10, minLapDistance: 100,
                                     accuracyThreshold: 15, degradedAfter: 180, degradedThreshold: 20)

        // Phase 1: an 18 m crossing before 180 s is rejected on the tight 15 m gate.
        let early: [GPSSample] = [
            fix(t: 2,    e: 0, n: -20, hAcc: 18),
            fix(t: 29.5, e: 0, n:  -5, hAcc: 18),
            fix(t: 30.5, e: 0, n:   5, hAcc: 18)   // geometric crossing, but 18 > 15 → rejected
        ]
        var crossings: [LapCrossing] = []
        for f in early { if let c = engine.ingest(f) { crossings.append(c) } }
        #expect(crossings.isEmpty)
        #expect(engine.isDegraded == false)

        // Phase 2: no crossing for > 180 s widens the gate; the 18 m crossing is accepted.
        let late: [GPSSample] = [
            fix(t: 60,    e:  0, n: 100, hAcc: 18),
            fix(t: 120,   e:  0, n: 100, hAcc: 18),
            fix(t: 180,   e:  0, n: 100, hAcc: 18),
            fix(t: 181,   e: 60, n: 100, hAcc: 18),
            fix(t: 182,   e: 60, n: -20, hAcc: 18),   // fix.t − firstFixT = 180 → latch engages
            fix(t: 183,   e:  0, n: -20, hAcc: 18),
            fix(t: 189.5, e:  0, n:  -5, hAcc: 18),
            fix(t: 190.5, e:  0, n:   5, hAcc: 18)     // northbound crossing at t = 190.0
        ]
        for f in late { if let c = engine.ingest(f) { crossings.append(c) } }

        #expect(engine.isDegraded == true)
        #expect(crossings.count == 1)
        let c = try #require(crossings.first)
        #expect(c.lapNumber == 0)
        #expect(c.isOutLap == true)
        #expect(abs(c.sessionTime - 190.0) < 0.05)
    }
}
