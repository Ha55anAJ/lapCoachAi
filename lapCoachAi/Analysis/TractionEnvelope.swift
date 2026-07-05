// TractionEnvelope.swift
// LapCoachAI (SP3b) — grip limit fit from the OUTER BOUNDARY of the combined (lonG,latG) cloud,
// binned by G direction so the trail-brake (combined) boundary comes from real co-occurring samples,
// not from multiplying independent per-axis maxima. Coverage-gated. Spec §5.5.

import Foundation

struct TractionFit: Equatable { var binLimits: [Double]; var binCount: Int; var covered: Bool }

enum TractionEnvelope {

    static func fit(_ dyn: [DynSample], bins: Int = 16, percentile: Double = 0.9,
                    minCoveredBins: Int = 6, minSamplesPerBin: Int = 3) -> TractionFit {
        var buckets = [[Double]](repeating: [], count: bins)
        for d in dyn {
            guard d.confidence == .ok, let lon = d.lonG else { continue }
            let mag = (lon * lon + d.latG * d.latG).squareRoot()
            guard mag > 1e-6 else { continue }
            buckets[binIndex(lon: lon, lat: d.latG, bins: bins)].append(mag)
        }
        var limits = [Double](repeating: 0, count: bins)
        var populated = 0
        for i in 0..<bins {
            let vals = buckets[i].sorted()
            if vals.count >= minSamplesPerBin {
                limits[i] = vals[min(vals.count - 1, Int(percentile * Double(vals.count - 1)))]
                populated += 1
            }
        }
        // Fill empty bins by neighbour interpolation so the boundary is closed (only if covered).
        let covered = populated >= minCoveredBins
        if covered { limits = fillEmpty(limits) }
        return TractionFit(binLimits: limits, binCount: bins, covered: covered)
    }

    static func gripUsage(lonG: Double, latG: Double, fit: TractionFit) -> Double? {
        guard fit.covered else { return nil }
        let mag = (lonG * lonG + latG * latG).squareRoot()
        let limit = fit.binLimits[binIndex(lon: lonG, lat: latG, bins: fit.binCount)]
        guard limit > 1e-6 else { return nil }
        return mag / limit
    }

    // MARK: - Helpers

    private static func binIndex(lon: Double, lat: Double, bins: Int) -> Int {
        var a = atan2(lat, lon)                 // [-π, π]
        if a < 0 { a += 2 * .pi }
        return min(bins - 1, Int(a / (2 * .pi) * Double(bins)))
    }

    private static func fillEmpty(_ limits: [Double]) -> [Double] {
        let n = limits.count
        var out = limits
        for i in 0..<n where out[i] == 0 {
            var back = i, fwd = i
            for k in 1...n where limits[(i - k + n) % n] > 0 { back = (i - k + n) % n; break }
            for k in 1...n where limits[(i + k) % n] > 0 { fwd = (i + k) % n; break }
            out[i] = (limits[back] + limits[fwd]) / 2
        }
        return out
    }
}
