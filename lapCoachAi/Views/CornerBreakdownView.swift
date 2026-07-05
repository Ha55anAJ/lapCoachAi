// CornerBreakdownView.swift
// LapCoachAI (SP3a) — corner-by-corner breakdown table under the Session Map. The pure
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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("CORNERS").font(.caption2).foregroundStyle(.secondary)
            if rows.isEmpty {
                Text("No corners detected").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack {
                        Text(row.title).frame(width: 84, alignment: .leading)
                        Text(row.minSpeedText).frame(maxWidth: .infinity, alignment: .trailing)
                        Text(row.radiusText).frame(width: 72, alignment: .trailing)
                            .foregroundStyle(row.underResolved ? .secondary : .primary)
                        Text(row.deltaText).frame(width: 64, alignment: .trailing)
                            .foregroundStyle(row.deltaText.hasPrefix("+") ? Color.red : Color.green)
                    }
                    .font(.caption.monospacedDigit())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
