// CornerBreakdownView.swift
// LapCoachAI (SP3a) — corner-by-corner breakdown under the Session Map. The pure
// CornerRowModel carries all formatting (unit-tested); the View just lays rows out. Spec §6.

import SwiftUI

struct CornerRowModel: Equatable {
    let title: String
    let minSpeedText: String
    let bestText: String
    let radiusText: String
    let deltaText: String
    let underResolved: Bool

    static func make(corner: Corner, best: CornerBest?, delta: Double?) -> CornerRowModel {
        let sideLabel = corner.side == .right ? "R" : "L"
        let minKmh = Int((corner.minSpeed * 3.6).rounded())
        let bestText: String
        if let best, best.bestMinSpeedLap >= 0 {
            bestText = "\(Int((best.bestMinSpeed * 3.6).rounded())) km/h (L\(best.bestMinSpeedLap))"
        } else {
            bestText = "—"
        }
        let radiusText: String = {
            guard corner.resolution == .ok, let r = corner.apexRadius else { return "—" }
            let suffix = corner.radiusConfidence == .low ? " ?" : ""
            return "R\(Int(r.rounded())) m\(suffix)"
        }()
        let deltaText: String = {
            guard let d = delta else { return "—" }
            return String(format: "%+.2fs", d)
        }()
        return CornerRowModel(title: "Turn \(corner.index + 1) \(sideLabel)",
                              minSpeedText: "\(minKmh) km/h",
                              bestText: bestText, radiusText: radiusText,
                              deltaText: deltaText, underResolved: corner.resolution != .ok)
    }
}

struct CornerBreakdownView: View {
    @ObservedObject var viewModel: SessionAnalysisViewModel

    private var rows: [CornerRowModel] {
        let deltas = viewModel.perCornerDeltas()
        return viewModel.corners.enumerated().map { (i, corner) in
            CornerRowModel.make(corner: corner,
                                best: viewModel.cornerBests.first { $0.cornerIndex == corner.index },
                                delta: i < deltas.count ? deltas[i] : nil)
        }
    }

    /// Per-corner IMU line: peak lateral G, grip used, and braking-onset station (SP3b), or nil
    /// when no motion dynamics are available for this corner.
    private func gLine(cornerIndex: Int) -> String? {
        guard let cd = viewModel.cornerDynamics.first(where: { $0.cornerIndex == cornerIndex }) else { return nil }
        var parts: [String] = [String(format: "%.1fg lat", cd.peakLatG)]
        if let u = cd.peakGripUsage { parts.append("\(Int((u * 100).rounded()))% grip") }
        if let b = cd.braking { parts.append(String(format: "brake @ %.0fm", b.onsetS)) }
        if cd.confidence == .low { parts.append("(low-conf)") }
        return parts.joined(separator: " · ")
    }

    /// Delta sign → semantic pill kind: leading/faster (negative) reads gain, lost time reads
    /// loss, and a missing delta ("—") stays neutral. Mirrors CornerRowModel.deltaText formatting.
    private func deltaKind(_ text: String) -> Pill.Kind {
        if text == "—" { return .neutral }
        return text.hasPrefix("+") ? .loss : .gain
    }

    var body: some View {
        let rows = rows
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack {
                Text("Corners").microlabel()
                Spacer()
                if !rows.isEmpty {
                    Pill(text: "\(rows.count)", kind: .neutral)
                }
            }

            if rows.isEmpty {
                VStack(spacing: Theme.Space.xs) {
                    Text("🏁")
                        .font(.system(size: 26))
                        .opacity(0.9)
                    Text("No corners detected")
                        .font(Theme.Typo.display(15, .bold))
                        .foregroundStyle(Theme.Palette.text)
                    Text("Corners appear after a clean lap is analysed.")
                        .font(Theme.Typo.body(12.5))
                        .foregroundStyle(Theme.Palette.muted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .lcCard(padding: Theme.Space.lg)
            } else {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    cornerCard(index: i, row: row)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One corner rendered as a card: turn/side title + delta pill, a min-vs-best / radius metric
    /// row, and the optional IMU dynamics as a muted secondary line.
    @ViewBuilder
    private func cornerCard(index i: Int, row: CornerRowModel) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.title)
                    .font(Theme.Typo.display(16, .bold))
                    .foregroundStyle(Theme.Palette.text)
                Spacer()
                Pill(text: row.deltaText, kind: deltaKind(row.deltaText))
            }

            HStack(alignment: .top, spacing: Theme.Space.md) {
                metric("Min speed", row.minSpeedText, color: Theme.Palette.text)
                metric("Best", row.bestText, color: Theme.Palette.ideal)
                metric("Radius", row.radiusText,
                       color: row.underResolved ? Theme.Palette.muted : Theme.Palette.text)
            }

            // SP3b: per-corner G / grip / braking-onset when IMU dynamics are available.
            if i < viewModel.corners.count, let g = gLine(cornerIndex: viewModel.corners[i].index) {
                Rectangle()
                    .fill(Theme.Palette.hairline2)
                    .frame(height: 1)
                HStack(spacing: Theme.Space.xs) {
                    Text("IMU").microlabel()
                    Text(g)
                        .font(Theme.Typo.mono(11))
                        .foregroundStyle(Theme.Palette.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lcCard()
    }

    /// A labelled telemetry column: uppercase micro-label over a tabular-mono value.
    @ViewBuilder
    private func metric(_ label: String, _ value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).microlabel()
            Text(value)
                .font(Theme.Typo.mono(12.5, .semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
