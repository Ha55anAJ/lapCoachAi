// GroundingGateTests.swift
// LapCoachAI (SP4) — the numeral-validation grounding gate + NIM→template fallback (spec §5.2).

import Testing
@testable import lapCoachAi

@Suite struct GroundingGateTests {
    private let ev = [Evidence(label: "grip unused", value: 22, unit: "%")]

    @Test func numberlessPhrasingIsGrounded() {
        #expect(GroundingGate.isGrounded("Commit more through the middle of the corner.", evidence: ev))
    }
    @Test func groundedNumberIsAllowed() {
        #expect(GroundingGate.isGrounded("You left 22% of grip on the table.", evidence: ev))
    }
    @Test func ungroundedNumberIsRejected() {
        #expect(!GroundingGate.isGrounded("Brake 15 metres later into this corner.", evidence: ev))
    }

    private struct FakeClient: NIMClient {
        let text: String
        func complete(system: String, user: String) async throws -> String { text }
    }
    private func finding() -> CoachingFinding {
        CoachingFinding(cornerIndex: 1, kind: .gripUnused, timeLostS: 0.3, evidence: ev, confidence: .ok)
    }

    @Test func narratorKeepsGroundedAILineElseFallsBackToTemplate() async {
        let good = NIMCoachNarrator(client: FakeClient(text: #"["Commit more here."]"#))
        let t1 = await good.narrate([finding()], context: CoachContext(trackName: "T"))
        #expect(t1[0].source == .ai)

        let bad = NIMCoachNarrator(client: FakeClient(text: #"["Brake 15 metres later."]"#))
        let t2 = await bad.narrate([finding()], context: CoachContext(trackName: "T"))
        #expect(t2[0].source == .template)
    }
}
