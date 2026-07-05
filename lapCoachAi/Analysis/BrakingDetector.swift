// BrakingDetector.swift
// LapCoachAI (SP3b) — per-corner deceleration onset from longitudinal G. Threshold is a fraction of
// the corner's own peak decel (per-vehicle-relative), with hysteresis tolerating a brief throttle
// blip so a legitimate brake is not split. "Deceleration onset," not "brake point." Spec §5.3.

import Foundation

struct Braking: Equatable {
    var cornerIndex: Int
    var onsetS: Double
    var peakDecelG: Double
    var peakDecelS: Double
    var brakeDurationS: Double
    var confidence: GConfidence
}

enum BrakingDetector {

    static func detect(dyn: [DynSample], corners: [Corner], lookbackMeters: Double = 150,
                       onsetFractionOfPeak: Double = 0.1, minPeakG: Double = 0.1) -> [Braking?] {
        corners.map { c in
            let lo = c.apexS - lookbackMeters
            let zone = dyn.filter { $0.s >= lo && $0.s <= c.apexS && $0.lonG != nil }
            guard zone.count >= 3 else { return nil }

            // Peak deceleration (most-negative lonG).
            guard let peak = zone.min(by: { ($0.lonG ?? 0) < ($1.lonG ?? 0) }),
                  let peakG = peak.lonG, peakG <= -minPeakG else { return nil }

            let onsetThreshold = onsetFractionOfPeak * peakG      // negative
            // First station (forward) that drops below the threshold and stays braking to the peak,
            // tolerating a short positive excursion (hysteresis by requiring a sustained run).
            var onsetS: Double?
            var braking = false
            var positiveRun = 0
            for s in zone {
                let lon = s.lonG ?? 0
                if !braking {
                    if lon <= onsetThreshold { braking = true; onsetS = s.s; positiveRun = 0 }
                } else if lon > 0 {
                    positiveRun += 1
                    if positiveRun > 4 { braking = false; onsetS = nil }   // truly back on power → reset
                } else {
                    positiveRun = 0
                }
                if s.s >= peak.s { break }
            }
            guard let onset = onsetS else { return nil }

            let confidence: GConfidence = zone.allSatisfy { $0.confidence == .ok } ? .ok : .low
            return Braking(cornerIndex: c.index, onsetS: onset, peakDecelG: peakG,
                           peakDecelS: peak.s, brakeDurationS: peak.s - onset, confidence: confidence)
        }
    }
}
