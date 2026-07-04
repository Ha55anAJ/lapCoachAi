// ReplayController.swift
// LapCoachAI - @MainActor play head over a RenderedLap's [lapStart, lapEnd] session-time.
// Production advances the head from a CADisplayLink; the tick body is factored into the
// timer-free advance(by:) so all timing behavior is deterministically unit-tested.

import Foundation
import Combine
import QuartzCore
import CoreLocation

@MainActor
final class ReplayController: ObservableObject {

    @Published private(set) var t: SessionTime = 0
    @Published private(set) var isPlaying: Bool = false
    @Published var rate: Double = 1                 // 1× or 2×

    private var lap: RenderedLap?
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?

    // MARK: - Lifecycle

    /// Load a lap: pause, then reset the head to lapStart. Playback does not auto-resume (§6.4).
    func load(_ lap: RenderedLap) {
        pause()
        self.lap = lap
        t = lap.lapStart
    }

    // MARK: - Transport

    func play() {
        guard lap != nil, !isPlaying else { return }
        isPlaying = true
        startDisplayLink()
    }

    func pause() {
        isPlaying = false
        stopDisplayLink()
    }

    /// Scrub: clamp the requested time into [lapStart, lapEnd].
    func seek(to time: SessionTime) {
        guard let lap else { return }
        t = min(max(time, lap.lapStart), lap.lapEnd)
    }

    /// The interpolated head sample; nil until a lap is loaded.
    var current: (coordinate: CLLocationCoordinate2D, speed: Double, sector: Int)? {
        lap?.sample(atSessionTime: t)
    }

    // MARK: - Testable tick

    /// Advance the head by `dt` wall-seconds × `rate`, clamped to the lap bounds.
    /// At (or past) lapEnd the head pins to lapEnd and playback pauses.
    /// The display link calls this each frame; tests call it directly (no real timer).
    func advance(by dt: Double) {
        guard let lap else { return }
        let next = t + dt * rate
        if next >= lap.lapEnd {
            t = lap.lapEnd
            pause()
        } else {
            t = max(next, lap.lapStart)
        }
    }

    // MARK: - Display link (production only; unit tests drive advance(by:) directly)

    private func startDisplayLink() {
        stopDisplayLink()
        lastTimestamp = nil
        let link = CADisplayLink(target: self, selector: #selector(handleTick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = nil
    }

    @objc private func handleTick(_ link: CADisplayLink) {
        let now = link.timestamp
        defer { lastTimestamp = now }
        guard let last = lastTimestamp else { return }   // first frame seeds the clock
        advance(by: now - last)
    }
}
