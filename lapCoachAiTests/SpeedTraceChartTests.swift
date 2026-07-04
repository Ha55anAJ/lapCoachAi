// SpeedTraceChartTests.swift
// LapCoachAI - SP2: speed-trace series-builder correctness on a synthetic lap.

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct SpeedTraceChartTests {

    /// 11 fixes at 1 Hz, due north at a constant 10 m/s over 100 m (t = 0...10).
    /// Equator frame (cos(lat) = 1) so 1/111320 deg == 1 m.
    private func straightNorthLap() -> [GPSSample] {
        let m = 1.0 / 111_320.0
        var gps: [GPSSample] = []
        for i in 0...10 {
            let north = Double(i) * 10.0
            gps.append(GPSSample(t: Double(i),
                                 latitude: north * m, longitude: 0,
                                 altitude: 0,
                                 speed: 10, speedAccuracy: 1,
                                 course: 0, courseAccuracy: 1,
                                 horizontalAccuracy: 5, verticalAccuracy: 5))
        }
        return gps
    }

    private func renderedStraightLap() -> RenderedLap {
        let gps = straightNorthLap()
        let lap = LapData(lapNumber: 1, lapTime: 10,
                          maxSpeed: 10, avgSpeed: 10,
                          id: UUID(), startT: 0, endT: 10,
                          isComplete: true, isOutLap: false)
        return LapGeometryBuilder.build(lap: lap, gps: gps, sectorGates: nil)
    }

    @Test func seriesIsMonotonicDistanceAndKmhSpeed() {
        let series = SpeedTraceSeries.build(renderedStraightLap())

        #expect(series.count > 2)
        #expect(series.first?.distance == 0)
        #expect(series.first?.t == 0)
        #expect(abs((series.last?.t ?? .nan) - 10) < 1e-9)

        // Distance never decreases along the trace.
        for i in 1..<series.count {
            #expect(series[i].distance >= series[i - 1].distance - 1e-6)
        }

        // ~100 m total (straight, constant speed; centripetal smoothing passes through the fixes).
        let total = series.last?.distance ?? 0
        #expect(total > 95 && total < 105)

        // Constant 10 m/s -> 36 km/h at every sample.
        for p in series {
            #expect(abs(p.speedKmh - 36) < 2)
        }
    }

    @Test func markerDistanceInterpolatesAndClamps() {
        let series = SpeedTraceSeries.build(renderedStraightLap())
        let total = series.last?.distance ?? 0

        // Midpoint in time -> about half the distance.
        let mid = SpeedTraceSeries.markerDistance(series, at: 5)
        #expect(mid != nil)
        if let mid { #expect(abs(mid - total / 2) < 8) }

        // Clamped below the start and above the end of the trace.
        #expect(SpeedTraceSeries.markerDistance(series, at: -1) == series.first?.distance)
        #expect(SpeedTraceSeries.markerDistance(series, at: 999) == series.last?.distance)

        // Empty series -> nil.
        #expect(SpeedTraceSeries.markerDistance([], at: 5) == nil)
    }
}
