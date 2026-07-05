// AlongTrackTests.swift
// LapCoachAI (SP3a) — shared arc-length station: cumulative equirectangular distance.

import Testing
import CoreLocation
@testable import lapCoachAi

@Suite struct AlongTrackCumulativeTests {

    @Test func emptyAndSingleReturnZeroPrefix() {
        #expect(AlongTrack.cumulativeDistances([]) == [])
        let one = [CLLocationCoordinate2D(latitude: 40, longitude: -3)]
        #expect(AlongTrack.cumulativeDistances(one) == [0])
    }

    @Test func cumulativeMatchesKnownEastwardOffsets() {
        // Three points spaced ~10 m east at 45° latitude. cumulative[0]=0, and each
        // step ≈ the same known distance, so cumulative is ~[0, d, 2d].
        let lat = 45.0
        let metresPerDegLon = .pi / 180 * GateGeometry.earthRadius * cos(lat * .pi / 180)
        let dLon = 10.0 / metresPerDegLon
        let coords = [
            CLLocationCoordinate2D(latitude: lat, longitude: 0),
            CLLocationCoordinate2D(latitude: lat, longitude: dLon),
            CLLocationCoordinate2D(latitude: lat, longitude: 2 * dLon),
        ]
        let cum = AlongTrack.cumulativeDistances(coords)
        #expect(cum.count == 3)
        #expect(cum[0] == 0)
        #expect(abs(cum[1] - 10) < 0.05)
        #expect(abs(cum[2] - 20) < 0.1)
    }

    @Test func monotonicNonDecreasing() {
        let coords = [
            CLLocationCoordinate2D(latitude: 40.0, longitude: -3.0),
            CLLocationCoordinate2D(latitude: 40.001, longitude: -3.0),
            CLLocationCoordinate2D(latitude: 40.001, longitude: -2.999),
        ]
        let cum = AlongTrack.cumulativeDistances(coords)
        for i in 1..<cum.count { #expect(cum[i] >= cum[i - 1]) }
    }
}
