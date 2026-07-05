// CouplingCheckTests.swift
// LapCoachAI (SP3b) — rigid-coupling / flat-ground gate via v·ω vs v²·κ (spec §5.4).

import Testing
@testable import lapCoachAi

@Suite struct CouplingCheckTests {

    private func corner(_ i: Int, apexS: Double, r: Double?) -> Corner {
        Corner(index: i, side: .right, entryS: apexS - 20, apexS: apexS, exitS: apexS + 20,
               apexRadius: r, minSpeed: 15, minSpeedS: apexS, radiusConfidence: .ok, resolution: .ok)
    }
    private func dyn(atS: Double, latG: Double) -> DynSample {
        DynSample(t: 0, s: atS, lonG: 0, latG: latG, combinedG: abs(latG), vertG: 0, confidence: .ok)
    }

    @Test func matchedGyroAndCurvatureIsOk() {
        // R=45 m, v=20 m/s → v²/R = 8.89 m/s² → latG_gps=0.906 g. Gyro latG ≈ same → OK.
        let c = corner(0, apexS: 100, r: 45)
        let d = [dyn(atS: 100, latG: -0.906)]
        let res = CouplingCheck.evaluate(dyn: d, corners: [c], apexSpeed: { _ in 20 })
        #expect(res.confidence == .ok)
        #expect(res.disagreeing == 0)
    }

    @Test func gyroDisagreeingWithCurvatureIsLowConfidence() {
        // Same geometry but the gyro reads ~half (loose phone / bank) → disagreement > band → low.
        let c = corner(0, apexS: 100, r: 45)
        let d = [dyn(atS: 100, latG: -0.4)]
        let res = CouplingCheck.evaluate(dyn: d, corners: [c], apexSpeed: { _ in 20 })
        #expect(res.confidence == .low)
        #expect(res.disagreeing == 1)
    }

    @Test func nilRadiusCornersAreSkipped() {
        let c = corner(0, apexS: 100, r: nil)   // under-resolved → not checkable
        let res = CouplingCheck.evaluate(dyn: [dyn(atS: 100, latG: -0.9)], corners: [c], apexSpeed: { _ in 20 })
        #expect(res.checkedCorners == 0)
        #expect(res.confidence == .ok)          // nothing to contradict → default ok
    }
}
