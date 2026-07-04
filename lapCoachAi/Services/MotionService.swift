//
//  MotionService.swift
//  lapCoachAi
//
//  100 Hz CoreMotion DeviceMotion capture. See design spec §6.3.
//

import Foundation
import CoreMotion
import UIKit

/// Near-sensor-limit threshold in g. iPhone accelerometers saturate around ±8 g; a
/// `userAcceleration` axis at/above this is counted as clipped so downstream can
/// distrust that window (spec §6.3 quality metrics).
let motionClipThresholdG: Float = 7.5

/// Pure, unit-testable quality math for one motion batch. `vibrationRMS` is the RMS
/// of the DC-removed `userAccel` magnitude — an AC/vibration-energy proxy for mount
/// quality (spec §5.2 quality record): a steady signal yields ~0, a vibrating one
/// grows with amplitude. `clipCount` is the number of samples with any axis at/above
/// the sensor limit. `t` is the batch's first sample time (the record's `firstT`).
func computeQuality(samples: [MotionSample], backgrounded: Bool, thermal: UInt8) -> QualityRecord {
    guard !samples.isEmpty else {
        return QualityRecord(t: 0, vibrationRMS: 0, clipCount: 0,
                             backgrounded: backgrounded, thermalState: thermal)
    }

    let magnitudes: [Float] = samples.map { sample in
        let v = sample.userAccel
        return (v.x * v.x + v.y * v.y + v.z * v.z).squareRoot()
    }
    let mean = magnitudes.reduce(0, +) / Float(magnitudes.count)
    let sumSquares = magnitudes.reduce(Float(0)) { acc, m in
        let d = m - mean
        return acc + d * d
    }
    let vibrationRMS = (sumSquares / Float(magnitudes.count)).squareRoot()

    var clips = 0
    for sample in samples {
        let v = sample.userAccel
        if abs(v.x) >= motionClipThresholdG
            || abs(v.y) >= motionClipThresholdG
            || abs(v.z) >= motionClipThresholdG {
            clips += 1
        }
    }

    return QualityRecord(
        t: samples[0].t,
        vibrationRMS: vibrationRMS,
        clipCount: UInt16(clamping: clips),
        backgrounded: backgrounded,
        thermalState: thermal
    )
}
