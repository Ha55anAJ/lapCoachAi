// CornerDetector.swift
// LapCoachAI (SP3a) — segment the reference lap into corners from GPS course-curvature.
// κ(s) = Δψ/Δs on the shared along-track station; Schmitt-trigger threshold with an
// epoch-based merge; apex = min-speed (geometric max-|κ| fallback). Spec §5.2 / §4.4.

import Foundation

enum CornerSide: Equatable { case left, right }
enum RadiusConfidence: Equatable { case ok, low }
enum CornerResolution: Equatable { case ok, insufficient }

struct Corner: Equatable {
    var index: Int
    var side: CornerSide
    var entryS: Double
    var apexS: Double
    var exitS: Double
    var apexRadius: Double?
    var minSpeed: Double
    var minSpeedS: Double
    var radiusConfidence: RadiusConfidence
    var resolution: CornerResolution
}

enum CornerDetector {

    static func detect(fixes: [GPSSample], stations: [Double],
                       kappaMin: Double = 1.0 / 100, exitFactor: Double = 0.6,
                       mergeGapEpochs: Int = 2, minEpochs: Int = 3,
                       courseAccuracyLimit: Double = 15) -> [Corner] {
        let n = min(fixes.count, stations.count)
        guard n >= 3 else { return [] }

        // 1. Heading ψ per fix: course when usable, else path bearing from neighbours. Track fallback.
        var psi = [Double](repeating: 0, count: n)
        var usedFallback = [Bool](repeating: false, count: n)
        for i in 0..<n {
            let f = fixes[i]
            if f.course >= 0 && f.courseAccuracy <= courseAccuracyLimit {
                psi[i] = f.course
            } else {
                let a = fixes[max(i - 1, 0)], b = fixes[min(i + 1, n - 1)]
                let east = (b.longitude - a.longitude) * cos((a.latitude + b.latitude) / 2 * .pi / 180)
                psi[i] = GateGeometry.bearing(east: east, north: b.latitude - a.latitude)
                usedFallback[i] = true
            }
        }
        // Unwrap to a continuous angle.
        for i in 1..<n {
            var d = psi[i] - psi[i - 1]
            while d > 180 { d -= 360 }
            while d < -180 { d += 360 }
            psi[i] = psi[i - 1] + d
        }

        // 2. Curvature κ[i] at fix i (i≥1): Δψ/Δs, courseAccuracy-weighted, then 3-point smoothed.
        var kappa = [Double](repeating: 0, count: n)
        for i in 1..<n {
            let ds = stations[i] - stations[i - 1]
            // κ in rad/m: Δψ is in degrees (course/bearing), so convert before dividing by Δs,
            // otherwise 1/κ is off by 180/π (~57×). kappaMin = 1/100 is therefore also rad/m.
            // Require ds > 0 (not abs): a backward-jitter station on real projected data would
            // otherwise flip κ's sign and mislabel the corner's side — treat it as zero curvature.
            kappa[i] = ds > 0.5 ? (psi[i] - psi[i - 1]) * .pi / 180 / ds : 0
        }
        var ks = kappa
        for i in 1..<(n - 1) { ks[i] = (kappa[i - 1] + 2 * kappa[i] + kappa[i + 1]) / 4 }

        // 3. Schmitt-trigger spans: enter at |κ|≥kappaMin, exit at |κ|<kappaMin·exitFactor.
        var spans: [(lo: Int, hi: Int)] = []
        var inCorner = false
        var lo = 0
        for i in 0..<n {
            let mag = abs(ks[i])
            if !inCorner, mag >= kappaMin { inCorner = true; lo = i }
            else if inCorner, mag < kappaMin * exitFactor { spans.append((lo, i - 1)); inCorner = false }
        }
        if inCorner { spans.append((lo, n - 1)) }

        // 4. Merge spans separated by ≤ mergeGapEpochs sub-threshold epochs (an ess/double-apex).
        var merged: [(lo: Int, hi: Int)] = []
        for span in spans {
            if let last = merged.last, span.lo - last.hi - 1 <= mergeGapEpochs {
                merged[merged.count - 1] = (last.lo, span.hi)
            } else {
                merged.append(span)
            }
        }

        // 5. Build each Corner.
        var corners: [Corner] = []
        for (idx, span) in merged.enumerated() {
            let loI = span.lo, hiI = span.hi
            let epochs = hiI - loI                                   // usable curvature epochs
            let side: CornerSide = (ks[loI...hiI].reduce(0, +) >= 0) ? .right : .left

            // Min speed (valid speeds only) → primary apex.
            var minSpeed = Double.greatestFiniteMagnitude
            var minSpeedIdx = loI
            for i in loI...hiI where fixes[i].speed >= 0 && fixes[i].speed < minSpeed {
                minSpeed = fixes[i].speed; minSpeedIdx = i
            }
            if minSpeed == .greatestFiniteMagnitude { minSpeed = 0; minSpeedIdx = loI }

            // Geometric apex = max |κ| station.
            var maxK = 0.0, maxKIdx = loI
            for i in loI...hiI where abs(ks[i]) > maxK { maxK = abs(ks[i]); maxKIdx = i }

            // Apex fallback: if the min-speed dip is shallow vs the span's edge speeds, use geometry.
            let edgeSpeed = max(fixes[loI].speed, fixes[hiI].speed)
            let prominence = edgeSpeed - minSpeed
            let apexIdx = prominence < 0.5 ? maxKIdx : minSpeedIdx    // 0.5 m/s ≈ speed noise floor

            let resolution: CornerResolution = epochs >= (minEpochs - 1) ? .ok : .insufficient
            let apexRadius: Double? = (resolution == .ok && maxK > 0) ? 1 / maxK : nil

            let fallbackCount = (loI...hiI).reduce(0) { $0 + (usedFallback[$1] ? 1 : 0) }
            let confidence: RadiusConfidence = fallbackCount * 2 > epochs + 1 ? .low : .ok

            corners.append(Corner(index: idx, side: side,
                                  entryS: stations[loI], apexS: stations[apexIdx], exitS: stations[hiI],
                                  apexRadius: apexRadius, minSpeed: minSpeed, minSpeedS: stations[minSpeedIdx],
                                  radiusConfidence: confidence, resolution: resolution))
        }
        return corners
    }
}
