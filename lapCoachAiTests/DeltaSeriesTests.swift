// DeltaSeriesTests.swift
// LapCoachAI (SP3a) — delta-strip series + readout formatting.

import Testing
@testable import lapCoachAi

@Suite struct DeltaSeriesTests {

    private func delta() -> LapDelta {
        LapDelta(grid: [0, 1, 2, 3], dt: [0, 0.1, 0.2, 0.3], crossTrack: [0, 0, 0, 0],
                 sectorDeltas: [0.3, nil, nil], sectorResiduals: [0.0])
    }

    @Test func pointsMirrorTheGrid() {
        let pts = DeltaSeries.points(delta())
        #expect(pts.count == 4)
        #expect(pts[3] == DeltaPoint(s: 3, dt: 0.3))
    }

    @Test func readoutInterpolatesAndSignsTheHeadStation() {
        #expect(DeltaSeries.readout(delta(), atStation: 1.5) == "+0.15s")
        #expect(DeltaSeries.readout(LapDelta(grid: [], dt: [], crossTrack: [],
                                             sectorDeltas: [], sectorResiduals: []), atStation: 1) == "—")
    }

    @Test func negativeDeltaReadsAsGain() {
        let d = LapDelta(grid: [0, 1], dt: [0, -0.2], crossTrack: [0, 0],
                         sectorDeltas: [], sectorResiduals: [])
        #expect(DeltaSeries.readout(d, atStation: 1) == "-0.20s")
    }
}
