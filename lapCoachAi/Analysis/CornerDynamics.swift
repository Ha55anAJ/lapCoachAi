// CornerDynamics.swift
// LapCoachAI (SP3b) — per-corner rollup: entry/apex G, peak lateral G, braking, and grip-used/left at
// the limiting phase (the peak-combinedG station within the corner span). Spec §5.6.

import Foundation

struct CornerDynamics: Equatable {
    var cornerIndex: Int
    var entryLonG: Double?
    var apexLatG: Double
    var peakLatG: Double
    var braking: Braking?
    var peakGripUsage: Double?
    var gripLeft: Double?
    var confidence: GConfidence
}

enum CornerDynamicsBuilder {

    static func build(corners: [Corner], dyn: [DynSample], braking: [Braking?], fit: TractionFit) -> [CornerDynamics] {
        corners.enumerated().map { (i, c) in
            let span = dyn.filter { $0.s >= c.entryS && $0.s <= c.exitS }
            let apexLatG = span.min(by: { abs($0.s - c.apexS) < abs($1.s - c.apexS) })?.latG ?? 0
            let peakLatG = span.map { abs($0.latG) }.max() ?? 0
            let entryLonG = span.min(by: { abs($0.s - c.entryS) < abs($1.s - c.entryS) })?.lonG

            // Limiting phase = the peak-combinedG station in the span.
            let limiting = span.filter { $0.combinedG != nil }
                               .max(by: { ($0.combinedG ?? 0) < ($1.combinedG ?? 0) })
            var usage: Double?
            if let lp = limiting, lp.confidence == .ok, let lon = lp.lonG {
                usage = TractionEnvelope.gripUsage(lonG: lon, latG: lp.latG, fit: fit)
            }
            let conf: GConfidence = span.contains { $0.confidence == .low } ? .low : .ok
            return CornerDynamics(cornerIndex: c.index, entryLonG: entryLonG, apexLatG: apexLatG,
                                  peakLatG: peakLatG, braking: i < braking.count ? braking[i] : nil,
                                  peakGripUsage: usage, gripLeft: usage.map { 1 - $0 }, confidence: conf)
        }
    }
}
