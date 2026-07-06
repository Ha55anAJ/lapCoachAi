// CornerVisionSection.swift
// LapCoachAI (SP6) — the per-corner "Visual Read" on the Session Map. For each detected corner it can,
// on demand, pull the onboard frame at that apex and ask a NIM vision model what it sees, fused with
// the corner's telemetry. Shown only when a synced video exists and a vision model is configured.

import SwiftUI

struct CornerVisionSection: View {
    @ObservedObject var viewModel: SessionAnalysisViewModel
    @ObservedObject var visionVM: VisionViewModel
    let videoURL: URL
    let offset: Double
    let duration: Double

    var body: some View {
        if !viewModel.corners.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                HStack(spacing: 8) {
                    Image(systemName: "eye.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.Palette.live)
                    Text("Visual read")
                        .font(Theme.Typo.display(15, .semibold))
                        .foregroundStyle(Theme.Palette.text)
                    Pill(text: "AI VISION", kind: .live)
                    Spacer()
                }
                Text("Reads the onboard frame at each apex against the telemetry.")
                    .font(Theme.Typo.body(12))
                    .foregroundStyle(Theme.Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)

                let deltas = viewModel.perCornerDeltas()
                ForEach(Array(viewModel.corners.enumerated()), id: \.element.index) { pos, corner in
                    row(pos: pos, corner: corner, delta: pos < deltas.count ? deltas[pos] : nil)
                }
            }
        }
    }

    private func row(pos: Int, corner: Corner, delta: Double?) -> some View {
        let state = visionVM.state(for: corner.index)
        let side = corner.side == .right ? "right" : "left"
        let station = viewModel.sessionTime(atStation: corner.apexS)
        let context = makeContext(pos: pos, corner: corner, side: side, delta: delta)

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text("Turn \(pos + 1)")
                    .font(Theme.Typo.display(14, .semibold))
                    .foregroundStyle(Theme.Palette.text)
                Text(side.uppercased())
                    .font(Theme.Typo.mono(10, .bold))
                    .foregroundStyle(Theme.Palette.muted)
                Spacer()
                trailingControl(state: state, station: station, context: context)
            }
            detail(for: state)
        }
        .lcCard()
    }

    @ViewBuilder
    private func trailingControl(state: VisionState, station: Double?, context: CornerVisionContext) -> some View {
        if station == nil {
            Pill(text: "NO VIDEO", kind: .neutral)
        } else {
            switch state {
            case .loading:
                ProgressView().controlSize(.small).tint(Theme.Palette.live)
            case .idle:
                analyzeButton("Read frame", station: station, context: context)
            case .done, .failed:
                analyzeButton("Redo", station: station, context: context)
            }
        }
    }

    private func analyzeButton(_ title: String, station: Double?, context: CornerVisionContext) -> some View {
        Button {
            guard let station else { return }
            Task {
                await visionVM.analyze(videoURL: videoURL, offset: offset, duration: duration,
                                       sessionTimeAtCorner: station, context: context)
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "sparkle.magnifyingglass").font(.system(size: 11, weight: .bold))
                Text(title).font(Theme.Typo.body(12, .semibold))
            }
            .foregroundStyle(Theme.Palette.live)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Theme.Palette.live.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func detail(for state: VisionState) -> some View {
        switch state {
        case .idle:
            EmptyView()
        case .loading:
            Text("Reading the frame…")
                .font(Theme.Typo.body(12.5))
                .foregroundStyle(Theme.Palette.muted)
        case .done(let obs):
            Text(obs.text)
                .font(Theme.Typo.body(13))
                .foregroundStyle(Theme.Palette.text)
                .fixedSize(horizontal: false, vertical: true)
        case .failed(let message):
            Text(message)
                .font(Theme.Typo.body(12.5))
                .foregroundStyle(Theme.Palette.loss)
        }
    }

    private func makeContext(pos: Int, corner: Corner, side: String, delta: Double?) -> CornerVisionContext {
        let brakeNote: String? = {
            guard let d = delta else { return nil }
            if d > 0.05 { return "slower than your best through here" }
            if d < -0.05 { return "quicker than your best here" }
            return nil
        }()
        let grip = viewModel.cornerDynamics.first { $0.cornerIndex == corner.index }?.peakGripUsage
        let lineNote: String? = grip.map { $0 < 0.85 ? "grip still in hand" : "near the grip limit" }

        return CornerVisionContext(
            cornerIndex: corner.index,
            turnNumber: pos + 1,
            side: side,
            minSpeedKmh: Int((corner.minSpeed * 3.6).rounded()),
            brakeNote: brakeNote,
            lineNote: lineNote
        )
    }
}
