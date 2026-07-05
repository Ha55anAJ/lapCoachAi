// TemplateCoachNarratorTests.swift
// LapCoachAI (SP4) — app-rendered headline + offline template narration (spec §5.2).

import Testing
@testable import lapCoachAi

@Suite struct TemplateCoachNarratorTests {
    private func f(_ kind: FindingKind, _ ev: [Evidence]) -> CoachingFinding {
        CoachingFinding(cornerIndex: 2, kind: kind, timeLostS: 0.4, evidence: ev, confidence: .ok)
    }
    @Test func headlineRendersNumbersFromEvidence() {
        let h = CoachHeadline.make(f(.lowMinSpeed, [Evidence(label: "min speed", value: 54, unit: "km/h"),
                                                    Evidence(label: "your best", value: 61, unit: "km/h")]))
        #expect(h.contains("Turn 3"))
        #expect(h.contains("54") && h.contains("61"))
    }
    @Test func templateNarrationIsOfflineAndSourced() async {
        let tips = await TemplateCoachNarrator().narrate(
            [f(.gripUnused, [Evidence(label: "grip unused", value: 22, unit: "%")])],
            context: CoachContext(trackName: "Test"))
        #expect(tips.count == 1)
        #expect(tips[0].source == .template)
        #expect(!tips[0].phrasing.isEmpty)
        #expect(tips[0].headline.contains("Turn 3"))
    }
}
