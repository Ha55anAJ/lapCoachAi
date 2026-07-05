// CouplingCheck.swift
// LapCoachAI (SP3b) — verifies the phone is rigidly coupled on flat ground by cross-checking two
// independent lateral-G estimates: v·ω_vert (gyro) vs v²/R (GPS curvature). Sustained disagreement ⇒
// not coupled, or banked/leaning ⇒ low confidence. Spec §4.3 / §5.4.

import Foundation

struct CouplingResult: Equatable { var confidence: GConfidence; var checkedCorners: Int; var disagreeing: Int }

enum CouplingCheck {

    static func evaluate(dyn: [DynSample], corners: [Corner], apexSpeed: (Corner) -> Double?,
                         noiseBandG: Double = 0.15, maxDisagreeFraction: Double = 0.5) -> CouplingResult {
        var checked = 0, disagree = 0
        for c in corners {
            guard let r = c.apexRadius, r > 0, let v = apexSpeed(c), v > 0 else { continue }
            guard let latGyro = nearestLatG(dyn, s: c.apexS) else { continue }
            checked += 1
            let latGps = (v * v / r) / VehicleDynamics.g0
            if abs(abs(latGyro) - latGps) > noiseBandG { disagree += 1 }
        }
        let low = checked > 0 && Double(disagree) / Double(checked) > maxDisagreeFraction
        return CouplingResult(confidence: low ? .low : .ok, checkedCorners: checked, disagreeing: disagree)
    }

    private static func nearestLatG(_ dyn: [DynSample], s: Double) -> Double? {
        dyn.min(by: { abs($0.s - s) < abs($1.s - s) })?.latG
    }
}
