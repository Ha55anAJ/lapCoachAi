// CoachTipRowModelTests.swift
// LapCoachAI (SP4) — coaching-tip row formatting.

import Testing
@testable import lapCoachAi

@Suite struct CoachTipRowModelTests {
    @Test func rowMapsHeadlineBodyAndAISource() {
        let ai = CoachTipRowModel.make(CoachTip(cornerIndex: 0, kind: .gripUnused,
                                                headline: "Turn 1 · 22 %", phrasing: "Commit more.", source: .ai))
        #expect(ai.title == "Turn 1 · 22 %")
        #expect(ai.body == "Commit more.")
        #expect(ai.isAI)
    }
    @Test func templateSourceIsNotAI() {
        let t = CoachTipRowModel.make(CoachTip(cornerIndex: nil, kind: .biggestLoss,
                                               headline: "H", phrasing: "P", source: .template))
        #expect(t.isAI == false)
    }
}
