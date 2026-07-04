// LapGeometry.swift
// LapCoachAI (SP2) — the telemetry↔view bridge. Turns a lap's raw GPS slice into a
// RenderedLap: raw + centripetal-smoothed coordinates, speed-bucketed colour runs
// (RLE-coalesced for MapPolyline), per-sector segmentation from the sector crossing
// times, a padded camera region, and an interpolating replay sampler. Spec §5.6.

import Foundation
import CoreLocation
import MapKit

/// A maximal run of consecutive smoothed coordinates sharing one speed bucket and one sector.
/// Adjacent runs share their boundary vertex, so the emitted MapPolylines tile the path with no gap.
struct ColorRun: Equatable {
    var bucket: Int
    var sector: Int
    var coordinates: [CLLocationCoordinate2D]

    static func == (lhs: ColorRun, rhs: ColorRun) -> Bool {
        guard lhs.bucket == rhs.bucket, lhs.sector == rhs.sector,
              lhs.coordinates.count == rhs.coordinates.count else { return false }
        for (a, b) in zip(lhs.coordinates, rhs.coordinates)
        where a.latitude != b.latitude || a.longitude != b.longitude {
            return false
        }
        return true
    }
}

struct RenderedLap {
    var lapNumber: Int
    var rawCoordinates: [CLLocationCoordinate2D]
    var smoothed: [CLLocationCoordinate2D]
    var runs: [ColorRun]
    var region: MKCoordinateRegion
    var lapStart: SessionTime
    var lapEnd: SessionTime

    // Replay backing: the raw fixes (for interpolation) and the two sector crossing
    // session-times (nil when there are no gates or a gate was not cleanly crossed).
    private let fixes: [GPSSample]
    private let s1CrossT: SessionTime?
    private let s2CrossT: SessionTime?

    init(lapNumber: Int,
         rawCoordinates: [CLLocationCoordinate2D],
         smoothed: [CLLocationCoordinate2D],
         runs: [ColorRun],
         region: MKCoordinateRegion,
         lapStart: SessionTime,
         lapEnd: SessionTime,
         fixes: [GPSSample],
         s1CrossT: SessionTime?,
         s2CrossT: SessionTime?) {
        self.lapNumber = lapNumber
        self.rawCoordinates = rawCoordinates
        self.smoothed = smoothed
        self.runs = runs
        self.region = region
        self.lapStart = lapStart
        self.lapEnd = lapEnd
        self.fixes = fixes
        self.s1CrossT = s1CrossT
        self.s2CrossT = s2CrossT
    }

    /// Sector (1/2/3) for a session-time, from the sector crossing times.
    /// Sector 1 before the S1 crossing, 2 between S1 and S2, 3 after S2; 1 when there are no gates.
    static func sector(at t: SessionTime, s1CrossT: SessionTime?, s2CrossT: SessionTime?) -> Int {
        guard let s1 = s1CrossT else { return 1 }
        if t < s1 { return 1 }
        guard let s2 = s2CrossT else { return 2 }
        return t < s2 ? 2 : 3
    }

    /// Interpolated replay sample: linear coordinate/speed between the bracketing raw fixes,
    /// plus the current sector. Clamps to the endpoints outside [firstFix.t, lastFix.t].
    func sample(atSessionTime t: SessionTime) -> (coordinate: CLLocationCoordinate2D, speed: Double, sector: Int) {
        let sector = Self.sector(at: t, s1CrossT: s1CrossT, s2CrossT: s2CrossT)
        guard let first = fixes.first else {
            return (region.center, 0, sector)
        }
        guard fixes.count > 1, let last = fixes.last else {
            return (CLLocationCoordinate2D(latitude: first.latitude, longitude: first.longitude),
                    max(0, first.speed), sector)
        }
        if t <= first.t {
            return (CLLocationCoordinate2D(latitude: first.latitude, longitude: first.longitude),
                    max(0, first.speed), sector)
        }
        if t >= last.t {
            return (CLLocationCoordinate2D(latitude: last.latitude, longitude: last.longitude),
                    max(0, last.speed), sector)
        }
        var lo = 0
        for i in 1..<fixes.count where fixes[i].t >= t { lo = i - 1; break }
        let a = fixes[lo], b = fixes[lo + 1]
        let span = b.t - a.t
        let f = span > 0 ? (t - a.t) / span : 0
        let lat = a.latitude + (b.latitude - a.latitude) * f
        let lon = a.longitude + (b.longitude - a.longitude) * f
        let sa = max(0, a.speed), sb = max(0, b.speed)
        return (CLLocationCoordinate2D(latitude: lat, longitude: lon), sa + (sb - sa) * f, sector)
    }
}

enum LapGeometryBuilder {

    static func build(lap: LapData,
                      gps: [GPSSample],
                      sectorGates: (s1: GateLine, s2: GateLine)?,
                      buckets: Int = 7,
                      subdivisions: Int = 4) -> RenderedLap {

        let lapStart = lap.startT ?? gps.first?.t ?? 0
        let lapEnd = lap.endT ?? gps.last?.t ?? lapStart

        let rawCoordinates = gps.map {
            CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
        }
        let smoothed = PathSmoother.smooth(rawCoordinates, subdivisions: subdivisions)

        // vMax = the lap's max valid speed; floored so the ramp never divides by zero.
        let vMax = max(gps.compactMap { $0.speed >= 0 ? $0.speed : nil }.max() ?? 0, 0.001)

        // Sector crossing session-times via the shared timing engine
        // (nil if no gates, or a gate was not cleanly crossed).
        var s1CrossT: SessionTime?
        var s2CrossT: SessionTime?
        if let gates = sectorGates {
            let times = SectorTimingEngine.sectorTimes(lap: gps, lapStart: lapStart, lapEnd: lapEnd,
                                                       s1: gates.s1, s2: gates.s2)
            if let s1 = times.s1 {
                s1CrossT = lapStart + s1
                if let s2 = times.s2 { s2CrossT = lapStart + s1 + s2 }
            }
        }

        let runs = colorRuns(smoothed: smoothed, gps: gps, vMax: vMax, buckets: buckets,
                             s1CrossT: s1CrossT, s2CrossT: s2CrossT)

        return RenderedLap(lapNumber: lap.lapNumber,
                           rawCoordinates: rawCoordinates,
                           smoothed: smoothed,
                           runs: runs,
                           region: boundingRegion(rawCoordinates),
                           lapStart: lapStart,
                           lapEnd: lapEnd,
                           fixes: gps,
                           s1CrossT: s1CrossT,
                           s2CrossT: s2CrossT)
    }

    // MARK: - Colour run-length encoding

    /// Each smoothed point takes its speed bucket and sector from its nearest raw fix (that fix's
    /// speed → bucket; that fix's time → sector). Consecutive points sharing (bucket, sector)
    /// coalesce; runs overlap by one bridge vertex so they tile the path with no gap.
    private static func colorRuns(smoothed: [CLLocationCoordinate2D],
                                  gps: [GPSSample],
                                  vMax: Double,
                                  buckets: Int,
                                  s1CrossT: SessionTime?,
                                  s2CrossT: SessionTime?) -> [ColorRun] {
        guard !smoothed.isEmpty, !gps.isEmpty else { return [] }

        let keys: [(bucket: Int, sector: Int)] = smoothed.map { p in
            var bestI = 0
            var bestD = Double.greatestFiniteMagnitude
            for i in gps.indices {
                let d = GateGeometry.distanceMeters(latA: p.latitude, lonA: p.longitude,
                                                    latB: gps[i].latitude, lonB: gps[i].longitude)
                if d < bestD { bestD = d; bestI = i }
            }
            let fix = gps[bestI]
            return (SpeedColorRamp.bucket(speed: fix.speed, vMax: vMax, buckets: buckets),
                    RenderedLap.sector(at: fix.t, s1CrossT: s1CrossT, s2CrossT: s2CrossT))
        }

        var runs: [ColorRun] = []
        var runStart = 0
        for j in 1..<smoothed.count where keys[j] != keys[j - 1] {
            runs.append(ColorRun(bucket: keys[runStart].bucket, sector: keys[runStart].sector,
                                 coordinates: Array(smoothed[runStart...j])))   // include the change point as bridge
            runStart = j
        }
        runs.append(ColorRun(bucket: keys[runStart].bucket, sector: keys[runStart].sector,
                             coordinates: Array(smoothed[runStart...])))
        return runs
    }

    // MARK: - Camera framing

    /// Axis-aligned bounding region of the coordinates, padded, with a small span floor.
    static func boundingRegion(_ coords: [CLLocationCoordinate2D],
                               paddingFactor: Double = 1.3,
                               minSpan: Double = 0.0005) -> MKCoordinateRegion {
        guard let first = coords.first else {
            return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 0, longitude: 0),
                                      span: MKCoordinateSpan(latitudeDelta: minSpan, longitudeDelta: minSpan))
        }
        var minLat = first.latitude, maxLat = first.latitude
        var minLon = first.longitude, maxLon = first.longitude
        for c in coords {
            minLat = min(minLat, c.latitude); maxLat = max(maxLat, c.latitude)
            minLon = min(minLon, c.longitude); maxLon = max(maxLon, c.longitude)
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2,
                                            longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max((maxLat - minLat) * paddingFactor, minSpan),
                                    longitudeDelta: max((maxLon - minLon) * paddingFactor, minSpan))
        return MKCoordinateRegion(center: center, span: span)
    }
}
