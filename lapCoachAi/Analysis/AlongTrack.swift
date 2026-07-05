// AlongTrack.swift
// LapCoachAI (SP3a) — the shared along-track station. One definition of "distance along
// the lap" (cumulative equirectangular metres), extracted from SectorGating so the corner
// detector, the resampler, and the delta all agree. Spec §5.1.

import Foundation
import CoreLocation

enum AlongTrack {

    /// `result[i]` = cumulative equirectangular metres from `coords[0]` to `coords[i]`
    /// (result[0] == 0). Returns `[]` for empty input and `[0]` for a single point.
    static func cumulativeDistances(_ coords: [CLLocationCoordinate2D]) -> [Double] {
        guard coords.count >= 2 else { return coords.isEmpty ? [] : [0] }
        var cumulative = [Double](repeating: 0, count: coords.count)
        for i in 1..<coords.count {
            let step = GateGeometry.distanceMeters(latA: coords[i - 1].latitude,
                                                   lonA: coords[i - 1].longitude,
                                                   latB: coords[i].latitude,
                                                   lonB: coords[i].longitude)
            cumulative[i] = cumulative[i - 1] + step
        }
        return cumulative
    }

    struct Projection: Equatable { var s: Double; var crossTrack: Double; var ambiguous: Bool }
    struct ProjectedFix: Equatable { var s: Double; var t: SessionTime; var speed: Double; var crossTrack: Double }

    /// Project `coord` onto the centerline, returning its arc-length station `s` and perpendicular
    /// cross-track (metres). Search is limited to the forward window `[nearPrevS, nearPrevS+window]`
    /// (wrapping past total length L at the seam; whole-line when `nearPrevS == nil`) and prefers
    /// segments whose tangent bearing agrees with `course`. `ambiguous == true` when no in-window
    /// segment agrees on heading (nearest overall is returned as a fallback).
    static func project(_ coord: CLLocationCoordinate2D, course: Double,
                        ontoCenterline centerline: [CLLocationCoordinate2D],
                        cumulative: [Double], nearPrevS: Double?,
                        windowMeters: Double = 80, headingToleranceDegrees: Double = 90) -> Projection {
        guard centerline.count >= 2, cumulative.count == centerline.count else {
            return Projection(s: nearPrevS ?? 0, crossTrack: 0, ambiguous: true)
        }
        let total = cumulative[cumulative.count - 1]

        var bestAgree: (s: Double, cross: Double)?     // heading-agreeing candidate, min cross-track
        var bestAny: (s: Double, cross: Double)?       // any candidate, min cross-track

        for i in 0..<(centerline.count - 1) {
            let segMidS = (cumulative[i] + cumulative[i + 1]) / 2
            if let prev = nearPrevS, !withinForwardWindow(segMidS, from: prev, window: windowMeters, total: total) {
                continue
            }
            let foot = footOfPerpendicular(coord, a: centerline[i], b: centerline[i + 1])
            let s = cumulative[i] + foot.fraction * (cumulative[i + 1] - cumulative[i])
            let candidate = (s: s, cross: foot.crossTrack)
            if bestAny == nil || candidate.cross < bestAny!.cross { bestAny = candidate }

            if course >= 0 {
                let segBearing = segmentBearing(a: centerline[i], b: centerline[i + 1])
                if GateGeometry.angularDifference(segBearing, course) <= headingToleranceDegrees {
                    if bestAgree == nil || candidate.cross < bestAgree!.cross { bestAgree = candidate }
                }
            }
        }

        // If the window excluded everything (sparse/near-seam), fall back to a whole-line search once.
        if bestAny == nil, nearPrevS != nil {
            return project(coord, course: course, ontoCenterline: centerline,
                           cumulative: cumulative, nearPrevS: nil,
                           windowMeters: windowMeters, headingToleranceDegrees: headingToleranceDegrees)
        }
        if let agree = bestAgree {
            return Projection(s: agree.s, crossTrack: agree.cross, ambiguous: false)
        }
        let any = bestAny ?? (s: nearPrevS ?? 0, cross: 0)
        return Projection(s: any.s, crossTrack: any.cross, ambiguous: true)
    }

    /// Project a whole lap's fixes onto the centerline, seeding each search from the prior fix's
    /// station. Heading is `course` when valid, else the previous→current travel bearing.
    static func projectLap(_ fixes: [GPSSample],
                           ontoCenterline centerline: [CLLocationCoordinate2D],
                           cumulative: [Double], windowMeters: Double = 80) -> [ProjectedFix] {
        var out: [ProjectedFix] = []
        out.reserveCapacity(fixes.count)
        var prevS: Double?
        for (i, f) in fixes.enumerated() {
            let course: Double
            if f.course >= 0 {
                course = f.course
            } else if i > 0 {
                let east = (f.longitude - fixes[i - 1].longitude) * cos(f.latitude * .pi / 180)
                course = GateGeometry.bearing(east: east, north: f.latitude - fixes[i - 1].latitude)
            } else {
                course = -1
            }
            let coord = CLLocationCoordinate2D(latitude: f.latitude, longitude: f.longitude)
            let p = project(coord, course: course, ontoCenterline: centerline,
                            cumulative: cumulative, nearPrevS: prevS, windowMeters: windowMeters)
            out.append(ProjectedFix(s: p.s, t: f.t, speed: f.speed, crossTrack: p.crossTrack))
            prevS = p.s
        }
        return out
    }

    // MARK: - Projection helpers

    /// True when `s` lies within `window` metres ahead of `from`, allowing one wrap past `total`.
    private static func withinForwardWindow(_ s: Double, from: Double, window: Double, total: Double) -> Bool {
        var ahead = s - from
        if ahead < -total / 2 { ahead += total }        // wrap the seam
        else if ahead > total / 2 { ahead -= total }
        return ahead >= -window * 0.25 && ahead <= window    // small backward slack for jitter
    }

    /// Compass bearing (0°=N, clockwise) of the segment a→b.
    private static func segmentBearing(a: CLLocationCoordinate2D, b: CLLocationCoordinate2D) -> Double {
        let east = (b.longitude - a.longitude) * cos((a.latitude + b.latitude) / 2 * .pi / 180)
        return GateGeometry.bearing(east: east, north: b.latitude - a.latitude)
    }

    /// Foot of perpendicular from `p` to segment a→b in the local tangent plane centred at `p`.
    /// Returns the clamped fraction along a→b and the cross-track distance (metres).
    private static func footOfPerpendicular(_ p: CLLocationCoordinate2D,
                                            a: CLLocationCoordinate2D,
                                            b: CLLocationCoordinate2D) -> (fraction: Double, crossTrack: Double) {
        let cosLat = cos(p.latitude * .pi / 180)
        let R = GateGeometry.earthRadius
        func xy(_ c: CLLocationCoordinate2D) -> (x: Double, y: Double) {
            (x: (c.longitude - p.longitude) * .pi / 180 * cosLat * R,
             y: (c.latitude - p.latitude) * .pi / 180 * R)
        }
        let A = xy(a), B = xy(b)                              // P is the origin
        let abx = B.x - A.x, aby = B.y - A.y
        let len2 = abx * abx + aby * aby
        guard len2 > 1e-9 else { return (0, (A.x * A.x + A.y * A.y).squareRoot()) }
        var u = -(A.x * abx + A.y * aby) / len2              // (P−A)·(B−A)/|B−A|², P=origin
        u = min(max(u, 0), 1)
        let fx = A.x + u * abx, fy = A.y + u * aby           // foot point
        return (u, (fx * fx + fy * fy).squareRoot())
    }
}
