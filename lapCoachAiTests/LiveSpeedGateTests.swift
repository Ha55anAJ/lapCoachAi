// LiveSpeedGateTests.swift
// LapCoachAI — display speed gate (pure).

import Testing
@testable import lapCoachAi

struct LiveSpeedGateTests {
    @Test func standstillJitterReadsZero() {
        #expect(LiveSpeedGate.displaySpeed(0.6, accuracy: 0.5) == 0)   // parked, GPS wobble
        #expect(LiveSpeedGate.displaySpeed(0.99, accuracy: -1) == 0)   // just under the floor
    }

    @Test func invalidSpeedReadsZero() {
        #expect(LiveSpeedGate.displaySpeed(-1, accuracy: -1) == 0)
    }

    @Test func speedBelowItsOwnUncertaintyReadsZero() {
        #expect(LiveSpeedGate.displaySpeed(1.5, accuracy: 2.0) == 0)   // can't distinguish from 0
    }

    @Test func realMotionPassesThrough() {
        #expect(LiveSpeedGate.displaySpeed(8.3, accuracy: 0.4) == 8.3)
        #expect(LiveSpeedGate.displaySpeed(2.0, accuracy: -1) == 2.0)  // unknown accuracy, above floor
    }
}
