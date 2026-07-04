// ReplayControllerTests.swift
// LapCoachAI - deterministic play-head advance/clamp/seek/sample tests (no real timer).

import Testing
import Foundation
import CoreLocation
@testable import lapCoachAi

@MainActor
@Suite struct ReplayControllerTests {

    /// A straight 10 s northbound lap (10 m/s) → RenderedLap with lapStart 0, lapEnd 10.
    private func makeRenderedLap() -> RenderedLap {
        let originLat = 25.05
        let earthR = 6_371_000.0
        var gps: [GPSSample] = []
        for i in 0...10 {
            let t = Double(i)
            let n = 10.0 * t                                   // 10 m/s due north
            let lat = originLat + (n / earthR) * 180 / .pi
            gps.append(GPSSample(t: t,
                                 latitude: lat, longitude: 55.2416,
                                 altitude: 0, speed: 10, speedAccuracy: 1,
                                 course: 0, courseAccuracy: 1,
                                 horizontalAccuracy: 5, verticalAccuracy: 5))
        }
        let lap = LapData(lapNumber: 1, lapTime: 10, maxSpeed: 10, avgSpeed: 10,
                          id: UUID(), startT: 0, endT: 10,
                          isComplete: true, isOutLap: false)
        return LapGeometryBuilder.build(lap: lap, gps: gps,
                                        sectorGates: nil, buckets: 7, subdivisions: 4)
    }

    @Test func loadResetsToLapStartAndPauses() {
        let c = ReplayController()
        c.load(makeRenderedLap())
        #expect(c.t == 0)
        #expect(c.isPlaying == false)
        #expect(c.current != nil)
    }

    @Test func currentIsNilBeforeAnyLapIsLoaded() {
        let c = ReplayController()
        #expect(c.current == nil)
    }

    @Test func playThenPauseTogglesIsPlaying() {
        let c = ReplayController()
        c.load(makeRenderedLap())
        c.play()
        #expect(c.isPlaying == true)
        c.pause()
        #expect(c.isPlaying == false)
    }

    @Test func advanceMovesByRateThenClampsAndPausesAtEnd() {
        let c = ReplayController()
        c.load(makeRenderedLap())
        c.play()
        c.advance(by: 3)                       // 1× → +3 s
        #expect(abs(c.t - 3) < 1e-9)
        #expect(c.isPlaying == true)
        c.advance(by: 5)                       // → +5 s
        #expect(abs(c.t - 8) < 1e-9)
        c.advance(by: 5)                       // overshoot → pin to lapEnd, pause
        #expect(abs(c.t - 10) < 1e-9)
        #expect(c.isPlaying == false)
    }

    @Test func advanceScalesDeltaByRate() {
        let c = ReplayController()
        c.load(makeRenderedLap())
        c.rate = 2
        c.play()
        c.advance(by: 3)                       // 3 s wall × 2× = 6 s of lap time
        #expect(abs(c.t - 6) < 1e-9)
        #expect(c.isPlaying == true)
    }

    @Test func seekClampsToLapBounds() {
        let c = ReplayController()
        c.load(makeRenderedLap())
        c.seek(to: -5)
        #expect(c.t == 0)                      // clamps to lapStart
        c.seek(to: 999)
        #expect(c.t == 10)                     // clamps to lapEnd
        c.seek(to: 4)
        #expect(abs(c.t - 4) < 1e-9)
    }

    @Test func currentMatchesLapSampleAtCurrentTime() throws {
        let lap = makeRenderedLap()
        let c = ReplayController()
        c.load(lap)
        c.seek(to: 5)
        let cur = try #require(c.current)
        let s = lap.sample(atSessionTime: 5)
        #expect(cur.coordinate.latitude == s.coordinate.latitude)
        #expect(cur.coordinate.longitude == s.coordinate.longitude)
        #expect(cur.speed == s.speed)
        #expect(cur.sector == s.sector)
    }
}
