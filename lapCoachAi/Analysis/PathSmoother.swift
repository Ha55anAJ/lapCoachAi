// PathSmoother.swift
// LapCoachAI - Pure centripetal Catmull-Rom spline over GPS coordinates (SP2 §5.6).
// Densifies a coarse ~1 Hz racing line into a smooth, cusp-free path that interpolates
// through every fix. Planar (lat/lon) approximation — exact enough at track scale.
// Centripetal (alpha = 0.5) is chosen over uniform Catmull-Rom because it provably yields
// no cusps or self-intersecting loops at unevenly-spaced fixes (guaranteed at hairpins,
// where ~1 Hz fixes are 3-5x farther apart). It does not denoise GPS jitter.

import CoreLocation

nonisolated enum PathSmoother {

    /// Centripetal Catmull-Rom (alpha = 0.5) through every input point, `k` subdivisions per
    /// segment. Endpoints are duplicated (clamped) so the curve begins/ends exactly on the
    /// first/last control point. Returns the input unchanged for fewer than two points.
    static func smooth(_ points: [CLLocationCoordinate2D], subdivisions k: Int = 4) -> [CLLocationCoordinate2D] {
        guard points.count >= 2 else { return points }
        let steps = max(1, k)

        var out: [CLLocationCoordinate2D] = []
        out.reserveCapacity(1 + (points.count - 1) * steps)
        out.append(points[0])

        for i in 0..<(points.count - 1) {
            // Duplicate the endpoints by clamping the phantom neighbours P0 / P3.
            let p0 = points[max(i - 1, 0)]
            let p1 = points[i]
            let p2 = points[i + 1]
            let p3 = points[min(i + 2, points.count - 1)]

            // Centripetal knot spacing: t_{j+1} = t_j + |P_{j+1} - P_j| ^ alpha, alpha = 0.5.
            let t0 = 0.0
            let t1 = t0 + knotDelta(p0, p1)
            let t2 = t1 + knotDelta(p1, p2)
            let t3 = t2 + knotDelta(p2, p3)

            for step in 1...steps {
                if step == steps {
                    out.append(p2)   // land exactly on the control point (no float drift)
                } else {
                    let u = Double(step) / Double(steps)
                    let t = t1 + u * (t2 - t1)
                    out.append(interpolate(t, p0, p1, p2, p3, t0, t1, t2, t3))
                }
            }
        }
        return out
    }

    // MARK: - Geometry

    private static let alpha = 0.5

    /// Centripetal knot delta between two coordinates: planar lat/lon distance raised to alpha.
    private static func knotDelta(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let dLat = b.latitude - a.latitude
        let dLon = b.longitude - a.longitude
        let dist = (dLat * dLat + dLon * dLon).squareRoot()
        return pow(dist, alpha)
    }

    /// Barry-Goldman pyramidal evaluation of the P1->P2 span at knot value `t`. Each `lerp`
    /// guards a zero-length knot interval (duplicated endpoints / coincident fixes).
    private static func interpolate(_ t: Double,
                                    _ p0: CLLocationCoordinate2D, _ p1: CLLocationCoordinate2D,
                                    _ p2: CLLocationCoordinate2D, _ p3: CLLocationCoordinate2D,
                                    _ t0: Double, _ t1: Double, _ t2: Double, _ t3: Double) -> CLLocationCoordinate2D {
        let a1 = lerp(p0, p1, t0, t1, t)
        let a2 = lerp(p1, p2, t1, t2, t)
        let a3 = lerp(p2, p3, t2, t3, t)
        let b1 = lerp(a1, a2, t0, t2, t)
        let b2 = lerp(a2, a3, t1, t3, t)
        return lerp(b1, b2, t1, t2, t)
    }

    /// Linear blend of `a`->`b` over the knot span [ta, tb] at `t`. Collapses to `b` for a
    /// degenerate span (ta == tb), which arises from the duplicated endpoints and from any
    /// coincident consecutive fixes — keeping the spline defined without dividing by zero.
    private static func lerp(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D,
                             _ ta: Double, _ tb: Double, _ t: Double) -> CLLocationCoordinate2D {
        guard tb != ta else { return b }
        let w = (t - ta) / (tb - ta)
        return CLLocationCoordinate2D(
            latitude: a.latitude + (b.latitude - a.latitude) * w,
            longitude: a.longitude + (b.longitude - a.longitude) * w)
    }
}
