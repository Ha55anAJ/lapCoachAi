//
//  ClockSyncTests.swift
//  lapCoachAiTests
//
//  Pure-logic tests for the monotonic session clock (design spec §6.2).
//  Deterministic `now` closures are injected so no wall/uptime read is real.
//

import Testing
@testable import lapCoachAi

@Suite("ClockSync")
struct ClockSyncTests {

    @Test("start captures the wall/uptime anchor pair verbatim")
    func startCapturesAnchor() {
        let clock = ClockSync.start(now: { (wall: 1_700_000_000.25, uptime: 12_345.5) })
        #expect(clock.anchorWallEpoch == 1_700_000_000.25)
        #expect(clock.anchorUptime == 12_345.5)
    }

    @Test("motion timestamp maps exactly onto the session clock")
    func motionMappingExact() {
        let clock = ClockSync.start(now: { (wall: 1_000_000.0, uptime: 5_000.0) })
        // motion.timestamp is uptime-domain, so sessionT = timestamp − anchorUptime exactly.
        #expect(clock.sessionTimeForMotion(motionTimestamp: 5_000.0) == 0.0)
        #expect(clock.sessionTimeForMotion(motionTimestamp: 5_003.5) == 3.5)
        #expect(clock.sessionTimeForMotion(motionTimestamp: 5_123.25) == 123.25)
    }

    @Test("GPS mapping subtracts fix age from the uptime-based session time")
    func gpsSubtractsFixAge() {
        let clock = ClockSync.start(now: { (wall: 1_000_000.0, uptime: 5_000.0) })
        // (arrivalUptime − anchorUptime) − fixAge = (5012 − 5000) − 0.25 = 11.75
        #expect(clock.sessionTimeForGPS(arrivalUptime: 5_012.0, fixAge: 0.25) == 11.75)
        // A zero-age fix reduces to the pure uptime delta.
        #expect(clock.sessionTimeForGPS(arrivalUptime: 5_008.0, fixAge: 0.0) == 8.0)
    }

    @Test("GPS session time is invariant to a wall-clock step")
    func gpsRobustToWallStep() {
        let clock = ClockSync.start(now: { (wall: 1_000_000.0, uptime: 5_000.0) })
        let arrivalUptime = 5_012.0

        // Scenario A — no clock step. Fix taken 0.25 s before delivery:
        // at arrival Date() = 1_000_012.0, fix.timestamp = 1_000_011.75 → fixAge = 0.25.
        let fixAgeNoStep = 1_000_012.0 - 1_000_011.75
        let sessionTimeNoStep = clock.sessionTimeForGPS(arrivalUptime: arrivalUptime, fixAge: fixAgeNoStep)

        // Scenario B — NTP steps the wall clock +3600 s before this fix arrives.
        // Date() AND the fix's own wall timestamp are both stamped by the stepped clock,
        // so their difference (fixAge) is unchanged; uptime never steps.
        let step = 3_600.0
        let fixAgeAfterStep = (1_000_012.0 + step) - (1_000_011.75 + step)
        let sessionTimeAfterStep = clock.sessionTimeForGPS(arrivalUptime: arrivalUptime, fixAge: fixAgeAfterStep)

        #expect(sessionTimeNoStep == 11.75)
        // The wall step cancels inside fixAge and uptime is untouched → session time is identical.
        #expect(sessionTimeAfterStep == sessionTimeNoStep)
    }

    @Test("reanchor records carry the injected clock values")
    func reanchorCarriesValues() {
        let clock = ClockSync.start(now: { (wall: 1_000_000.0, uptime: 5_000.0) })
        let record = clock.reanchor(now: { (wall: 1_000_030.5, uptime: 5_030.5) })
        #expect(record == ReanchorRecord(wallEpoch: 1_000_030.5, uptime: 5_030.5))
    }
}

@Suite("ClockSync reanchor classification")
struct ReanchorClassificationTests {

    @Test("stable interval: wall and uptime advance together at nominal cadence")
    func classifyStable() {
        // Both axes advance the nominal ~30 s in lockstep → nothing to correct.
        let a = ReanchorRecord(wallEpoch: 1_000_000.0, uptime: 5_000.0)
        let b = ReanchorRecord(wallEpoch: 1_000_030.0, uptime: 5_030.0)
        #expect(ClockSync.classifyReanchorInterval(from: a, to: b) == .stable)
    }

    @Test("wall step forward: clock jumps while uptime stays continuous")
    func classifyWallStepForward() {
        // uptime advances the nominal +30 s; wall jumps an extra hour (NTP correction).
        let a = ReanchorRecord(wallEpoch: 1_000_000.0, uptime: 5_000.0)
        let b = ReanchorRecord(wallEpoch: 1_003_630.0, uptime: 5_030.0) // +3630 wall, +30 uptime
        #expect(ClockSync.classifyReanchorInterval(from: a, to: b) == .wallStep(seconds: 3_600.0))
    }

    @Test("wall step backward is reported with a negative magnitude")
    func classifyWallStepBackward() {
        // Wall goes BACK 30 s while uptime advances +30 s → signed step of −60 s.
        let a = ReanchorRecord(wallEpoch: 1_000_000.0, uptime: 5_000.0)
        let b = ReanchorRecord(wallEpoch: 999_970.0, uptime: 5_030.0)
        #expect(ClockSync.classifyReanchorInterval(from: a, to: b) == .wallStep(seconds: -60.0))
    }

    @Test("delivery gap: both axes jump together because records stalled")
    func classifyDeliveryGap() {
        // App suspended ~5 min: wall and uptime both advance ~300 s with no divergence,
        // but the record cadence far exceeds nominal → a gap to mask, not a clock step.
        let a = ReanchorRecord(wallEpoch: 1_000_000.0, uptime: 5_000.0)
        let b = ReanchorRecord(wallEpoch: 1_000_300.0, uptime: 5_300.0)
        #expect(ClockSync.classifyReanchorInterval(from: a, to: b) == .deliveryGap(seconds: 300.0))
    }

    @Test("a wall step is not misread as a gap even when the interval is long")
    func wallStepDominatesOverGap() {
        // Long interval AND a divergence: the divergence (wall step) is the correct diagnosis,
        // because session time / laps live on the uptime axis and are unaffected.
        let a = ReanchorRecord(wallEpoch: 1_000_000.0, uptime: 5_000.0)
        let b = ReanchorRecord(wallEpoch: 1_004_300.0, uptime: 5_300.0) // +4300 wall, +300 uptime
        #expect(ClockSync.classifyReanchorInterval(from: a, to: b) == .wallStep(seconds: 4_000.0))
    }
}
