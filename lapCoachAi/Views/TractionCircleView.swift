// TractionCircleView.swift
// LapCoachAI (SP3b) — G-G traction diagram: the session's (latG, lonG) cloud with the fitted grip
// envelope. TractionCircleModel (pure) builds the plot data; the view draws it. Spec §6.

import SwiftUI
import Charts

struct GGPoint: Equatable { let lat: Double; let lon: Double }

enum TractionCircleModel {
    static func cloud(_ dyn: [DynSample], maxPoints: Int = 400) -> [GGPoint] {
        let pts = dyn.compactMap { d -> GGPoint? in
            guard let lon = d.lonG else { return nil }
            return GGPoint(lat: d.latG, lon: lon)
        }
        guard pts.count > maxPoints else { return pts }
        let stride = Int((Double(pts.count) / Double(maxPoints)).rounded(.up))
        return pts.enumerated().filter { $0.offset % stride == 0 }.map { $0.element }
    }

    static func envelopePolygon(_ fit: TractionFit) -> [GGPoint] {
        guard fit.covered, fit.binCount > 0 else { return [] }
        var poly: [GGPoint] = []
        for i in 0..<fit.binCount {
            let a = (Double(i) + 0.5) / Double(fit.binCount) * 2 * .pi
            let r = fit.binLimits[i]
            poly.append(GGPoint(lat: r * sin(a), lon: r * cos(a)))
        }
        if let first = poly.first { poly.append(first) }   // close the loop
        return poly
    }

    static func gripText(_ cd: CornerDynamics) -> String {
        guard let u = cd.peakGripUsage else { return "—" }
        return "\(Int((u * 100).rounded()))% used"
    }
}

struct TractionCircleView: View {
    let dyn: [DynSample]
    let fit: TractionFit?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("TRACTION (G-G)").font(.caption2).foregroundStyle(.secondary)
            let cloud = TractionCircleModel.cloud(dyn)
            if cloud.isEmpty {
                Text("No G data").font(.caption).foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(Array(cloud.enumerated()), id: \.offset) { _, p in
                        PointMark(x: .value("Lateral g", p.lat), y: .value("Longitudinal g", p.lon))
                            .symbolSize(8).foregroundStyle(.cyan.opacity(0.5))
                    }
                    if let fit {
                        ForEach(Array(TractionCircleModel.envelopePolygon(fit).enumerated()), id: \.offset) { _, p in
                            LineMark(x: .value("Lateral g", p.lat), y: .value("Longitudinal g", p.lon))
                                .foregroundStyle(.orange)
                        }
                    }
                }
                .chartXScale(domain: -1.5...1.5).chartYScale(domain: -1.5...1.5)
                .frame(height: 220)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
