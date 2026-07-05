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
}
