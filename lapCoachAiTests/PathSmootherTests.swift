// PathSmootherTests.swift
// LapCoachAI - centripetal Catmull-Rom smoother: interpolation, densification, no-overshoot.

import Testing
import CoreLocation
@testable import lapCoachAi

@Suite struct PathSmootherTests {

    // Output passes through every control point, in order, and densifies by ~k per segment.
    @Test func passesThroughAllControlPointsInOrder() {
        let k = 4
        let points = [
            CLLocationCoordinate2D(latitude: 37.0000, longitude: -122.0000),
            CLLocationCoordinate2D(latitude: 37.0004, longitude: -121.9990),
            CLLocationCoordinate2D(latitude: 37.0002, longitude: -121.9980),
            CLLocationCoordinate2D(latitude: 37.0006, longitude: -121.9970),
            CLLocationCoordinate2D(latitude: 37.0003, longitude: -121.9960),
        ]

        let smoothed = PathSmoother.smooth(points, subdivisions: k)

        // Densification: one seed point + k points per segment.
        #expect(smoothed.count == 1 + (points.count - 1) * k)

        // Every input reappears, in order, at its segment boundary. The smoother lands exactly
        // on each control point (P2 of each span), so equality is exact — no epsilon needed.
        for (i, p) in points.enumerated() {
            let s = smoothed[i * k]
            #expect(s.latitude == p.latitude)
            #expect(s.longitude == p.longitude)
        }
    }

    // On a hairpin — three ~collinear fixes, a sharp apex, then a return — the centripetal
    // spline stays inside a bounded envelope of the control polygon: no overshoot, no loop.
    @Test func hairpinStaysWithinBoundedEnvelope() {
        let points = [
            CLLocationCoordinate2D(latitude: 37.0000, longitude: -122.0000),
            CLLocationCoordinate2D(latitude: 37.0000, longitude: -121.9990),
            CLLocationCoordinate2D(latitude: 37.0000, longitude: -121.9980),  // ~collinear so far
            CLLocationCoordinate2D(latitude: 37.0005, longitude: -121.9975),  // sharp apex
            CLLocationCoordinate2D(latitude: 37.0000, longitude: -121.9985),  // hairpin return
        ]

        let smoothed = PathSmoother.smooth(points)   // default k = 4

        let lats = points.map(\.latitude)
        let lons = points.map(\.longitude)
        let latMin = lats.min()!, latMax = lats.max()!
        let lonMin = lons.min()!, lonMax = lons.max()!

        // 30% of each axis span. Comfortably above centripetal Catmull-Rom's mild overshoot
        // (< ~15% at unevenly-spaced fixes) yet far below the swing a cusp/loop or uniform-CR
        // overshoot would produce — so this fails loudly on a regression to a looping spline.
        let latPad = 0.30 * (latMax - latMin)
        let lonPad = 0.30 * (lonMax - lonMin)

        for p in smoothed {
            #expect(p.latitude  >= latMin - latPad)
            #expect(p.latitude  <= latMax + latPad)
            #expect(p.longitude >= lonMin - lonPad)
            #expect(p.longitude <= lonMax + lonPad)
        }
    }

    // Fewer than two points: nothing to interpolate — return the input unchanged.
    @Test func fewerThanTwoPointsReturnsInput() {
        #expect(PathSmoother.smooth([]).isEmpty)

        let single = [CLLocationCoordinate2D(latitude: 12.34, longitude: 56.78)]
        let out = PathSmoother.smooth(single)
        #expect(out.count == 1)
        #expect(out[0].latitude == single[0].latitude)
        #expect(out[0].longitude == single[0].longitude)
    }
}
