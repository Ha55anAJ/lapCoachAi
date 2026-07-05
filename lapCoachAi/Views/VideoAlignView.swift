// VideoAlignView.swift
// LapCoachAI (SP5) — manual align: scrub the video to a known moment, tap Sync at the current replay
// position → offset = videoTime − sessionTime. ±0.1 s nudge. Spec §5.5.

import SwiftUI
import AVKit
import AVFoundation

struct VideoAlignView: View {
    let url: URL
    let duration: Double
    @ObservedObject var replay: ReplayController
    let onSave: (_ offset: Double) -> Void

    @State private var player: AVPlayer
    @State private var videoT: Double = 0

    init(url: URL, duration: Double, replay: ReplayController, onSave: @escaping (Double) -> Void) {
        self.url = url; self.duration = duration; self.replay = replay; self.onSave = onSave
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        VStack(spacing: 14) {
            VideoPlayer(player: player).frame(height: 240).cornerRadius(12)
            Text("Scrub the video to the same moment shown on the telemetry replay, then tap Sync.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Slider(value: Binding(get: { videoT }, set: { videoT = $0; seek() }), in: 0...max(duration, 0.1))
            HStack(spacing: 16) {
                Button("−0.1s") { videoT = max(0, videoT - 0.1); seek() }
                Button("Sync here") {
                    onSave(VideoSync.offsetFromAlignment(sessionTime: replay.t, videoTime: videoT))
                }
                .buttonStyle(.borderedProminent)
                Button("+0.1s") { videoT = min(duration, videoT + 0.1); seek() }
            }
            .font(.headline.monospacedDigit())
        }
        .padding()
        .navigationTitle("Align Video")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func seek() {
        player.seek(to: CMTime(seconds: videoT, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
    }
}
