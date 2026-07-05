// DeltaStripChart.swift
// LapCoachAI (SP3a) — Δt-vs-distance strip synced to the replay head. DeltaSeries (pure) builds
// the points + readout; the chart draws them with a head rule. Spec §6 (DeltaOverlay).

import SwiftUI
import Charts

struct DeltaPoint: Equatable { let s: Double; let dt: Double }

enum DeltaSeries {
    static func points(_ delta: LapDelta) -> [DeltaPoint] {
        zip(delta.grid, delta.dt).map { DeltaPoint(s: $0, dt: $1) }
    }

    /// Signed running delta at the head's station, e.g. "+0.31s" (losing) / "-0.12s" (gaining) / "—".
    static func readout(_ delta: LapDelta, atStation s: Double) -> String {
        guard let first = delta.grid.first, let last = delta.grid.last, !delta.dt.isEmpty else { return "—" }
        let clamped = min(max(s, first), last)
        var value = delta.dt.last ?? 0
        if clamped <= first { value = delta.dt.first ?? 0 }
        else {
            for i in 1..<delta.grid.count where delta.grid[i] >= clamped {
                let f = (clamped - delta.grid[i - 1]) / (delta.grid[i] - delta.grid[i - 1])
                value = delta.dt[i - 1] + (delta.dt[i] - delta.dt[i - 1]) * f
                break
            }
        }
        return String(format: "%+.2fs", value)
    }
}

struct DeltaStripChart: View {
    let delta: LapDelta?
    let headStation: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("DELTA vs BEST").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                if let delta, let s = headStation {
                    Text(DeltaSeries.readout(delta, atStation: s))
                        .font(.caption.monospacedDigit().bold())
                        .foregroundStyle(DeltaSeries.readout(delta, atStation: s).hasPrefix("-") ? Color.green : Color.red)
                }
            }
            if let delta, !delta.grid.isEmpty {
                Chart {
                    ForEach(DeltaSeries.points(delta), id: \.s) { p in
                        LineMark(x: .value("Distance", p.s), y: .value("Delta", p.dt))
                            .foregroundStyle(p.dt <= 0 ? Color.green : Color.red)
                    }
                    RuleMark(y: .value("Zero", 0)).foregroundStyle(.secondary.opacity(0.4))
                    if let s = headStation {
                        RuleMark(x: .value("Head", s)).foregroundStyle(.primary.opacity(0.5))
                    }
                }
                .frame(height: 90)
            } else {
                Text("Select another lap to compare").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
