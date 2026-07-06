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

    /// Interpolated speed (km/h) at a given session time, for the on-line head cursor.
    /// Clamps to the series' endpoints; returns nil for an empty series.
    static func markerSpeed(_ points: [SpeedTracePoint], at t: SessionTime) -> Double? {
        guard let first = points.first, let last = points.last else { return nil }
        if t <= first.t { return first.speedKmh }
        if t >= last.t { return last.speedKmh }
        for i in 1..<points.count {
            let a = points[i - 1]
            let b = points[i]
            if t <= b.t {
                let span = b.t - a.t
                guard span > 0 else { return a.speedKmh }
                let f = (t - a.t) / span
                return a.speedKmh + (b.speedKmh - a.speedKmh) * f
            }
        }
        return last.speedKmh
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
        let markerSpeed = SpeedTraceSeries.markerSpeed(series, at: replay.t)
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack {
                Text("Speed").microlabel()
                Spacer()
                Text("km/h · m").microlabel()
            }
            if series.isEmpty {
                emptyState
            } else {
                chart(markerX: markerX, markerSpeed: markerSpeed)
            }
        }
        .lcCard()
    }

    @ViewBuilder
    private func chart(markerX: Double?, markerSpeed: Double?) -> some View {
        Chart {
            ForEach(series, id: \.t) { point in
                AreaMark(
                    x: .value("Distance", point.distance),
                    y: .value("Speed", point.speedKmh)
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(areaFill)
                LineMark(
                    x: .value("Distance", point.distance),
                    y: .value("Speed", point.speedKmh)
                )
                .interpolationMethod(.catmullRom)
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .foregroundStyle(Theme.Palette.accent)
            }
            if let markerX {
                RuleMark(x: .value("Now", markerX))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .foregroundStyle(Theme.Palette.accent.opacity(0.8))
            }
            // On-line head cursor: papaya dot pinned to the current replay position.
            if let markerX, let markerSpeed {
                PointMark(
                    x: .value("Now", markerX),
                    y: .value("Speed", markerSpeed)
                )
                .symbolSize(60)
                .foregroundStyle(Theme.Palette.accent)
            }
        }
        .chartXAxis {
            AxisMarks { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Theme.Palette.hairline2)
                AxisTick(stroke: StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Theme.Palette.hairline)
                AxisValueLabel()
                    .font(Theme.Typo.mono(9))
                    .foregroundStyle(Theme.Palette.muted)
            }
        }
        .chartYAxis {
            AxisMarks { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Theme.Palette.hairline2)
                AxisTick(stroke: StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Theme.Palette.hairline)
                AxisValueLabel()
                    .font(Theme.Typo.mono(9))
                    .foregroundStyle(Theme.Palette.muted)
            }
        }
        .chartXAxisLabel("Distance (m)")
        .chartYAxisLabel("Speed (km/h)")
        .chartYScale(domain: .automatic(includesZero: true))
        .frame(height: 180)
        .accessibilityLabel("Speed trace, km/h versus distance")
    }

    /// Graceful placeholder when a lap has no sampled telemetry to plot.
    private var emptyState: some View {
        VStack(spacing: Theme.Space.xs) {
            Text("No speed trace")
                .font(Theme.Typo.body(13, .semibold))
                .foregroundStyle(Theme.Palette.muted)
            Text("This lap has no sampled telemetry yet.")
                .font(Theme.Typo.body(11))
                .foregroundStyle(Theme.Palette.faint)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 180)
    }

    /// Subtle papaya wash under the "your line" trace (fades to transparent at the baseline).
    private var areaFill: LinearGradient {
        LinearGradient(
            colors: [Theme.Palette.accent.opacity(0.28), Theme.Palette.accent.opacity(0.02)],
            startPoint: .top, endPoint: .bottom
        )
    }
}
