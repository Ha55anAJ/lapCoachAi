// VehicleDynamics.swift
// LapCoachAI (SP3b) — per-sample vehicle G on the common station. Longitudinal from GPS Doppler
// d(v)/dt (drift-free; invalid-speed samples are gaps), lateral from v·(rotationRate·gravity)
// (centripetal, gravity-only quaternion), vertical bumps separated. Spec §5.2.

import Foundation
import simd

enum GConfidence: Equatable { case ok, low }

struct DynSample: Equatable {
    var t: SessionTime
    var s: Double
    var lonG: Double?
    var latG: Double
    var combinedG: Double?
    var vertG: Double
    var confidence: GConfidence
}

enum VehicleDynamics {

    static let g0 = 9.80665

    static func compute(_ aligned: [AlignedMotion], straightYawThresholdG: Double = 0.15,
                        lowpassTau: Double = 0.1, minValidSpeedRun: Int = 3) -> [DynSample] {
        let n = aligned.count
        guard n > 0 else { return [] }

        // Valid-speed run length ending at each index (for the gap guard around invalid Doppler).
        var validRun = [Int](repeating: 0, count: n)
        for i in 0..<n { validRun[i] = aligned[i].vGps >= 0 ? (i > 0 ? validRun[i - 1] + 1 : 1) : 0 }

        var out = [DynSample](repeating: DynSample(t: 0, s: 0, lonG: nil, latG: 0, combinedG: nil,
                                                   vertG: 0, confidence: .low), count: n)
        // Raw per-sample lat/vert + longitudinal (nil across gaps), then low-pass lat/vert.
        var lonRaw = [Double?](repeating: nil, count: n)
        var latRaw = [Double](repeating: 0, count: n)
        var vertRaw = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let a = aligned[i]
            let gUnit = simd_normalize(a.gravity)
            vertRaw[i] = Double(simd_dot(a.userAccel, gUnit))
            let omegaVert = Double(simd_dot(a.rotationRate, gUnit))
            latRaw[i] = a.vGps >= 0 ? (a.vGps * omegaVert) / g0 : 0

            // Longitudinal from a symmetric GPS-speed derivative, skipping invalid neighbours.
            if i > 0, i < n - 1, aligned[i - 1].vGps >= 0, aligned[i + 1].vGps >= 0, a.vGps >= 0 {
                let dt = aligned[i + 1].t - aligned[i - 1].t
                if dt > 0 { lonRaw[i] = ((aligned[i + 1].vGps - aligned[i - 1].vGps) / dt) / g0 }
            }
        }

        // Exponential low-pass (forward is enough for τ≈0.1 s at 100 Hz).
        func lowpass(_ v: [Double]) -> [Double] {
            var o = v
            for i in 1..<n {
                let dt = max(aligned[i].t - aligned[i - 1].t, 0)
                let al = 1 - exp(-dt / lowpassTau)
                o[i] = o[i - 1] + al * (v[i] - o[i - 1])
            }
            return o
        }
        let latF = lowpass(latRaw)
        let vertF = lowpass(vertRaw)

        for i in 0..<n {
            let coupledConfident = validRun[i] >= minValidSpeedRun && aligned[i].vGps >= 0
            let lon = coupledConfident ? lonRaw[i] : nil
            let combined: Double? = lon.map { ($0 * $0 + latF[i] * latF[i]).squareRoot() }
            out[i] = DynSample(t: aligned[i].t, s: aligned[i].s,
                               lonG: lon, latG: latF[i], combinedG: combined, vertG: vertF[i],
                               confidence: coupledConfident ? .ok : .low)
        }
        return out
    }
}
