// SessionMapEntryTests.swift
// LapCoachAI - SP2 Task 13: entry-point gate for the Session Map screen.
// Pure test of the finalized-and-has-trace condition (§6.1, §9) that decides
// whether SessionDetailView shows the "Session Map" NavigationLink.

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct SessionMapEntryTests {

    /// A LapSession can be built standalone (no ModelContext) for a pure read of
    /// stored properties — no persistence involved.
    private func makeSession(telemetryFileName: String?, state: String) -> LapSession {
        LapSession(
            trackName: "Test Track",
            date: Date(),
            totalLaps: 3,
            bestLapTime: 42.0,
            telemetryFileName: telemetryFileName,
            state: state
        )
    }

    @Test func finalizedSessionWithTraceShowsMap() {
        let s = makeSession(telemetryFileName: "session.lct", state: "complete")
        #expect(s.canShowSessionMap == true)
    }

    @Test func recoveredSessionWithTraceShowsMap() {
        // A crash-recovered session is finalized (state != "recording") and has a
        // trace, so the map is still analyzable.
        let s = makeSession(telemetryFileName: "session.lct", state: "recovered")
        #expect(s.canShowSessionMap == true)
    }

    @Test func recordingSessionHidesMap() {
        // In-progress session over a partial trace is excluded (§6.1).
        let s = makeSession(telemetryFileName: "session.lct", state: "recording")
        #expect(s.canShowSessionMap == false)
    }

    @Test func legacySessionWithoutTraceHidesMap() {
        // Legacy session: no .lct → nothing to analyze (§9).
        let s = makeSession(telemetryFileName: nil, state: "complete")
        #expect(s.canShowSessionMap == false)
    }

    @Test func recordingWithoutTraceHidesMap() {
        let s = makeSession(telemetryFileName: nil, state: "recording")
        #expect(s.canShowSessionMap == false)
    }
}
