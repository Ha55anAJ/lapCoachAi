// ReplayReadoutTests.swift
// LapCoachAI (SP2) — pure readout-formatting helper for the Session Map replay HUD.

import Testing
@testable import lapCoachAi

@Suite struct ReplayReadoutTests {

    @Test func speedTextConvertsMetersPerSecondToWholeKmh() {
        #expect(ReplayReadout.speedText(metersPerSecond: 10) == "36 km/h")     // 10 * 3.6 = 36.0
        #expect(ReplayReadout.speedText(metersPerSecond: 0) == "0 km/h")
        #expect(ReplayReadout.speedText(metersPerSecond: 27.78) == "100 km/h") // 27.78 * 3.6 = 100.008 → 100
    }

    @Test func speedTextRendersInvalidNegativeSpeedAsDash() {
        #expect(ReplayReadout.speedText(metersPerSecond: -1) == "— km/h")
    }

    @Test func sectorTextIsOneBasedAndClamped() {
        #expect(ReplayReadout.sectorText(0) == "S1")
        #expect(ReplayReadout.sectorText(1) == "S2")
        #expect(ReplayReadout.sectorText(2) == "S3")
        #expect(ReplayReadout.sectorText(7) == "S3")   // clamps above range
        #expect(ReplayReadout.sectorText(-4) == "S1")  // clamps below range
    }
}
