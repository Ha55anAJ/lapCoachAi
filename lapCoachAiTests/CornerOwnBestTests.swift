// CornerOwnBestTests.swift
// LapCoachAI (SP3a) — your-own-best per corner across laps (spec §5.4).

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct CornerOwnBestTests {

    private func projected(speeds: [Double], dt: Double) -> [AlongTrack.ProjectedFix] {
        var t = 0.0
        return speeds.enumerated().map { (i, v) in
            if i > 0 { t += dt }
            return AlongTrack.ProjectedFix(s: Double(i) * 10, t: t, speed: v, crossTrack: 0)
        }
    }

    @Test func picksHighestMinSpeedAndFastestTimeAcrossLaps() {
        let corner = Corner(index: 0, side: .right, entryS: 20, apexS: 40, exitS: 60,
                            apexRadius: 45, minSpeed: 0, minSpeedS: 40,
                            radiusConfidence: .ok, resolution: .ok)
        // Lap 1: slower min speed (18), Lap 2: faster min speed (22) and quicker through the span.
        let lap1 = projected(speeds: [30, 25, 20, 18, 20, 25, 30], dt: 0.6)   // s = 0..60
        let lap2 = projected(speeds: [32, 27, 23, 22, 24, 28, 33], dt: 0.4)
        let bests = CornerOwnBest.compute(corners: [corner], projectedByLap: [1: lap1, 2: lap2])
        #expect(bests.count == 1)
        #expect(bests[0].bestMinSpeed == 22)
        #expect(bests[0].bestMinSpeedLap == 2)
        #expect(bests[0].fastestTimeLap == 2)
        // lap2 dt=0.4/step, entryS=20 (i=2)→exitS=60 (i=6) = 4 steps × 0.4 = 1.6 s (lap1 = 2.4 s).
        #expect((bests[0].fastestTime ?? 99) < 1.7)
    }

    @Test func cornerNoLapSpansYieldsNilTime() {
        let corner = Corner(index: 0, side: .left, entryS: 500, apexS: 520, exitS: 540,
                            apexRadius: nil, minSpeed: 0, minSpeedS: 520,
                            radiusConfidence: .ok, resolution: .insufficient)
        let lap1 = projected(speeds: [30, 25, 20], dt: 0.5)                   // s only 0..20
        let bests = CornerOwnBest.compute(corners: [corner], projectedByLap: [1: lap1])
        #expect(bests[0].fastestTime == nil)
    }
}
