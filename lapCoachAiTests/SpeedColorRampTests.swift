// SpeedColorRampTests.swift
// LapCoachAI - SP2 · Pure tests for the speed→bucket quantizer and slow→fast color ramp.
// Pins: monotonic non-decreasing buckets, clamped at both ends, speed 0 → 0,
// speed ≥ vMax → buckets-1, full bucket range respected, degenerate inputs → 0,
// and a deterministic/clamped color ramp with distinct slow vs fast ends.

import Testing
import SwiftUI
@testable import lapCoachAi

@Suite struct SpeedColorRampTests {

    // MARK: - bucket quantization

    @Test func speedZeroIsSlowestBucket() {
        #expect(SpeedColorRamp.bucket(speed: 0, vMax: 70) == 0)
    }

    @Test func speedAtOrAboveVMaxIsFastestBucket() {
        #expect(SpeedColorRamp.bucket(speed: 70, vMax: 70) == 6)     // == vMax clamps up
        #expect(SpeedColorRamp.bucket(speed: 120, vMax: 70) == 6)    // > vMax clamps up
    }

    @Test func negativeSpeedClampsToSlowest() {
        #expect(SpeedColorRamp.bucket(speed: -5, vMax: 70) == 0)
    }

    @Test func bucketsAreMonotonicAndSpanTheFullRange() {
        // Sweep [0, vMax] at 0.5 m/s: index must be non-decreasing and stay in 0..<buckets.
        let vMax = 70.0
        let buckets = 7
        var previous = 0
        for step in 0...140 {
            let speed = Double(step) * 0.5
            let b = SpeedColorRamp.bucket(speed: speed, vMax: vMax, buckets: buckets)
            #expect(b >= previous)                 // monotonic non-decreasing
            #expect(b >= 0 && b < buckets)         // always in range
            previous = b
        }
        // The sweep actually reaches both ends.
        #expect(SpeedColorRamp.bucket(speed: 0, vMax: vMax, buckets: buckets) == 0)
        #expect(SpeedColorRamp.bucket(speed: vMax, vMax: vMax, buckets: buckets) == buckets - 1)
    }

    @Test func customBucketCountRespectsRange() {
        let buckets = 5
        for step in 0...100 {
            let b = SpeedColorRamp.bucket(speed: Double(step), vMax: 50, buckets: buckets)
            #expect(b >= 0 && b < buckets)
        }
        #expect(SpeedColorRamp.bucket(speed: 0, vMax: 50, buckets: buckets) == 0)
        #expect(SpeedColorRamp.bucket(speed: 50, vMax: 50, buckets: buckets) == 4)
    }

    @Test func degenerateInputsCollapseToBucketZero() {
        #expect(SpeedColorRamp.bucket(speed: 10, vMax: 0) == 0)     // vMax ≤ 0
        #expect(SpeedColorRamp.bucket(speed: 10, vMax: -1) == 0)
        #expect(SpeedColorRamp.bucket(speed: 10, vMax: 70, buckets: 1) == 0)  // buckets ≤ 1
    }

    // MARK: - color ramp

    @Test func colorIsDeterministicForABucket() {
        #expect(SpeedColorRamp.color(bucket: 3) == SpeedColorRamp.color(bucket: 3))
    }

    @Test func colorClampsOutOfRangeBucketsToEndpoints() {
        #expect(SpeedColorRamp.color(bucket: -4, buckets: 7) == SpeedColorRamp.color(bucket: 0, buckets: 7))
        #expect(SpeedColorRamp.color(bucket: 99, buckets: 7) == SpeedColorRamp.color(bucket: 6, buckets: 7))
    }

    @Test func slowAndFastEndsAreDistinctColors() {
        #expect(SpeedColorRamp.color(bucket: 0, buckets: 7) != SpeedColorRamp.color(bucket: 6, buckets: 7))
    }

    @Test func rampProducesOneColorPerBucketWithoutCrashing() {
        let buckets = 7
        let ramp = (0..<buckets).map { SpeedColorRamp.color(bucket: $0, buckets: buckets) }
        #expect(ramp.count == buckets)
    }
}
