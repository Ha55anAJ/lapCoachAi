// CoachingAnalyzer.swift
// LapCoachAI (SP4) — deterministic rules over SP3 outputs → ranked grounded findings. Spec §5.1.

import Foundation

enum CoachingAnalyzer {
    static func analyze(corners: [Corner], cornerDynamics: [CornerDynamics], cornerBests: [CornerBest],
                        perCornerDeltas: [Double], couplingConfidence: GConfidence,
                        minMinSpeedDeficit: Double = 0.5, minGripLeft: Double = 0.15,
                        minLossS: Double = 0.1, topN: Int = 5) -> [CoachingFinding] {
        var out: [CoachingFinding] = []
        for (i, c) in corners.enumerated() {
            let delta = i < perCornerDeltas.count ? perCornerDeltas[i] : 0
            let dyn = cornerDynamics.first { $0.cornerIndex == c.index }
            let best = cornerBests.first { $0.cornerIndex == c.index }
            let conf = dyn?.confidence ?? .ok
            let lost = max(delta, 0)

            if let best, best.bestMinSpeed - c.minSpeed > minMinSpeedDeficit {
                out.append(CoachingFinding(cornerIndex: c.index, kind: .lowMinSpeed, timeLostS: lost,
                    evidence: [Evidence(label: "min speed", value: (c.minSpeed * 3.6).rounded(), unit: "km/h"),
                               Evidence(label: "your best", value: (best.bestMinSpeed * 3.6).rounded(), unit: "km/h")],
                    confidence: conf))
            }
            if conf == .ok, let gl = dyn?.gripLeft, gl > minGripLeft {
                out.append(CoachingFinding(cornerIndex: c.index, kind: .gripUnused, timeLostS: lost,
                    evidence: [Evidence(label: "grip unused", value: (gl * 100).rounded(), unit: "%")], confidence: .ok))
            }
            if delta > minLossS {
                out.append(CoachingFinding(cornerIndex: c.index, kind: .biggestLoss, timeLostS: delta,
                    evidence: [Evidence(label: "time lost", value: (delta * 100).rounded() / 100, unit: "s")], confidence: conf))
            }
        }
        return Array(out.sorted { $0.timeLostS > $1.timeLostS }.prefix(topN))
    }
}
