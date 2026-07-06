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
        ZStack {
            Theme.Palette.ink.ignoresSafeArea()

            VStack(spacing: Theme.Space.md) {
                // Media surface: framed player with a live time-code chip over the footage.
                VideoPlayer(player: player)
                    .frame(height: 240)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                            .strokeBorder(Theme.Palette.hairline, lineWidth: 1)
                    )
                    .overlay(alignment: .topLeading) {
                        Text(timeLabel(videoT))
                            .font(Theme.Typo.mono(10, .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.5),
                                        in: RoundedRectangle(cornerRadius: Theme.Radius.pill, style: .continuous))
                            .padding(Theme.Space.sm)
                    }

                Text("Scrub to the start/finish, then tap Sync.")
                    .font(Theme.Typo.body(12.5))
                    .foregroundStyle(Theme.Palette.muted)
                    .multilineTextAlignment(.center)

                Slider(value: Binding(get: { videoT }, set: { videoT = $0; seek() }), in: 0...max(duration, 0.1))
                    .tint(Theme.Palette.accent)

                // Transport / nudge cluster: prominent "Sync here" flanked by ±0.1s controls.
                HStack(spacing: Theme.Space.sm) {
                    Button("−0.1s") { videoT = max(0, videoT - 0.1); seek() }
                        .buttonStyle(SecondaryButtonStyle(fill: false))

                    Button("Sync here") {
                        onSave(VideoSync.offsetFromAlignment(sessionTime: replay.t, videoTime: videoT))
                    }
                    .buttonStyle(PrimaryButtonStyle(fill: false))
                    .layoutPriority(1)

                    Button("+0.1s") { videoT = min(duration, videoT + 0.1); seek() }
                        .buttonStyle(SecondaryButtonStyle(fill: false))
                }

                // Offset readout: live candidate = videoTime − sessionTime.
                HStack {
                    Text("Offset").microlabel()
                    Spacer()
                    Text(offsetLabel(VideoSync.offsetFromAlignment(sessionTime: replay.t, videoTime: videoT)))
                        .font(Theme.Typo.mono(13, .bold))
                        .foregroundStyle(Theme.Palette.text)
                }
                .lcCard(padding: Theme.Space.md)

                Spacer(minLength: 0)
            }
            .padding()
        }
        .navigationTitle("Align Video")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func seek() {
        player.seek(to: CMTime(seconds: videoT, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// mm:ss.t time-code for the media overlay.
    private func timeLabel(_ t: Double) -> String {
        let total = max(0, t)
        let m = Int(total) / 60
        let s = Int(total) % 60
        let tenths = Int((total - floor(total)) * 10)
        return String(format: "%02d:%02d.%d", m, s, tenths)
    }

    /// Signed seconds readout (e.g. "+2.4s").
    private func offsetLabel(_ v: Double) -> String {
        let mag = String(format: "%.1f", abs(v))
        return (v < 0 ? "−" : "+") + mag + "s"
    }
}
