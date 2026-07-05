// ProgressTrackerTests.swift
// LapCoachAI (SP4) — per-corner trends across sessions (spec §5.5).

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct ProgressTrackerTests {
    private func snap(_ day: Double, _ minSpeed: Double) -> CoachingSnapshot {
        CoachingSnapshot(date: Date(timeIntervalSince1970: day * 86400),
                         corners: [CornerMetric(cornerIndex: 0, minSpeed: minSpeed, throughTimeS: 2,
                                                gripUsage: 0.8, timeDeltaS: 0, apexRadius: 40, schemaTag: 1)])
    }
    @Test func minSpeedImprovingAcrossSessions() {
        let t = ProgressTracker.trends([snap(1, 14), snap(2, 15), snap(3, 17)], metric: .minSpeed)
        #expect(t.count == 1)
        #expect(t[0].cornerIndex == 0)
        #expect(t[0].values == [14, 15, 17])
        #expect(t[0].improving)
        #expect(abs(t[0].deltaOverSpan - 3) < 1e-9)
    }
    @Test func throughTimeImprovingMeansGettingSmaller() {
        let a = CoachingSnapshot(date: Date(timeIntervalSince1970: 0), corners: [CornerMetric(cornerIndex: 0, minSpeed: 15, throughTimeS: 3, gripUsage: nil, timeDeltaS: 0, apexRadius: nil, schemaTag: 1)])
        let b = CoachingSnapshot(date: Date(timeIntervalSince1970: 86400), corners: [CornerMetric(cornerIndex: 0, minSpeed: 15, throughTimeS: 2.5, gripUsage: nil, timeDeltaS: 0, apexRadius: nil, schemaTag: 1)])
        let t = ProgressTracker.trends([a, b], metric: .throughTime)
        #expect(t[0].improving)
    }
}
