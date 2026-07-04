// SectorGating.swift
// LapCoachAI - Auto-places the sector-1 and sector-2 boundary gates at equal-thirds of the
// reference lap's along-track distance, each perpendicular to the local travel heading.

import Foundation

enum SectorGating {

    /// Two sector-boundary `GateLine`s at ⅓ and ⅔ of the reference lap's along-track distance,
    /// each `width` metres wide and perpendicular to the local travel heading at that point.
    /// Returns `nil` (degeneracy guard) when the lap has fewer than two fixes or its total
    /// along-track distance is below `minDistanceMeters` (a stationary / idling / too-short lap) —
    /// the caller then falls back to the raw/smoothed line with no sector shading.
    static func sectorGates(referenceLap: [GPSSample],
                            width: Double = 20,
                            minDistanceMeters: Double = 200) -> (s1: GateLine, s2: GateLine)? {
        guard referenceLap.count >= 2 else { return nil }

        // cumulative[i] = along-track distance from the first fix to fix i.
        var cumulative = [Double](repeating: 0, count: referenceLap.count)
        for i in 1..<referenceLap.count {
            let step = GateGeometry.distanceMeters(latA: referenceLap[i - 1].latitude,
                                                   lonA: referenceLap[i - 1].longitude,
                                                   latB: referenceLap[i].latitude,
                                                   lonB: referenceLap[i].longitude)
            cumulative[i] = cumulative[i - 1] + step
        }

        let total = cumulative[cumulative.count - 1]
        guard total >= minDistanceMeters else { return nil }

        let s1 = gate(at: total / 3.0, referenceLap: referenceLap, cumulative: cumulative, width: width)
        let s2 = gate(at: 2.0 * total / 3.0, referenceLap: referenceLap, cumulative: cumulative, width: width)
        return (s1, s2)
    }

    /// The gate at cumulative along-track distance `targetD`: linearly interpolate the coordinate
    /// between the bracketing fixes, take the bracketing segment's compass bearing as the local
    /// heading, and build a `width`-metre line perpendicular to it via `GateGeometry.gateEndpoints`.
    private static func gate(at targetD: Double,
                             referenceLap: [GPSSample],
                             cumulative: [Double],
                             width: Double) -> GateLine {
        // Bracketing segment [i, i+1] with cumulative[i] <= targetD <= cumulative[i+1].
        var i = 0
        while i < referenceLap.count - 2 && cumulative[i + 1] < targetD {
            i += 1
        }
        let p0 = referenceLap[i]
        let p1 = referenceLap[i + 1]
        let segLen = cumulative[i + 1] - cumulative[i]
        let frac = segLen > 0 ? (targetD - cumulative[i]) / segLen : 0
        let lat = p0.latitude + (p1.latitude - p0.latitude) * frac
        let lon = p0.longitude + (p1.longitude - p0.longitude) * frac

        let bearing = compassBearing(fromLat: p0.latitude, fromLon: p0.longitude,
                                     toLat: p1.latitude, toLon: p1.longitude)
        let ends = GateGeometry.gateEndpoints(centerLat: lat, centerLon: lon,
                                              courseDegrees: bearing, width: width)
        return GateLine(aLat: ends.aLat, aLon: ends.aLon,
                        bLat: ends.bLat, bLon: ends.bLon,
                        expectedBearing: bearing)
    }

    /// Compass bearing (degrees clockwise from north, `0..<360`) of the segment `from → to`,
    /// using the same local equirectangular convention as `GateGeometry` (east ∝ cosφ·Δλ,
    /// north ∝ Δφ); the shared R·π/180 factor cancels inside `atan2`.
    private static func compassBearing(fromLat: Double, fromLon: Double,
                                       toLat: Double, toLon: Double) -> Double {
        let cosLat = cos(fromLat * .pi / 180.0)
        let dEast = (toLon - fromLon) * cosLat
        let dNorth = (toLat - fromLat)
        var deg = atan2(dEast, dNorth) * 180.0 / .pi
        if deg < 0 { deg += 360 }
        return deg
    }
}
