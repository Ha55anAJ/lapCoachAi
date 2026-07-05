// AlongTrackProjectionTests.swift
// LapCoachAI (SP3a) — centerline projection onto the common arc-length station (spec §5.1).

import Testing
import CoreLocation
@testable import lapCoachAi

@Suite struct AlongTrackProjectionTests {

    // A straight east-running centerline at 45°N, ~200 m long in 5 m steps.
    private func straightCenterline() -> (coords: [CLLocationCoordinate2D], cum: [Double]) {
        let lat = 45.0
        let mPerDegLon = .pi / 180 * GateGeometry.earthRadius * cos(lat * .pi / 180)
        let step = 5.0 / mPerDegLon
        let coords = (0...40).map { CLLocationCoordinate2D(latitude: lat, longitude: Double($0) * step) }
        return (coords, AlongTrack.cumulativeDistances(coords))
    }

    @Test func onLinePointProjectsToItsStationWithNearZeroCrossTrack() {
        let (coords, cum) = straightCenterline()
        // A point sitting on the line at ~100 m.
        let mPerDegLon = .pi / 180 * GateGeometry.earthRadius * cos(45.0 * .pi / 180)
        let p = CLLocationCoordinate2D(latitude: 45.0, longitude: 100.0 / mPerDegLon)
        let proj = AlongTrack.project(p, course: 90, ontoCenterline: coords, cumulative: cum, nearPrevS: nil)
        #expect(abs(proj.s - 100) < 1.0)
        #expect(proj.crossTrack < 0.5)
        #expect(proj.ambiguous == false)
    }

    @Test func offLinePointKeepsStationAndReportsCrossTrack() {
        let (coords, cum) = straightCenterline()
        let mPerDegLon = .pi / 180 * GateGeometry.earthRadius * cos(45.0 * .pi / 180)
        let mPerDegLat = .pi / 180 * GateGeometry.earthRadius
        // 100 m along, 8 m north of the line.
        let p = CLLocationCoordinate2D(latitude: 45.0 + 8.0 / mPerDegLat, longitude: 100.0 / mPerDegLon)
        let proj = AlongTrack.project(p, course: 90, ontoCenterline: coords, cumulative: cum, nearPrevS: nil)
        #expect(abs(proj.s - 100) < 1.5)
        #expect(abs(proj.crossTrack - 8) < 1.0)
    }

    @Test func headingGateKeepsForwardBranchAtACrossover() {
        // Two overlapping legs: an east-running leg then, ~1 m north, a west-running return
        // leg through the same ground. A fix on the east leg with course≈90 must project to
        // the east leg's station, not jump onto the geometrically-just-as-near return leg.
        let lat = 45.0
        let mPerDegLon = .pi / 180 * GateGeometry.earthRadius * cos(lat * .pi / 180)
        let mPerDegLat = .pi / 180 * GateGeometry.earthRadius
        let step = 5.0 / mPerDegLon
        var coords: [CLLocationCoordinate2D] = (0...20).map {           // east leg: s 0..100
            CLLocationCoordinate2D(latitude: lat, longitude: Double($0) * step)
        }
        coords += (0...20).map {                                        // return leg 1 m north: s 100..200
            CLLocationCoordinate2D(latitude: lat + 1.0 / mPerDegLat, longitude: Double(20 - $0) * step)
        }
        let cum = AlongTrack.cumulativeDistances(coords)
        // Fix on the east leg at ~50 m, heading east (course 90).
        let p = CLLocationCoordinate2D(latitude: lat + 0.2 / mPerDegLat, longitude: 50.0 / mPerDegLon)
        let proj = AlongTrack.project(p, course: 90, ontoCenterline: coords, cumulative: cum, nearPrevS: 45)
        #expect(proj.s < 100)               // stayed on the east (outbound) leg
        #expect(proj.ambiguous == false)
    }

    @Test func projectLapProducesMonotonicStationsForACleanLap() {
        let (coords, cum) = straightCenterline()
        let mPerDegLon = .pi / 180 * GateGeometry.earthRadius * cos(45.0 * .pi / 180)
        // A lap that walks the line east at 1 fix / 10 m, speed 30 m/s, course 90.
        let fixes: [GPSSample] = (0...18).map { i in
            GPSSample(t: Double(i), latitude: 45.0, longitude: Double(i) * 10.0 / mPerDegLon,
                      altitude: 0, speed: 30, speedAccuracy: 1, course: 90, courseAccuracy: 2,
                      horizontalAccuracy: 3, verticalAccuracy: 3)
        }
        let proj = AlongTrack.projectLap(fixes, ontoCenterline: coords, cumulative: cum)
        #expect(proj.count == fixes.count)
        for i in 1..<proj.count { #expect(proj[i].s >= proj[i - 1].s - 0.5) }
        #expect(proj.last!.speed == 30)
        #expect(proj.last!.t == 18)
    }
}
