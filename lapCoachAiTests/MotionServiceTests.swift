//
//  MotionServiceTests.swift
//  lapCoachAiTests
//

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct MotionServiceTests {

    private func sample(t: SessionTime, accel: SIMD3<Float>) -> MotionSample {
        MotionSample(t: t,
                     userAccel: accel,
                     rotationRate: SIMD3<Float>(0, 0, 0),
                     attitude: SIMD4<Float>(1, 0, 0, 0))
    }

    @Test func steadySignalHasNearZeroVibration() {
        let samples = (0..<10).map { i in
            sample(t: SessionTime(i) * 0.01, accel: SIMD3<Float>(0.2, 0, 0))
        }
        let q = computeQuality(samples: samples, backgrounded: false, thermal: 0)
        #expect(q.vibrationRMS < 1e-4)
    }

    @Test func vibrationRMSGrowsWithAmplitude() {
        func alternating(_ a: Float, _ b: Float) -> [MotionSample] {
            (0..<10).map { i in
                sample(t: SessionTime(i) * 0.01,
                       accel: SIMD3<Float>(i % 2 == 0 ? a : b, 0, 0))
            }
        }
        // quiet alternates about mean 0.2 by ±0.1 → RMS 0.1; loud about 0.3 by ±0.2 → RMS 0.2.
        let quiet = computeQuality(samples: alternating(0.1, 0.3), backgrounded: false, thermal: 0)
        let loud  = computeQuality(samples: alternating(0.1, 0.5), backgrounded: false, thermal: 0)
        #expect(abs(quiet.vibrationRMS - 0.1) < 1e-4)
        #expect(abs(loud.vibrationRMS - 0.2) < 1e-4)
        #expect(loud.vibrationRMS > quiet.vibrationRMS)
    }

    @Test func clipCountCountsNearLimitSamples() {
        var samples: [MotionSample] = []
        samples.append(sample(t: 0.00, accel: SIMD3<Float>(8.0, 0, 0)))   // clipped (x ≥ 7.5)
        samples.append(sample(t: 0.01, accel: SIMD3<Float>(0.1, 0, 0)))   // fine
        samples.append(sample(t: 0.02, accel: SIMD3<Float>(0, -9.0, 0)))  // clipped (|y| ≥ 7.5)
        samples.append(sample(t: 0.03, accel: SIMD3<Float>(0, 0, 7.5)))   // clipped (z == 7.5)
        for i in 4..<10 {
            samples.append(sample(t: SessionTime(i) * 0.01, accel: SIMD3<Float>(0.1, 0.1, 0.1)))
        }
        let q = computeQuality(samples: samples, backgrounded: false, thermal: 0)
        #expect(q.clipCount == 3)
    }

    @Test func passesThroughMetadataAndFirstSampleTime() {
        let samples = [
            sample(t: 4.2, accel: SIMD3<Float>(0.1, 0, 0)),
            sample(t: 4.3, accel: SIMD3<Float>(0.1, 0, 0)),
        ]
        let q = computeQuality(samples: samples, backgrounded: true, thermal: 2)
        #expect(q.t == 4.2)
        #expect(q.backgrounded == true)
        #expect(q.thermalState == 2)
    }

    @Test func emptyBatchReturnsZeroedMetrics() {
        let q = computeQuality(samples: [], backgrounded: false, thermal: 1)
        #expect(q.vibrationRMS == 0)
        #expect(q.clipCount == 0)
        #expect(q.thermalState == 1)
    }
}
