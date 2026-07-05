// TractionEnvelopeTests.swift
// LapCoachAI (SP3b) — data-calibrated grip envelope from the combined-G cloud (spec §5.5).

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct TractionEnvelopeTests {

    private func s(_ lon: Double, _ lat: Double) -> DynSample {
        DynSample(t: 0, s: 0, lonG: lon, latG: lat, combinedG: (lon*lon+lat*lat).squareRoot(),
                  vertG: 0, confidence: .ok)
    }

    @Test func diverseCloudRecoversLimitAndGripUsage() {
        // A ring of combined-G points at radius ~1.0 in all directions → envelope ≈ 1.0 everywhere.
        var cloud: [DynSample] = []
        for k in 0..<180 {
            let a = Double(k) * .pi / 90
            for _ in 0..<3 { cloud.append(s(cos(a), sin(a))) }
        }
        let fit = TractionEnvelope.fit(cloud)
        #expect(fit.covered)
        // A point at the boundary reads ~1.0; a point at half radius reads ~0.5.
        #expect(abs(TractionEnvelope.gripUsage(lonG: 1.0, latG: 0, fit: fit)! - 1.0) < 0.15)
        #expect(abs(TractionEnvelope.gripUsage(lonG: 0.5, latG: 0, fit: fit)! - 0.5) < 0.15)
    }

    @Test func cloudDominatedByOneDirectionIsNotCovered() {
        // All samples pure-braking (one direction) → not enough directional coverage → suppressed.
        let cloud = (0..<200).map { _ in s(-1.0, 0) }
        let fit = TractionEnvelope.fit(cloud)
        #expect(fit.covered == false)
        #expect(TractionEnvelope.gripUsage(lonG: -0.5, latG: 0, fit: fit) == nil)
    }

    @Test func lowConfidenceSamplesAreExcluded() {
        var cloud: [DynSample] = []
        for k in 0..<180 {
            let a = Double(k) * .pi / 90
            cloud.append(s(cos(a), sin(a)))
            var d = s(cos(a), sin(a)); d.confidence = .low; d.lonG = 5; d.latG = 5
            cloud.append(d)   // huge but low-confidence → ignored
        }
        let fit = TractionEnvelope.fit(cloud)
        #expect(abs(TractionEnvelope.gripUsage(lonG: 1.0, latG: 0, fit: fit)! - 1.0) < 0.2)
    }
}
