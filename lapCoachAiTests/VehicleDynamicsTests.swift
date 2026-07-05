// VehicleDynamicsTests.swift
// LapCoachAI (SP3b) — GPS longitudinal + gyro lateral G, invalid-speed gaps (spec §5.2).

import Testing
import simd
@testable import lapCoachAi

@Suite struct VehicleDynamicsTests {

    // Flat device: gravity straight down (0,0,-1). Yaw about vertical = rotationRate.z.
    private func flat(t: Double, yawRate: Float, accel: SIMD3<Float> = .zero, v: Double) -> AlignedMotion {
        AlignedMotion(t: t, s: 0, userAccel: accel, rotationRate: SIMD3<Float>(0, 0, yawRate),
                      gravity: SIMD3<Float>(0, 0, -1), vGps: v, course: 90)
    }

    @Test func constantYawGivesExpectedLateralG() {
        // ωvert = rotationRate·gravity = zr·(-1). latG = v·ωvert/g0. v=20, zr=0.5 → ωvert=-0.5 → latG=-20*0.5/9.80665.
        let a = (0..<50).map { flat(t: Double($0) * 0.01, yawRate: 0.5, v: 20) }
        let d = VehicleDynamics.compute(a)
        let expected = 20.0 * (-0.5) / VehicleDynamics.g0
        #expect(abs(d[25].latG - expected) < 0.02)
    }

    @Test func gpsDecelGivesNegativeLongitudinalG() {
        // Speed ramps 20→10 m/s over 1 s → a_lon = -10 m/s² → lonG ≈ -1.02 g.
        let n = 100
        let a = (0..<n).map { i -> AlignedMotion in
            let t = Double(i) * 0.01
            return flat(t: t, yawRate: 0, v: 20 - 10 * t)
        }
        let d = VehicleDynamics.compute(a)
        let mid = d[50]
        #expect(mid.lonG != nil)
        #expect(abs(mid.lonG! - (-10.0 / VehicleDynamics.g0)) < 0.15)
    }

    @Test func invalidSpeedProducesNoPhantomBraking() {
        // A run of valid 15 m/s with a single v=-1 sample must NOT create a huge decel spike.
        var a = (0..<60).map { flat(t: Double($0) * 0.01, yawRate: 0, v: 15) }
        a[30].vGps = -1                       // invalid Doppler
        let d = VehicleDynamics.compute(a)
        // No sample should show a large phantom longitudinal G from the -1 transition.
        for s in d { if let lon = s.lonG { #expect(abs(lon) < 0.5) } }
        #expect(d[30].confidence == .low)     // the gap is flagged
    }

    @Test func verticalBumpGoesToVertGNotCombined() {
        // A pure vertical accel (device -Z, downward) with no yaw: shows in vertG, latG≈0.
        let a = (0..<30).map { flat(t: Double($0) * 0.01, yawRate: 0, accel: SIMD3<Float>(0, 0, -0.8), v: 12) }
        let d = VehicleDynamics.compute(a)
        #expect(abs(d[15].vertG - 0.8) < 0.05)   // userAccel·gravity = (0,0,-0.8)·(0,0,-1)=0.8
        #expect(abs(d[15].latG) < 0.01)
    }
}
