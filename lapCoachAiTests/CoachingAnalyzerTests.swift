// CoachingAnalyzerTests.swift
// LapCoachAI (SP4) — grounded findings from SP3 outputs (spec §5.1).

import Testing
@testable import lapCoachAi

@Suite struct CoachingAnalyzerTests {
    private func corner(_ i: Int, minSpeed: Double) -> Corner {
        Corner(index: i, side: .right, entryS: Double(i)*100, apexS: Double(i)*100+20, exitS: Double(i)*100+40,
               apexRadius: 40, minSpeed: minSpeed, minSpeedS: Double(i)*100+20, radiusConfidence: .ok, resolution: .ok)
    }
    private func dyn(_ i: Int, gripLeft: Double?, conf: GConfidence) -> CornerDynamics {
        CornerDynamics(cornerIndex: i, entryLonG: -0.3, apexLatG: -0.6, peakLatG: 0.6, braking: nil,
                       peakGripUsage: gripLeft.map { 1 - $0 }, gripLeft: gripLeft, confidence: conf)
    }
    private func best(_ i: Int, bestMin: Double) -> CornerBest {
        CornerBest(cornerIndex: i, bestMinSpeed: bestMin, bestMinSpeedLap: 2, fastestTime: 2.0, fastestTimeLap: 2)
    }

    @Test func lowMinSpeedFiresOnDeficit() {
        let f = CoachingAnalyzer.analyze(corners: [corner(0, minSpeed: 15)],
                                         cornerDynamics: [dyn(0, gripLeft: nil, conf: .ok)],
                                         cornerBests: [best(0, bestMin: 18)], perCornerDeltas: [0.3],
                                         couplingConfidence: .ok)
        #expect(f.contains { $0.kind == .lowMinSpeed && $0.cornerIndex == 0 })
    }

    @Test func gripUnusedGatedOnConfidence() {
        let low = CoachingAnalyzer.analyze(corners: [corner(0, minSpeed: 15)],
                                           cornerDynamics: [dyn(0, gripLeft: 0.3, conf: .low)],
                                           cornerBests: [best(0, bestMin: 15)], perCornerDeltas: [0.0],
                                           couplingConfidence: .low)
        #expect(!low.contains { $0.kind == .gripUnused })
        let ok = CoachingAnalyzer.analyze(corners: [corner(0, minSpeed: 15)],
                                          cornerDynamics: [dyn(0, gripLeft: 0.3, conf: .ok)],
                                          cornerBests: [best(0, bestMin: 15)], perCornerDeltas: [0.0],
                                          couplingConfidence: .ok)
        #expect(ok.contains { $0.kind == .gripUnused })
    }

    @Test func rankedByTimeLostAndCappedAtTopN() {
        let corners = (0..<8).map { corner($0, minSpeed: 10) }
        let dyns = (0..<8).map { dyn($0, gripLeft: nil, conf: .ok) }
        let bests = (0..<8).map { best($0, bestMin: 14) }
        let deltas = (0..<8).map { Double($0) * 0.1 }
        let f = CoachingAnalyzer.analyze(corners: corners, cornerDynamics: dyns, cornerBests: bests,
                                         perCornerDeltas: deltas, couplingConfidence: .ok, topN: 3)
        #expect(f.count <= 3)
        #expect(f.first!.timeLostS >= f.last!.timeLostS)
    }

    @Test func singleLapNoDeficitYieldsNoMinSpeedFinding() {
        let f = CoachingAnalyzer.analyze(corners: [corner(0, minSpeed: 15)],
                                         cornerDynamics: [dyn(0, gripLeft: nil, conf: .ok)],
                                         cornerBests: [best(0, bestMin: 15)], perCornerDeltas: [0.0],
                                         couplingConfidence: .ok)
        #expect(f.isEmpty)
    }
}
