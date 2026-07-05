// LapDeltaTests.swift
// LapCoachAI (SP3a) — lap-vs-lap delta: VBOX continuous shape + measured-sector truth (spec §5.3).

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct LapDeltaTests {

    /// A projected lap: `n` fixes 1 m apart on s, constant `speed`, `t` from ∫ds/v.
    private func lap(n: Int, speed: Double) -> [AlongTrack.ProjectedFix] {
        var t = 0.0
        return (0..<n).map { i in
            if i > 0 { t += 1.0 / speed }
            return AlongTrack.ProjectedFix(s: Double(i), t: t, speed: speed, crossTrack: 0)
        }
    }

    @Test func constantSpeedDifferenceGivesLinearDelta() {
        // analyzed 20 m/s, reference 25 m/s, 100 m. dΔt/ds = 1/20 − 1/25 = 0.01 s/m → +1.0 s at 100 m.
        let a = lap(n: 101, speed: 20), r = lap(n: 101, speed: 25)
        let d = LapDeltaCalculator.compute(analyzed: a, reference: r,
                                           analyzedSectors: LapSectorTimes(s1: nil, s2: nil, s3: nil),
                                           referenceSectors: LapSectorTimes(s1: nil, s2: nil, s3: nil),
                                           gateStations: [])
        #expect(abs(d.dt.last! - 1.0) < 0.02)
        #expect(d.dt.first! == 0)
    }

    @Test func measuredSectorDeltasSumToLapTimeDifference() {
        let a = lap(n: 101, speed: 20), r = lap(n: 101, speed: 25)
        let aSec = LapSectorTimes(s1: 1.0, s2: 1.1, s3: 1.2)   // analyzed slower
        let rSec = LapSectorTimes(s1: 0.9, s2: 1.0, s3: 1.0)
        let d = LapDeltaCalculator.compute(analyzed: a, reference: r,
                                           analyzedSectors: aSec, referenceSectors: rSec,
                                           gateStations: [33, 66])
        let sum = d.sectorDeltas.compactMap { $0 }.reduce(0, +)
        let lapDiff = (1.0 + 1.1 + 1.2) - (0.9 + 1.0 + 1.0)
        #expect(abs(sum - lapDiff) < 1e-9)                     // sectors tile → they sum
    }

    @Test func perCornerDeltaIsCornerSpanOnlyNotLapTotal() {
        // Identical speed through the "corner" span [40,60]; analyzed slower everywhere else.
        var a = lap(n: 101, speed: 22)
        let r = lap(n: 101, speed: 22)
        for i in 0..<a.count where !(40...60).contains(i) { a[i].speed = 20 }  // slower off the corner
        // recompute analyzed t from its speeds
        var t = 0.0
        for i in a.indices { if i > 0 { t += 1.0 / a[i].speed }; a[i].t = t }
        let d = LapDeltaCalculator.compute(analyzed: a, reference: r,
                                           analyzedSectors: LapSectorTimes(s1: nil, s2: nil, s3: nil),
                                           referenceSectors: LapSectorTimes(s1: nil, s2: nil, s3: nil),
                                           gateStations: [])
        let corner = Corner(index: 0, side: .right, entryS: 40, apexS: 50, exitS: 60,
                            apexRadius: 45, minSpeed: 22, minSpeedS: 50,
                            radiusConfidence: .ok, resolution: .ok)
        let perCorner = LapDeltaCalculator.perCornerDeltas([corner], delta: d)
        #expect(abs(perCorner[0]) < 0.01)          // ~0 through the corner (equal speed)
        #expect(d.dt.last! > 0.1)                  // but the lap delta is large — it lives on the straights
    }

    @Test func integrandHoldsLastValueThroughAZeroSpeedGuard() {
        var a = lap(n: 21, speed: 20)
        a[10].speed = 0                            // a nearly-stopped sample
        var t = 0.0
        for i in a.indices { if i > 0 { t += 1.0 / max(a[i].speed, 0.1) }; a[i].t = t }
        let r = lap(n: 21, speed: 20)
        let d = LapDeltaCalculator.compute(analyzed: a, reference: r,
                                           analyzedSectors: LapSectorTimes(s1: nil, s2: nil, s3: nil),
                                           referenceSectors: LapSectorTimes(s1: nil, s2: nil, s3: nil),
                                           gateStations: [])
        #expect(d.dt.allSatisfy { $0.isFinite })   // no NaN/Inf from the guarded 1/v
    }
}
