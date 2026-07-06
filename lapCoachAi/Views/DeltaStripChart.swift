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
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack {
                Text("DELTA vs BEST").microlabel()
                Spacer()
                if let delta, let s = headStation {
                    let readout = DeltaSeries.readout(delta, atStation: s)
                    Text(readout)
                        .font(Theme.Typo.mono(14, .bold))
                        .foregroundStyle(readout.hasPrefix("-") ? Theme.Palette.gain : Theme.Palette.loss)
                }
            }
            if let delta, !delta.grid.isEmpty {
                Chart {
                    // Gain wash (green, clamped below zero) — fades toward the zero line
                    ForEach(DeltaSeries.points(delta), id: \.s) { p in
                        AreaMark(
                            x: .value("Distance", p.s),
                            yStart: .value("Zero", 0),
                            yEnd: .value("Delta", min(p.dt, 0))
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Theme.Palette.gain.opacity(0.04), Theme.Palette.gain.opacity(0.30)],
                                startPoint: .top, endPoint: .bottom
                            )
                        )
                    }
                    // Loss wash (red, clamped above zero) — fades toward the zero line
                    ForEach(DeltaSeries.points(delta), id: \.s) { p in
                        AreaMark(
                            x: .value("Distance", p.s),
                            yStart: .value("Zero", 0),
                            yEnd: .value("Delta", max(p.dt, 0))
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Theme.Palette.loss.opacity(0.30), Theme.Palette.loss.opacity(0.04)],
                                startPoint: .top, endPoint: .bottom
                            )
                        )
                    }
                    // Delta trace, tinted gain/loss by sign
                    ForEach(DeltaSeries.points(delta), id: \.s) { p in
                        LineMark(x: .value("Distance", p.s), y: .value("Delta", p.dt))
                            .foregroundStyle(p.dt <= 0 ? Theme.Palette.gain : Theme.Palette.loss)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                    // Zero baseline
                    RuleMark(y: .value("Zero", 0))
                        .foregroundStyle(Theme.Palette.hairline)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                    // Replay head cursor (papaya — "your line" position)
                    if let s = headStation {
                        RuleMark(x: .value("Head", s))
                            .foregroundStyle(Theme.Palette.accent)
                            .lineStyle(StrokeStyle(lineWidth: 1.5))
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 90)
            } else {
                Text("Select another lap to compare")
                    .font(Theme.Typo.body(13))
                    .foregroundStyle(Theme.Palette.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lcCard()
    }
}
