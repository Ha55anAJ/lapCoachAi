// MotionSlice.swift
// LapCoachAI (SP3b) — device-frame gravity from the attitude quaternion (slowly varying, to reject
// the tilt-leak under sustained lateral G), and alignment of 100 Hz motion onto the common station
// with interpolated GPS speed & course. Spec §4.2 / §5.1.

import Foundation
import simd
import CoreLocation

struct AlignedMotion: Equatable {
    var t: SessionTime
    var s: Double
    var userAccel: SIMD3<Float>
    var rotationRate: SIMD3<Float>
    var gravity: SIMD3<Float>
    var vGps: Double        // <0 => invalid (no Doppler); carried through, gapped downstream
    var course: Double      // deg, <0 => invalid
}

enum MotionSlice {

    /// Active rotation of `v` by quaternion `q` (lane0=w, x, y, z).
    static func rotate(_ v: SIMD3<Float>, by q: SIMD4<Float>) -> SIMD3<Float> {
        let u = SIMD3<Float>(q[1], q[2], q[3])
        let w = q[0]
        let t = 2 * simd_cross(u, v)
        return v + w * t + simd_cross(u, t)
    }

    /// World-down (reference −Z in `.xArbitraryZVertical`) expressed in the device frame.
    static func gravityUnit(_ attitude: SIMD4<Float>) -> SIMD3<Float> {
        rotate(SIMD3<Float>(0, 0, -1), by: attitude)
    }

    /// Per-sample gravity direction, exponentially low-passed over ~`tau` s (a rigidly-mounted phone on
    /// flat ground has a near-constant device→gravity direction; this rejects the transient tilt-leak).
    static func smoothedGravity(_ samples: [MotionSample], tau: Double = 3.0) -> [SIMD3<Float>] {
        guard !samples.isEmpty else { return [] }
        var out = [SIMD3<Float>](repeating: .zero, count: samples.count)
        var g = gravityUnit(samples[0].attitude)
        out[0] = simd_normalize(g)
        for i in 1..<samples.count {
            let dt = max(samples[i].t - samples[i - 1].t, 0)
            let alpha = Float(1 - exp(-dt / tau))            // EMA weight for the new sample
            g = simd_normalize(g + alpha * (gravityUnit(samples[i].attitude) - g))
            out[i] = g
        }
        return out
    }

    /// Align each motion sample to the common station `s`, GPS speed, and course by interpolation on `t`.
    static func align(motion: [MotionSample], projected: [AlongTrack.ProjectedFix], gps: [GPSSample]) -> [AlignedMotion] {
        guard !motion.isEmpty else { return [] }
        let gravity = smoothedGravity(motion)
        return motion.enumerated().map { (i, m) in
            AlignedMotion(t: m.t,
                          s: interp(m.t, xs: projected.map { $0.t }, ys: projected.map { $0.s }),
                          userAccel: m.userAccel, rotationRate: m.rotationRate, gravity: gravity[i],
                          vGps: interpSpeed(m.t, gps),
                          course: interp(m.t, xs: gps.map { $0.t }, ys: gps.map { $0.course }))
        }
    }

    // MARK: - Interpolation

    /// Linear interpolation of `ys` sampled at `xs` (ascending) at `x`, clamped to the ends.
    private static func interp(_ x: Double, xs: [Double], ys: [Double]) -> Double {
        guard let first = xs.first, let last = xs.last, !ys.isEmpty else { return 0 }
        if x <= first { return ys.first! }
        if x >= last { return ys.last! }
        for i in 1..<xs.count where xs[i] >= x {
            let f = (x - xs[i - 1]) / (xs[i] - xs[i - 1])
            return ys[i - 1] + (ys[i] - ys[i - 1]) * f
        }
        return ys.last!
    }

    /// Speed interpolation that treats `speed < 0` (invalid Doppler) as a gap: if either bracketing
    /// GPS sample is invalid, the result is invalid (-1), never a value interpolated through the sentinel.
    private static func interpSpeed(_ x: Double, _ gps: [GPSSample]) -> Double {
        guard let first = gps.first, let last = gps.last else { return -1 }
        if x <= first.t { return first.speed }
        if x >= last.t { return last.speed }
        for i in 1..<gps.count where gps[i].t >= x {
            let a = gps[i - 1], b = gps[i]
            if a.speed < 0 || b.speed < 0 { return -1 }
            let f = (x - a.t) / (b.t - a.t)
            return a.speed + (b.speed - a.speed) * f
        }
        return last.speed
    }
}
