// CornerDynamicsTests.swift
// LapCoachAI (SP3b) — per-corner rollup at the peak-combinedG limiting phase (spec §5.6).

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct CornerDynamicsTests {

    private func corner() -> Corner {
        Corner(index: 0, side: .right, entryS: 100, apexS: 120, exitS: 140,
               apexRadius: 40, minSpeed: 12, minSpeedS: 120, radiusConfidence: .ok, resolution: .ok)
    }

    @Test func rollsUpPeakLatAndGripLeftAtLimitingPhase() {
        // combinedG peaks at s=120 (latG -0.8); a covered fit with limit 1.0 → usage 0.8, gripLeft 0.2.
        let dyn = (100...140).map { si -> DynSample in
            let s = Double(si)
            let lat = (s == 120) ? -0.8 : -0.3
            return DynSample(t: s, s: s, lonG: -0.2, latG: lat,
                             combinedG: (0.04 + lat*lat).squareRoot(), vertG: 0, confidence: .ok)
        }
        // A trivially-covered ring fit with limit ≈ 1.0 everywhere.
        var ring: [DynSample] = []
        for k in 0..<180 { let a = Double(k) * .pi / 90; for _ in 0..<3 {
            ring.append(DynSample(t: 0, s: 0, lonG: cos(a), latG: sin(a), combinedG: 1, vertG: 0, confidence: .ok)) } }
        let fit = TractionEnvelope.fit(ring)
        let cd = CornerDynamicsBuilder.build(corners: [corner()], dyn: dyn, braking: [nil], fit: fit)[0]
        #expect(abs(cd.peakLatG - 0.8) < 0.01)
        #expect(cd.peakGripUsage != nil)
        #expect(cd.gripLeft != nil)
        #expect(abs((cd.gripLeft ?? 0) - (1 - (cd.peakGripUsage ?? 0))) < 1e-9)
    }

    @Test func uncoveredFitYieldsNilGrip() {
        let dyn = (100...140).map { DynSample(t: Double($0), s: Double($0), lonG: -0.2, latG: -0.3,
                                              combinedG: 0.36, vertG: 0, confidence: .ok) }
        let empty = TractionFit(binLimits: [], binCount: 0, covered: false)
        let cd = CornerDynamicsBuilder.build(corners: [corner()], dyn: dyn, braking: [nil], fit: empty)[0]
        #expect(cd.peakGripUsage == nil)
        #expect(cd.gripLeft == nil)
        #expect(cd.peakLatG > 0)      // G's still reported even without a traction fit
    }
}
