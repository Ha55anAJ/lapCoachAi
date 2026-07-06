// VideoReviewPanel.swift
// LapCoachAI (SP5) — replay-synced video. Playing → run at replay.rate + drift-correct; scrubbing →
// tolerant seek to the mapped time. Avoids 60 Hz seek thrash. Spec §5.6.

import SwiftUI
import AVKit
import AVFoundation

struct VideoReviewPanel: View {
    let url: URL
    let offset: Double
    let duration: Double
    @ObservedObject var replay: ReplayController
    @State private var player: AVPlayer

    init(url: URL, offset: Double, duration: Double, replay: ReplayController) {
        self.url = url; self.offset = offset; self.duration = duration; self.replay = replay
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack(spacing: Theme.Space.sm) {
                Text("VIDEO").microlabel()
                Spacer(minLength: 0)
                Pill(text: "● IN SYNC", kind: .live)
            }

            VideoPlayer(player: player)
                .frame(minHeight: 200)
                .background(Theme.Palette.carbon)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .strokeBorder(Theme.Palette.hairline, lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.28), radius: 14, y: 8)
        }
        .onChange(of: replay.isPlaying) { _, playing in sync(force: true, play: playing) }
        .onChange(of: replay.t) { _, _ in sync(force: !replay.isPlaying, play: replay.isPlaying) }
        .onDisappear { player.pause() }
    }

    /// force = seek exactly (scrub); else only drift-correct during playback.
    private func sync(force: Bool, play: Bool) {
        guard let vt = VideoSync.videoTime(sessionTime: replay.t, offset: offset, duration: duration) else {
            player.pause(); return
        }
        let cur = player.currentTime().seconds
        if force || abs(cur - vt) > 0.15 {
            let tol = CMTime(seconds: force ? 0.03 : 0.2, preferredTimescale: 600)
            player.seek(to: CMTime(seconds: vt, preferredTimescale: 600), toleranceBefore: tol, toleranceAfter: tol)
        }
        if play { player.rate = Float(replay.rate) } else { player.pause() }
    }
}
