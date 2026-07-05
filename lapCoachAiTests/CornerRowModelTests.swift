// CornerRowModelTests.swift
// LapCoachAI (SP3a) — corner-breakdown row formatting.

import Testing
@testable import lapCoachAi

@Suite struct CornerRowModelTests {

    private func corner(index: Int, side: CornerSide, radius: Double?, res: CornerResolution) -> Corner {
        Corner(index: index, side: side, entryS: 0, apexS: 10, exitS: 20, apexRadius: radius,
               minSpeed: 18, minSpeedS: 10, radiusConfidence: .ok, resolution: res)
    }

    @Test func resolvedCornerShowsRadiusSpeedAndSignedDelta() {
        let m = CornerRowModel.make(corner: corner(index: 0, side: .right, radius: 42, res: .ok),
                                    best: CornerBest(cornerIndex: 0, bestMinSpeed: 22, bestMinSpeedLap: 3,
                                                     fastestTime: 2.1, fastestTimeLap: 3),
                                    delta: 0.25)
        #expect(m.title == "Turn 1 R")
        #expect(m.minSpeedText == "65 km/h")           // 18 m/s → 64.8 → 65
        #expect(m.bestText == "79 km/h (L3)")          // 22 m/s → 79.2 → 79
        #expect(m.radiusText == "R42 m")
        #expect(m.deltaText == "+0.25s")
        #expect(m.underResolved == false)
    }

    @Test func underResolvedCornerHidesRadius() {
        let m = CornerRowModel.make(corner: corner(index: 1, side: .left, radius: nil, res: .insufficient),
                                    best: nil, delta: nil)
        #expect(m.title == "Turn 2 L")
        #expect(m.radiusText == "—")
        #expect(m.deltaText == "—")
        #expect(m.underResolved == true)
    }
}
