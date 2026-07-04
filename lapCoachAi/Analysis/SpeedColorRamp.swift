// SpeedColorRamp.swift
// LapCoachAI - SP2 · Pure speed→bucket quantizer and slow→fast color ramp for the
// speed-colored racing line. Bucketing lets adjacent same-speed fixes RLE-coalesce into
// one MapPolyline run (spec §5.6 / §4.1). Colors follow the dataviz sequential-palette
// guidance (cool→warm, blue→red); the quantization/clamp math is what the tests pin.

import SwiftUI

/// Maps a GPS speed (m/s) onto one of `buckets` quantized levels and a SwiftUI `Color`
/// on a slow→fast ramp. Pure and non-isolated: safe to call while building lap geometry.
enum SpeedColorRamp {

    /// Quantize `speed` in `[0, vMax]` to an index `0..<buckets` (0 = slowest, `buckets-1` = fastest).
    /// Speeds `< 0` clamp to `0`; speeds `>= vMax` clamp to `buckets - 1`. Degenerate inputs
    /// (`buckets <= 1` or `vMax <= 0`) collapse to bucket `0`.
    static func bucket(speed: Double, vMax: Double, buckets: Int = 7) -> Int {
        guard buckets > 1, vMax > 0 else { return 0 }
        let clamped = min(max(speed, 0), vMax)         // speed ∈ [0, vMax]
        let fraction = clamped / vMax                  // ∈ [0, 1]
        let index = Int(fraction * Double(buckets))    // ∈ [0, buckets]  (== buckets only when fraction == 1)
        return min(max(index, 0), buckets - 1)
    }

    /// Slow→fast color for a quantized `bucket`: a sequential cool→warm ramp
    /// (blue → green → yellow → red) via linear hue interpolation. Out-of-range buckets
    /// clamp to the endpoints. Deterministic for a given `(bucket, buckets)`.
    static func color(bucket: Int, buckets: Int = 7) -> Color {
        guard buckets > 1 else {
            return Color(hue: 0, saturation: 0.85, brightness: 0.90)   // single bucket → warm end
        }
        let clamped = min(max(bucket, 0), buckets - 1)
        let fraction = Double(clamped) / Double(buckets - 1)           // 0 (slow) … 1 (fast)
        let hue = (1.0 - fraction) * 0.66                              // 0.66 blue → 0.0 red
        return Color(hue: hue, saturation: 0.85, brightness: 0.90)
    }
}
