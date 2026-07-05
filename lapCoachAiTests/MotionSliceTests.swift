// MotionSliceTests.swift
// LapCoachAI (SP3b) — gravity axis, smoothing, alignment (spec §5.1).

import Testing
import simd
import CoreLocation
@testable import lapCoachAi

@Suite struct MotionSliceTests {

    private let identity = SIMD4<Float>(1, 0, 0, 0)

    @Test func gravityUnitIdentityPointsDownDeviceZ() {
        let g = MotionSlice.gravityUnit(identity)
        #expect(abs(g.x) < 1e-5 && abs(g.y) < 1e-5 && abs(g.z + 1) < 1e-5)   // (0,0,-1)
    }

    @Test func gravityUnit90AboutXRotatesToY() {
        // q = 90° about device X = (cos45, sin45, 0, 0). Reference-down (0,0,-1) → (0,1,0).
        let q = SIMD4<Float>(0.7071068, 0.7071068, 0, 0)
        let g = MotionSlice.gravityUnit(q)
        #expect(abs(g.x) < 1e-4 && abs(g.y - 1) < 1e-4 && abs(g.z) < 1e-4)
    }

    @Test func smoothedGravityRejectsATransientTilt() {
        // 200 samples of steady (0,0,-1) with a 10-sample tilt spike; the low-pass should stay ≈ down.
        var s: [MotionSample] = (0..<200).map {
            MotionSample(t: Double($0) * 0.01, userAccel: .zero, rotationRate: .zero, attitude: identity)
        }
        for i in 95..<105 {   // inject a tilt: gravity swings toward +Y (attitude 90° about X)
            s[i].attitude = SIMD4<Float>(0.7071068, 0.7071068, 0, 0)
        }
        let g = MotionSlice.smoothedGravity(s, tau: 3.0)
        // At the spike centre the smoothed gravity is still mostly down, not fully tilted to +Y.
        #expect(g[100].z < -0.7)
        #expect(g[100].y < 0.5)
    }

    @Test func alignInterpolatesSpeedCourseAndStationOntoMotionTimes() {
        // GPS at 1 Hz: s grows 10 m/s, speed 10, course 90. Motion at 0.5 s should read s≈5, speed≈10.
        let gps: [GPSSample] = (0...3).map { i in
            GPSSample(t: Double(i), latitude: 45, longitude: 0, altitude: 0, speed: 10, speedAccuracy: 1,
                      course: 90, courseAccuracy: 2, horizontalAccuracy: 3, verticalAccuracy: 3)
        }
        let projected: [AlongTrack.ProjectedFix] = (0...3).map {
            AlongTrack.ProjectedFix(s: Double($0) * 10, t: Double($0), speed: 10, crossTrack: 0)
        }
        let motion: [MotionSample] = [MotionSample(t: 0.5, userAccel: .zero, rotationRate: .zero,
                                                   attitude: identity)]
        let a = MotionSlice.align(motion: motion, projected: projected, gps: gps)
        #expect(a.count == 1)
        #expect(abs(a[0].s - 5) < 0.01)
        #expect(abs(a[0].vGps - 10) < 0.01)
        #expect(abs(a[0].course - 90) < 0.01)
    }
}
