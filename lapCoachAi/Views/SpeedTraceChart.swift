// SpeedTraceChart.swift
// LapCoachAI - SP2: speed-vs-distance trace for a rendered lap, with a replay-synced marker.

import Foundation
import CoreLocation
import SwiftUI
import Charts

// MARK: - Pure series builder

/// One point of the speed trace: cumulative along-track distance (m), speed (km/h),
/// and the session time it was sampled at (used to sync the replay marker).
struct SpeedTracePoint: Equatable {
    var distance: Double
    var speedKmh: Double
    var t: SessionTime
}

enum SpeedTraceSeries {

    /// Sample a rendered lap at a fixed cadence and build a (distance, speed) series.
    /// Distance is cumulative equirectangular metres (`GateGeometry.distanceMeters`) between
    /// successive sampled coordinates; speed is `sample.speed * 3.6` (m/s -> km/h, negatives clamped).
    static func build(_ lap: RenderedLap, sampleInterval: SessionTime = 0.5) -> [SpeedTracePoint] {
        guard lap.lapEnd > lap.lapStart, sampleInterval > 0 else { return [] }

        // Sample times: lapStart, +interval, ..., then lapEnd inclusive.
        var times: [SessionTime] = []
        var time = lap.lapStart
        while time < lap.lapEnd {
            times.append(time)
            time += sampleInterval
        }
        times.append(lap.lapEnd)

        var points: [SpeedTracePoint] = []
        points.reserveCapacity(times.count)
        var cumulative = 0.0
        var previous: CLLocationCoordinate2D?
        for sampleTime in times {
            let s = lap.sample(atSessionTime: sampleTime)
            if let p = previous {
                cumulative += GateGeometry.distanceMeters(latA: p.latitude, lonA: p.longitude,
                                                          latB: s.coordinate.latitude,
                                                          lonB: s.coordinate.longitude)
            }
            previous = s.coordinate
            points.append(SpeedTracePoint(distance: cumulative,
                                          speedKmh: max(0, s.speed) * 3.6,
                                          t: sampleTime))
        }
        return points
    }

    /// Cumulative distance at a given session time, for placing the replay marker.
    /// Clamps to the series' endpoints; returns nil for an empty series.
    static func markerDistance(_ points: [SpeedTracePoint], at t: SessionTime) -> Double? {
        guard let first = points.first, let last = points.last else { return nil }
        if t <= first.t { return first.distance }
        if t >= last.t { return last.distance }
        for i in 1..<points.count {
            let a = points[i - 1]
            let b = points[i]
            if t <= b.t {
                let span = b.t - a.t
                guard span > 0 else { return a.distance }
                let f = (t - a.t) / span
                return a.distance + (b.distance - a.distance) * f
            }
        }
        return last.distance
    }
}

// MARK: - Chart view

/// Speed (km/h) vs cumulative distance (m) for the selected lap, with a dashed
/// RuleMark tracking the ReplayController play head. The series is built once in
/// `init`, so `replay.t` updates only reposition the marker (no line rebuild).
struct SpeedTraceChart: View {
    let lap: RenderedLap
    @ObservedObject var replay: ReplayController
    private let series: [SpeedTracePoint]

    init(lap: RenderedLap, replay: ReplayController) {
        self.lap = lap
        self._replay = ObservedObject(wrappedValue: replay)
        self.series = SpeedTraceSeries.build(lap)
    }

    var body: some View {
        let markerX = SpeedTraceSeries.markerDistance(series, at: replay.t)
        Chart {
            ForEach(series, id: \.t) { point in
                LineMark(
                    x: .value("Distance", point.distance),
                    y: .value("Speed", point.speedKmh)
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(Color.accentColor)
            }
            if let markerX {
                RuleMark(x: .value("Now", markerX))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .foregroundStyle(.secondary)
            }
        }
        .chartXAxisLabel("Distance (m)")
        .chartYAxisLabel("Speed (km/h)")
        .chartYScale(domain: .automatic(includesZero: true))
        .frame(height: 180)
        .accessibilityLabel("Speed trace, km/h versus distance")
    }
}
