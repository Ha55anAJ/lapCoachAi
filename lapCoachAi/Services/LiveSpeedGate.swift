// LiveSpeedGate.swift
// LapCoachAI — display-only gate for the live HUD speed. Raw GPS speed jitters 0.5–2 m/s at a
// standstill (and worse indoors), which reads as "moving 5 km/h while parked". A speed below the
// stationary noise floor — or below its own reported 1σ uncertainty — is indistinguishable from
// zero, so the HUD shows 0. Recorded telemetry is untouched (analysis sees the raw stream).

import Foundation

enum LiveSpeedGate {
    /// Stationary noise floor, m/s (≈ 3.6 km/h — below a walking pace, GPS can't tell).
    static let noiseFloor = 1.0

    /// - Parameters:
    ///   - speed: reported GPS speed, m/s (< 0 = invalid).
    ///   - accuracy: reported 1σ speed accuracy, m/s (≤ 0 = unknown).
    /// - Returns: the speed to display, m/s (0 when indistinguishable from stationary).
    static func displaySpeed(_ speed: Double, accuracy: Double) -> Double {
        guard speed >= noiseFloor else { return 0 }
        if accuracy > 0 && speed < accuracy { return 0 }   // smaller than its own uncertainty
        return speed
    }
}
