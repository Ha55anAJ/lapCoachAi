// CornerDetectorTests.swift
// LapCoachAI (SP3a) — corner detection from GPS course-curvature (spec §5.2).

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct CornerDetectorTests {

    /// Build fixes along a circular arc of radius `R` turning right (clockwise), starting
    /// heading due north, `n` fixes at `ds` metres apart, constant `speed`. `course` is the
    /// exact tangent bearing so curvature-from-course is clean. Returns fixes + their stations.
    private func rightArc(R: Double, n: Int, ds: Double, speed: Double,
                          startLat: Double = 45, startLon: Double = 0,
                          startHeading: Double = 0) -> (fixes: [GPSSample], stations: [Double]) {
        let R_e = GateGeometry.earthRadius
        var fixes: [GPSSample] = []
        var stations: [Double] = []
        var heading = startHeading              // continue from the previous segment's heading
        var lat = startLat, lon = startLon
        let dTheta = ds / R                      // radians of arc per step
        for i in 0..<n {
            fixes.append(GPSSample(t: Double(i), latitude: lat, longitude: lon, altitude: 0,
                                   speed: speed, speedAccuracy: 1,
                                   course: heading.truncatingRemainder(dividingBy: 360),
                                   courseAccuracy: 2, horizontalAccuracy: 3, verticalAccuracy: 3))
            stations.append(Double(i) * ds)
            // advance ds along current heading, then turn right by dTheta
            let east = ds * sin(heading * .pi / 180)
            let north = ds * cos(heading * .pi / 180)
            lat += north / R_e * 180 / .pi
            lon += east / (R_e * cos(lat * .pi / 180)) * 180 / .pi
            heading += dTheta * 180 / .pi
        }
        return (fixes, stations)
    }

    @Test func constantRadiusRightCornerYieldsRadiusSideAndResolution() {
        let (fixes, stations) = rightArc(R: 40, n: 8, ds: 10, speed: 15)  // ~R40 corner, 8 epochs
        let corners = CornerDetector.detect(fixes: fixes, stations: stations)
        #expect(corners.count == 1)
        let c = corners[0]
        #expect(c.side == .right)
        #expect(c.resolution == .ok)
        #expect(c.apexRadius != nil)
        #expect(abs((c.apexRadius ?? 0) - 40) / 40 < 0.35)               // within ~35% at 1 Hz
        #expect(c.radiusConfidence == .ok)
    }

    @Test func apexSitsAtMinimumSpeed() {
        var (fixes, stations) = rightArc(R: 45, n: 9, ds: 10, speed: 20)
        fixes[4].speed = 12                                              // clear speed minimum mid-corner
        let corners = CornerDetector.detect(fixes: fixes, stations: stations)
        #expect(corners.count == 1)
        #expect(abs(corners[0].apexS - stations[4]) < 0.01)
        #expect(corners[0].minSpeed == 12)
    }

    @Test func straightBetweenTwoCornersSplitsIntoTwo() {
        let (a, sA) = rightArc(R: 40, n: 6, ds: 10, speed: 15)
        // a long straight (course constant → κ≈0) then a second corner
        let R_e = GateGeometry.earthRadius
        var fixes = a
        var stations = sA
        var lat = a.last!.latitude, lon = a.last!.longitude
        var s = sA.last!
        let heading = a.last!.course
        for i in 0..<8 {                                                // 8 × 30 m straight
            let east = 30.0 * sin(heading * .pi / 180), north = 30.0 * cos(heading * .pi / 180)
            lat += north / R_e * 180 / .pi
            lon += east / (R_e * cos(lat * .pi / 180)) * 180 / .pi
            s += 30
            fixes.append(GPSSample(t: Double(100 + i), latitude: lat, longitude: lon, altitude: 0,
                                   speed: 40, speedAccuracy: 1, course: heading, courseAccuracy: 2,
                                   horizontalAccuracy: 3, verticalAccuracy: 3))
            stations.append(s)
        }
        // arc2 continues the straight's heading (no course discontinuity → no phantom corner).
        let (b, sB) = rightArc(R: 40, n: 6, ds: 10, speed: 15, startLat: lat, startLon: lon, startHeading: heading)
        fixes += b.enumerated().map { (i, f) in
            GPSSample(t: Double(200 + i), latitude: f.latitude, longitude: f.longitude, altitude: 0,
                      speed: f.speed, speedAccuracy: 1, course: f.course, courseAccuracy: 2,
                      horizontalAccuracy: 3, verticalAccuracy: 3)
        }
        stations += sB.map { s + 30 + $0 }
        let corners = CornerDetector.detect(fixes: fixes, stations: stations)
        #expect(corners.count == 2)
    }

    @Test func shortUnderResolvedCornerReportsMinSpeedButNoRadius() {
        // n=3 clears detect()'s `n >= 3` guard, but the corner spans only ~1 curvature epoch
        // (hiI-loI == 1 < minEpochs-1) → .insufficient. n=2 would return [] and never test it.
        let (fixes, stations) = rightArc(R: 25, n: 3, ds: 12, speed: 10)
        let corners = CornerDetector.detect(fixes: fixes, stations: stations)
        #expect(corners.count == 1)
        #expect(corners[0].resolution == .insufficient)
        #expect(corners[0].apexRadius == nil)
        #expect(corners[0].minSpeed == 10)
    }

    @Test func courseUnusableCornerFlagsLowConfidenceRadius() {
        var (fixes, stations) = rightArc(R: 40, n: 8, ds: 10, speed: 15)
        for i in fixes.indices { fixes[i].course = -1; fixes[i].courseAccuracy = 40 }  // course unusable
        let corners = CornerDetector.detect(fixes: fixes, stations: stations)
        if let c = corners.first {
            #expect(c.radiusConfidence == .low)
        }
    }
}
