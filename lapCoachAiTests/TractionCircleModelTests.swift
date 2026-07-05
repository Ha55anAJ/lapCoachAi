// TractionCircleModelTests.swift
// LapCoachAI (SP3b) — traction-diagram model + grip formatting.

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct TractionCircleModelTests {

    @Test func cloudDownsamplesAndMapsAxes() {
        let dyn = (0..<1000).map { _ in DynSample(t: 0, s: 0, lonG: -0.5, latG: 0.3, combinedG: 0.58,
                                                  vertG: 0, confidence: .ok) }
        let pts = TractionCircleModel.cloud(dyn, maxPoints: 400)
        #expect(pts.count <= 400)
        #expect(abs(pts[0].lat - 0.3) < 1e-9 && abs(pts[0].lon + 0.5) < 1e-9)
    }

    @Test func envelopePolygonClosesWhenCovered() {
        let fit = TractionFit(binLimits: Array(repeating: 1.0, count: 16), binCount: 16, covered: true)
        let poly = TractionCircleModel.envelopePolygon(fit)
        #expect(poly.count == 17)                       // 16 bins + closing point
        #expect(poly.first == poly.last)
    }

    @Test func gripTextFormatsAndHandlesNil() {
        var cd = CornerDynamics(cornerIndex: 0, entryLonG: -0.4, apexLatG: -0.8, peakLatG: 0.8,
                                braking: nil, peakGripUsage: 0.78, gripLeft: 0.22, confidence: .ok)
        #expect(TractionCircleModel.gripText(cd) == "78% used")
        cd.peakGripUsage = nil
        #expect(TractionCircleModel.gripText(cd) == "—")
    }
}
