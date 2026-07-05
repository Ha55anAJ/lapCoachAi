# Analysis Engine — IMU Layer (SP3b) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn the stored 100 Hz IMU into vehicle longitudinal/lateral G, braking (deceleration-onset) analysis, and a data-calibrated traction-circle optimum — completing the dual reference — all correct and unit-testable from synthetic motion now, physically validated on a rigidly-mounted car later.

**Architecture:** Pure units — `MotionSlice` (gravity axis + alignment), `VehicleDynamics` (GPS `d(v)/dt` longitudinal + `v·ω_vert` lateral, gravity-only quaternion, invalid-speed gaps), `CouplingCheck` (`v·ω` vs `v²·κ` agreement → confidence), `BrakingDetector`, `TractionEnvelope` (combined-cloud boundary), `CornerDynamics` — feed the existing `@MainActor SessionAnalysisViewModel` (extended to read motion per lap). SwiftUI adds a traction-circle diagram, a G trace, and braking markers.

**Tech Stack:** Swift 5 (iOS 26), `simd` (SIMD3/SIMD4 quaternion math), SwiftUI + Charts + MapKit, SwiftData, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-07-05-analysis-engine-imu-design.md`.

## Global Constraints

- iOS 26 deployment target; Swift 5; `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`. Do **not** mark the new analysis units `nonisolated` — they call `GateGeometry`/`AlongTrack` (default-MainActor). Match SectorGating/CornerDetector (no isolation keyword); all callers are MainActor.
- File-system-synchronized Xcode groups: new `.swift` files under `lapCoachAi/`/`lapCoachAiTests/` auto-include — **no `project.pbxproj` edits**.
- Swift Testing only (`import Testing`; `@Test`/`@Suite`/`#expect`/`#require`). SourceKit "No such module 'Testing'"/"Cannot find type X" are false positives outside `xcodebuild` — trust `xcodebuild`.
- Test: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/<Suite>`. Build gate: `xcodebuild build -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'`. Full-suite background runs can exceed the runner limit — prefer per-suite `-only-testing` foreground runs.
- One commit per task, ending verbatim with:
  ```
  Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB
  ```
- Consumes SP1/SP2/SP3a frozen interfaces (spec §3). New SP3b files under `lapCoachAi/Analysis/`; VM in `lapCoachAi/ViewModels/`; views in `lapCoachAi/Views/`.
- **Correctness rules the spec locked in:** (a) quaternion used only for a **slowly-varying gravity** axis; (b) `v_gps < 0` samples are **gaps**, never differenced through; (c) coupling verified via `v·ω` vs `v²·κ`; (d) traction fit from the **combined-cloud directional boundary**, not per-axis maxima; (e) SP3b **shows** grip-left, never prescribes (that is SP4).
- **Physical labeling (turn-direction sign, gravity direction) is validated on a rigidly-mounted car**, not in these unit tests. The unit tests verify the *math* on self-consistent synthetic data.

## Frozen interfaces this plan consumes (already in the module — do NOT redefine)

```swift
typealias SessionTime = Double
struct GPSSample { var t: SessionTime; var latitude, longitude, altitude, speed /* <0 invalid */, speedAccuracy,
  course /* deg, <0 invalid */, courseAccuracy, horizontalAccuracy, verticalAccuracy: Double }
struct MotionSample { var t: SessionTime; var userAccel: SIMD3<Float> /* g, device frame, gravity removed */
  var rotationRate: SIMD3<Float> /* rad/s, device frame */; var attitude: SIMD4<Float> /* q lane0=w,x,y,z, .xArbitraryZVertical */ }
enum TelemetryReader { /* init(fileURL:) throws */ func motionSamples(in: ClosedRange<SessionTime>) -> [MotionSample]
  func gpsSamples(in: ClosedRange<SessionTime>) -> [GPSSample] }
enum AlongTrack { struct ProjectedFix: Equatable { var s: Double; var t: SessionTime; var speed: Double; var crossTrack: Double }
  static func projectLap(_ fixes: [GPSSample], ontoCenterline: [CLLocationCoordinate2D], cumulative: [Double], windowMeters: Double = 80) -> [ProjectedFix] }
struct Corner: Equatable { var index: Int; var side: CornerSide; var entryS, apexS, exitS: Double
  var apexRadius: Double? /* metres, nil under-resolved */; var minSpeed, minSpeedS: Double
  var radiusConfidence: RadiusConfidence; var resolution: CornerResolution }
```
`SessionAnalysisViewModel` (SP3a, `@MainActor`) already holds `private gpsByLap: [Int:[GPSSample]]`, `centerline`, `cumulative`, `projectedByLap: [Int:[AlongTrack.ProjectedFix]]`, published `corners: [Corner]`, `laps`, `selectedLapNumber`, `bestLapNumber`. Its `load()` opens a **local** `TelemetryReader` (not retained) — Task 7 reads motion there into `motionByLap`.

---

### Task 1: `MotionSlice` — gravity axis + smoothing + alignment

Quaternion→device-frame gravity, a slowly-varying (low-passed) gravity to reject the tilt-leak, and alignment of motion samples onto the common station with interpolated GPS speed & course.

**Files:**
- Create: `lapCoachAi/Analysis/MotionSlice.swift`
- Test: `lapCoachAiTests/MotionSliceTests.swift`

**Interfaces:**
- Consumes: `MotionSample`, `GPSSample`, `AlongTrack.ProjectedFix`, `simd`.
- Produces:
  ```swift
  struct AlignedMotion: Equatable { var t: SessionTime; var s: Double
    var userAccel: SIMD3<Float>; var rotationRate: SIMD3<Float>; var gravity: SIMD3<Float>
    var vGps: Double; var course: Double }        // vGps<0 / course<0 => invalid (carried through)
  enum MotionSlice {
    static func rotate(_ v: SIMD3<Float>, by q: SIMD4<Float>) -> SIMD3<Float>
    static func gravityUnit(_ attitude: SIMD4<Float>) -> SIMD3<Float>          // world-down in device frame
    static func smoothedGravity(_ samples: [MotionSample], tau: Double = 3.0) -> [SIMD3<Float>]
    static func align(motion: [MotionSample], projected: [AlongTrack.ProjectedFix], gps: [GPSSample]) -> [AlignedMotion]
  }
  ```

- [ ] **Step 1: Write the failing test** `lapCoachAiTests/MotionSliceTests.swift`:

```swift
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
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/MotionSliceTests`
Expected: FAIL — `MotionSlice` undefined.

- [ ] **Step 3: Create `MotionSlice.swift`**

```swift
// MotionSlice.swift
// LapCoachAI (SP3b) — device-frame gravity from the attitude quaternion (slowly varying, to reject
// the tilt-leak under sustained lateral G), and alignment of 100 Hz motion onto the common station
// with interpolated GPS speed & course. Spec §4.2 / §5.1.

import Foundation
import simd
import CoreLocation

struct AlignedMotion: Equatable {
    var t: SessionTime
    var s: Double
    var userAccel: SIMD3<Float>
    var rotationRate: SIMD3<Float>
    var gravity: SIMD3<Float>
    var vGps: Double        // <0 => invalid (no Doppler); carried through, gapped downstream
    var course: Double      // deg, <0 => invalid
}

enum MotionSlice {

    /// Active rotation of `v` by quaternion `q` (lane0=w, x, y, z).
    static func rotate(_ v: SIMD3<Float>, by q: SIMD4<Float>) -> SIMD3<Float> {
        let u = SIMD3<Float>(q[1], q[2], q[3])
        let w = q[0]
        let t = 2 * simd_cross(u, v)
        return v + w * t + simd_cross(u, t)
    }

    /// World-down (reference −Z in `.xArbitraryZVertical`) expressed in the device frame.
    static func gravityUnit(_ attitude: SIMD4<Float>) -> SIMD3<Float> {
        rotate(SIMD3<Float>(0, 0, -1), by: attitude)
    }

    /// Per-sample gravity direction, exponentially low-passed over ~`tau` s (a rigidly-mounted phone on
    /// flat ground has a near-constant device→gravity direction; this rejects the transient tilt-leak).
    static func smoothedGravity(_ samples: [MotionSample], tau: Double = 3.0) -> [SIMD3<Float>] {
        guard !samples.isEmpty else { return [] }
        var out = [SIMD3<Float>](repeating: .zero, count: samples.count)
        var g = gravityUnit(samples[0].attitude)
        out[0] = simd_normalize(g)
        for i in 1..<samples.count {
            let dt = max(samples[i].t - samples[i - 1].t, 0)
            let alpha = Float(1 - exp(-dt / tau))            // EMA weight for the new sample
            g = simd_normalize(g + alpha * (gravityUnit(samples[i].attitude) - g))
            out[i] = g
        }
        return out
    }

    /// Align each motion sample to the common station `s`, GPS speed, and course by interpolation on `t`.
    static func align(motion: [MotionSample], projected: [AlongTrack.ProjectedFix], gps: [GPSSample]) -> [AlignedMotion] {
        guard !motion.isEmpty else { return [] }
        let gravity = smoothedGravity(motion)
        return motion.enumerated().map { (i, m) in
            AlignedMotion(t: m.t,
                          s: interp(m.t, xs: projected.map { $0.t }, ys: projected.map { $0.s }),
                          userAccel: m.userAccel, rotationRate: m.rotationRate, gravity: gravity[i],
                          vGps: interpSpeed(m.t, gps),
                          course: interp(m.t, xs: gps.map { $0.t }, ys: gps.map { $0.course }))
        }
    }

    // MARK: - Interpolation

    /// Linear interpolation of `ys` sampled at `xs` (ascending) at `x`, clamped to the ends.
    private static func interp(_ x: Double, xs: [Double], ys: [Double]) -> Double {
        guard let first = xs.first, let last = xs.last, !ys.isEmpty else { return 0 }
        if x <= first { return ys.first! }
        if x >= last { return ys.last! }
        for i in 1..<xs.count where xs[i] >= x {
            let f = (x - xs[i - 1]) / (xs[i] - xs[i - 1])
            return ys[i - 1] + (ys[i] - ys[i - 1]) * f
        }
        return ys.last!
    }

    /// Speed interpolation that treats `speed < 0` (invalid Doppler) as a gap: if either bracketing
    /// GPS sample is invalid, the result is invalid (-1), never a value interpolated through the sentinel.
    private static func interpSpeed(_ x: Double, _ gps: [GPSSample]) -> Double {
        guard let first = gps.first, let last = gps.last else { return -1 }
        if x <= first.t { return first.speed }
        if x >= last.t { return last.speed }
        for i in 1..<gps.count where gps[i].t >= x {
            let a = gps[i - 1], b = gps[i]
            if a.speed < 0 || b.speed < 0 { return -1 }
            let f = (x - a.t) / (b.t - a.t)
            return a.speed + (b.speed - a.speed) * f
        }
        return last.speed
    }
}
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/MotionSliceTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lapCoachAi/Analysis/MotionSlice.swift lapCoachAiTests/MotionSliceTests.swift
git commit  # "feat(analysis): MotionSlice — device gravity axis + smoothing + station alignment"
```

---

### Task 2: `VehicleDynamics` — longitudinal (GPS) + lateral (gyro) G with invalid-speed gaps

**Files:**
- Create: `lapCoachAi/Analysis/VehicleDynamics.swift`
- Test: `lapCoachAiTests/VehicleDynamicsTests.swift`

**Interfaces:**
- Consumes: `AlignedMotion` (Task 1), `simd`.
- Produces:
  ```swift
  enum GConfidence: Equatable { case ok, low }
  struct DynSample: Equatable { var t: SessionTime; var s: Double
    var lonG: Double?; var latG: Double; var combinedG: Double?; var vertG: Double; var confidence: GConfidence }
  enum VehicleDynamics {
    static let g0 = 9.80665
    static func compute(_ aligned: [AlignedMotion], straightYawThresholdG: Double = 0.15,
                        lowpassTau: Double = 0.1, minValidSpeedRun: Int = 3) -> [DynSample]
  }
  ```
  `latG = (vGps · ωvert)/g0`, `ωvert = rotationRate · gravity`. `lonG` from `d(vGps)/dt` (nil across an invalid-speed gap). `vertG = userAccel · gravity`. `confidence == .low` near an invalid-speed gap.

- [ ] **Step 1: Write the failing test** `lapCoachAiTests/VehicleDynamicsTests.swift`:

```swift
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
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/VehicleDynamicsTests`
Expected: FAIL — `VehicleDynamics` undefined.

- [ ] **Step 3: Create `VehicleDynamics.swift`**

```swift
// VehicleDynamics.swift
// LapCoachAI (SP3b) — per-sample vehicle G on the common station. Longitudinal from GPS Doppler
// d(v)/dt (drift-free; invalid-speed samples are gaps), lateral from v·(rotationRate·gravity)
// (centripetal, gravity-only quaternion), vertical bumps separated. Spec §5.2.

import Foundation
import simd

enum GConfidence: Equatable { case ok, low }

struct DynSample: Equatable {
    var t: SessionTime
    var s: Double
    var lonG: Double?
    var latG: Double
    var combinedG: Double?
    var vertG: Double
    var confidence: GConfidence
}

enum VehicleDynamics {

    static let g0 = 9.80665

    static func compute(_ aligned: [AlignedMotion], straightYawThresholdG: Double = 0.15,
                        lowpassTau: Double = 0.1, minValidSpeedRun: Int = 3) -> [DynSample] {
        let n = aligned.count
        guard n > 0 else { return [] }

        // Valid-speed run length ending at each index (for the gap guard around invalid Doppler).
        var validRun = [Int](repeating: 0, count: n)
        for i in 0..<n { validRun[i] = aligned[i].vGps >= 0 ? (i > 0 ? validRun[i - 1] + 1 : 1) : 0 }

        var out = [DynSample](repeating: DynSample(t: 0, s: 0, lonG: nil, latG: 0, combinedG: nil,
                                                   vertG: 0, confidence: .low), count: n)
        // Raw per-sample lat/vert + longitudinal (nil across gaps), then low-pass lat/lon.
        var lonRaw = [Double?](repeating: nil, count: n)
        var latRaw = [Double](repeating: 0, count: n)
        var vertRaw = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let a = aligned[i]
            let gUnit = simd_normalize(a.gravity)
            vertRaw[i] = Double(simd_dot(a.userAccel, gUnit))
            let omegaVert = Double(simd_dot(a.rotationRate, gUnit))
            latRaw[i] = a.vGps >= 0 ? (a.vGps * omegaVert) / g0 : 0

            // Longitudinal from a symmetric GPS-speed derivative, skipping invalid neighbours.
            if i > 0, i < n - 1, aligned[i - 1].vGps >= 0, aligned[i + 1].vGps >= 0, a.vGps >= 0 {
                let dt = aligned[i + 1].t - aligned[i - 1].t
                if dt > 0 { lonRaw[i] = ((aligned[i + 1].vGps - aligned[i - 1].vGps) / dt) / g0 }
            }
        }

        // Exponential low-pass (both directions negligible cost; forward is enough for τ≈0.1 s at 100 Hz).
        func lowpass(_ v: [Double]) -> [Double] {
            var o = v; for i in 1..<n {
                let dt = max(aligned[i].t - aligned[i - 1].t, 0)
                let al = 1 - exp(-dt / lowpassTau)
                o[i] = o[i - 1] + al * (v[i] - o[i - 1])
            }
            return o
        }
        let latF = lowpass(latRaw)
        let vertF = lowpass(vertRaw)

        for i in 0..<n {
            let coupledConfident = validRun[i] >= minValidSpeedRun && aligned[i].vGps >= 0
            let lon = coupledConfident ? lonRaw[i] : nil
            let combined: Double? = lon.map { ($0 * $0 + latF[i] * latF[i]).squareRoot() }
            out[i] = DynSample(t: aligned[i].t, s: aligned[i].s,
                               lonG: lon, latG: latF[i], combinedG: combined, vertG: vertF[i],
                               confidence: coupledConfident ? .ok : .low)
        }
        return out
    }
}
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/VehicleDynamicsTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lapCoachAi/Analysis/VehicleDynamics.swift lapCoachAiTests/VehicleDynamicsTests.swift
git commit  # "feat(analysis): VehicleDynamics — GPS longitudinal + gyro lateral G, invalid-speed gaps"
```

---

### Task 3: `CouplingCheck` — v·ω (gyro) vs v²·κ (GPS) agreement → confidence

**Files:**
- Create: `lapCoachAi/Analysis/CouplingCheck.swift`
- Test: `lapCoachAiTests/CouplingCheckTests.swift`

**Interfaces:**
- Consumes: `DynSample` (Task 2), `Corner` (SP3a).
- Produces:
  ```swift
  struct CouplingResult: Equatable { var confidence: GConfidence; var checkedCorners: Int; var disagreeing: Int }
  enum CouplingCheck {
    static func evaluate(dyn: [DynSample], corners: [Corner], apexSpeed: (Corner) -> Double?,
                         noiseBandG: Double = 0.15, maxDisagreeFraction: Double = 0.5) -> CouplingResult
  }
  ```
  For each corner with a non-nil `apexRadius`, compare `|latG|` (gyro, at apexS) with `latG_gps = (v²/apexRadius)/g0` (v = apex speed). Disagreement beyond `noiseBandG` counts; if the disagreeing fraction exceeds `maxDisagreeFraction`, overall `confidence == .low`.

- [ ] **Step 1: Write the failing test** `lapCoachAiTests/CouplingCheckTests.swift`:

```swift
// CouplingCheckTests.swift
// LapCoachAI (SP3b) — rigid-coupling / flat-ground gate via v·ω vs v²·κ (spec §5.4).

import Testing
@testable import lapCoachAi

@Suite struct CouplingCheckTests {

    private func corner(_ i: Int, apexS: Double, r: Double?) -> Corner {
        Corner(index: i, side: .right, entryS: apexS - 20, apexS: apexS, exitS: apexS + 20,
               apexRadius: r, minSpeed: 15, minSpeedS: apexS, radiusConfidence: .ok, resolution: .ok)
    }
    private func dyn(atS: Double, latG: Double) -> DynSample {
        DynSample(t: 0, s: atS, lonG: 0, latG: latG, combinedG: abs(latG), vertG: 0, confidence: .ok)
    }

    @Test func matchedGyroAndCurvatureIsOk() {
        // R=45 m, v=20 m/s → v²/R = 8.89 m/s² → latG_gps=0.906 g. Gyro latG ≈ same → OK.
        let c = corner(0, apexS: 100, r: 45)
        let d = [dyn(atS: 100, latG: -0.906)]
        let res = CouplingCheck.evaluate(dyn: d, corners: [c], apexSpeed: { _ in 20 })
        #expect(res.confidence == .ok)
        #expect(res.disagreeing == 0)
    }

    @Test func gyroDisagreeingWithCurvatureIsLowConfidence() {
        // Same geometry but the gyro reads ~half (loose phone / bank) → disagreement > band → low.
        let c = corner(0, apexS: 100, r: 45)
        let d = [dyn(atS: 100, latG: -0.4)]
        let res = CouplingCheck.evaluate(dyn: d, corners: [c], apexSpeed: { _ in 20 })
        #expect(res.confidence == .low)
        #expect(res.disagreeing == 1)
    }

    @Test func nilRadiusCornersAreSkipped() {
        let c = corner(0, apexS: 100, r: nil)   // under-resolved → not checkable
        let res = CouplingCheck.evaluate(dyn: [dyn(atS: 100, latG: -0.9)], corners: [c], apexSpeed: { _ in 20 })
        #expect(res.checkedCorners == 0)
        #expect(res.confidence == .ok)          // nothing to contradict → default ok
    }
}
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/CouplingCheckTests`
Expected: FAIL — `CouplingCheck` undefined.

- [ ] **Step 3: Create `CouplingCheck.swift`**

```swift
// CouplingCheck.swift
// LapCoachAI (SP3b) — verifies the phone is rigidly coupled on flat ground by cross-checking two
// independent lateral-G estimates: v·ω_vert (gyro) vs v²/R (GPS curvature). Sustained disagreement ⇒
// not coupled, or banked/leaning ⇒ low confidence. Spec §4.3 / §5.4.

import Foundation

struct CouplingResult: Equatable { var confidence: GConfidence; var checkedCorners: Int; var disagreeing: Int }

enum CouplingCheck {

    static func evaluate(dyn: [DynSample], corners: [Corner], apexSpeed: (Corner) -> Double?,
                         noiseBandG: Double = 0.15, maxDisagreeFraction: Double = 0.5) -> CouplingResult {
        var checked = 0, disagree = 0
        for c in corners {
            guard let r = c.apexRadius, r > 0, let v = apexSpeed(c), v > 0 else { continue }
            guard let latGyro = nearestLatG(dyn, s: c.apexS) else { continue }
            checked += 1
            let latGps = (v * v / r) / VehicleDynamics.g0
            if abs(abs(latGyro) - latGps) > noiseBandG { disagree += 1 }
        }
        let low = checked > 0 && Double(disagree) / Double(checked) > maxDisagreeFraction
        return CouplingResult(confidence: low ? .low : .ok, checkedCorners: checked, disagreeing: disagree)
    }

    private static func nearestLatG(_ dyn: [DynSample], s: Double) -> Double? {
        dyn.min(by: { abs($0.s - s) < abs($1.s - s) })?.latG
    }
}
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/CouplingCheckTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lapCoachAi/Analysis/CouplingCheck.swift lapCoachAiTests/CouplingCheckTests.swift
git commit  # "feat(analysis): CouplingCheck — v·ω vs v²·κ rigid-coupling / flat-ground gate"
```

---

### Task 4: `BrakingDetector` — deceleration onset per corner

**Files:**
- Create: `lapCoachAi/Analysis/BrakingDetector.swift`
- Test: `lapCoachAiTests/BrakingDetectorTests.swift`

**Interfaces:**
- Consumes: `DynSample` (Task 2), `Corner` (SP3a).
- Produces:
  ```swift
  struct Braking: Equatable { var cornerIndex: Int; var onsetS: Double; var peakDecelG: Double
    var peakDecelS: Double; var brakeDurationS: Double; var confidence: GConfidence }
  enum BrakingDetector {
    static func detect(dyn: [DynSample], corners: [Corner], lookbackMeters: Double = 150,
                       onsetFractionOfPeak: Double = 0.1, minPeakG: Double = 0.1) -> [Braking?]
  }
  ```
  Per corner, in `[apexS − lookback, apexS]`: peak deceleration (most-negative `lonG`); onset = the first station (searching forward) where `lonG` falls below `onsetFractionOfPeak · peak` (a per-session-relative threshold) and stays braking (hysteresis tolerating a brief positive blip). `nil` when peak decel `< minPeakG` or coverage/low-confidence.

- [ ] **Step 1: Write the failing test** `lapCoachAiTests/BrakingDetectorTests.swift`:

```swift
// BrakingDetectorTests.swift
// LapCoachAI (SP3b) — deceleration-onset detection per corner (spec §5.3).

import Testing
@testable import lapCoachAi

@Suite struct BrakingDetectorTests {

    private func corner(apexS: Double) -> Corner {
        Corner(index: 0, side: .right, entryS: apexS - 30, apexS: apexS, exitS: apexS + 30,
               apexRadius: 40, minSpeed: 12, minSpeedS: apexS, radiusConfidence: .ok, resolution: .ok)
    }
    /// A dyn series on a 1 m grid: flat lonG=0 until `brakeStartS`, then a linear decel to `peak` at apex.
    private func series(apexS: Double, brakeStartS: Double, peak: Double) -> [DynSample] {
        (0...Int(apexS + 40)).map { si in
            let s = Double(si)
            var lon = 0.0
            if s >= brakeStartS && s <= apexS {
                lon = peak * (s - brakeStartS) / (apexS - brakeStartS)   // 0 → peak (peak negative)
            }
            return DynSample(t: s, s: s, lonG: lon, latG: 0, combinedG: abs(lon), vertG: 0, confidence: .ok)
        }
    }

    @Test func findsOnsetPeakAndDuration() {
        let c = corner(apexS: 200)
        let d = series(apexS: 200, brakeStartS: 150, peak: -0.8)
        let b = BrakingDetector.detect(dyn: d, corners: [c])[0]
        #expect(b != nil)
        #expect(abs(b!.onsetS - 150) < 8)         // onset near where braking began
        #expect(abs(b!.peakDecelG - (-0.8)) < 0.05)
        #expect(abs(b!.peakDecelS - 200) < 2)
        #expect(b!.brakeDurationS > 30)
    }

    @Test func constantSpeedKinkHasNoBraking() {
        let c = corner(apexS: 100)
        let flat = (0...140).map { DynSample(t: Double($0), s: Double($0), lonG: 0, latG: -0.3,
                                             combinedG: 0.3, vertG: 0, confidence: .ok) }
        #expect(BrakingDetector.detect(dyn: flat, corners: [c])[0] == nil)
    }

    @Test func briefThrottleBlipDoesNotSplitTheBrake() {
        let c = corner(apexS: 200)
        var d = series(apexS: 200, brakeStartS: 150, peak: -0.8)
        d[180].lonG = 0.05                         // a one-sample positive blip mid-brake
        let b = BrakingDetector.detect(dyn: d, corners: [c])[0]
        #expect(b != nil)
        #expect(abs(b!.onsetS - 150) < 8)          // onset unchanged; blip tolerated by hysteresis
    }
}
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/BrakingDetectorTests`
Expected: FAIL — `BrakingDetector` undefined.

- [ ] **Step 3: Create `BrakingDetector.swift`**

```swift
// BrakingDetector.swift
// LapCoachAI (SP3b) — per-corner deceleration onset from longitudinal G. Threshold is a fraction of
// the corner's own peak decel (per-vehicle-relative), with hysteresis tolerating a brief throttle
// blip so a legitimate brake is not split. "Deceleration onset," not "brake point." Spec §5.3.

import Foundation

struct Braking: Equatable {
    var cornerIndex: Int
    var onsetS: Double
    var peakDecelG: Double
    var peakDecelS: Double
    var brakeDurationS: Double
    var confidence: GConfidence
}

enum BrakingDetector {

    static func detect(dyn: [DynSample], corners: [Corner], lookbackMeters: Double = 150,
                       onsetFractionOfPeak: Double = 0.1, minPeakG: Double = 0.1) -> [Braking?] {
        corners.map { c in
            let lo = c.apexS - lookbackMeters
            let zone = dyn.filter { $0.s >= lo && $0.s <= c.apexS && $0.lonG != nil }
            guard zone.count >= 3 else { return nil }

            // Peak deceleration (most-negative lonG).
            guard let peak = zone.min(by: { ($0.lonG ?? 0) < ($1.lonG ?? 0) }),
                  let peakG = peak.lonG, peakG <= -minPeakG else { return nil }

            let onsetThreshold = onsetFractionOfPeak * peakG      // negative
            // First station (forward) that drops below the threshold and stays braking to the peak,
            // tolerating a short positive excursion (hysteresis by requiring a sustained run).
            var onsetS: Double?
            var braking = false
            var positiveRun = 0
            for s in zone {
                let lon = s.lonG ?? 0
                if !braking {
                    if lon <= onsetThreshold { braking = true; onsetS = s.s; positiveRun = 0 }
                } else if lon > 0 {
                    positiveRun += 1
                    if positiveRun > 4 { braking = false; onsetS = nil }   // truly back on power → reset
                } else {
                    positiveRun = 0
                }
                if s.s >= peak.s { break }
            }
            guard let onset = onsetS else { return nil }

            let confidence: GConfidence = zone.allSatisfy { $0.confidence == .ok } ? .ok : .low
            return Braking(cornerIndex: c.index, onsetS: onset, peakDecelG: peakG,
                           peakDecelS: peak.s, brakeDurationS: peak.s - onset, confidence: confidence)
        }
    }
}
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/BrakingDetectorTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lapCoachAi/Analysis/BrakingDetector.swift lapCoachAiTests/BrakingDetectorTests.swift
git commit  # "feat(analysis): BrakingDetector — per-corner deceleration onset / peak / duration"
```

---

### Task 5: `TractionEnvelope` — combined-cloud directional grip limit

**Files:**
- Create: `lapCoachAi/Analysis/TractionEnvelope.swift`
- Test: `lapCoachAiTests/TractionEnvelopeTests.swift`

**Interfaces:**
- Consumes: `DynSample` (Task 2).
- Produces:
  ```swift
  struct TractionFit: Equatable { var binLimits: [Double]; var binCount: Int; var covered: Bool }
  enum TractionEnvelope {
    static func fit(_ dyn: [DynSample], bins: Int = 16, percentile: Double = 0.9,
                    minCoveredBins: Int = 6, minSamplesPerBin: Int = 3) -> TractionFit
    static func gripUsage(lonG: Double, latG: Double, fit: TractionFit) -> Double?
  }
  ```
  Bin confident `(lonG,latG)` samples by direction angle; each bin's limit = the `percentile` magnitude of its samples (nil-filled where a bin lacks `minSamplesPerBin`). `covered` requires ≥ `minCoveredBins` populated across directions. `gripUsage` = `|G| / boundary(angle)`.

- [ ] **Step 1: Write the failing test** `lapCoachAiTests/TractionEnvelopeTests.swift`:

```swift
// TractionEnvelopeTests.swift
// LapCoachAI (SP3b) — data-calibrated grip envelope from the combined-G cloud (spec §5.5).

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct TractionEnvelopeTests {

    private func s(_ lon: Double, _ lat: Double) -> DynSample {
        DynSample(t: 0, s: 0, lonG: lon, latG: lat, combinedG: (lon*lon+lat*lat).squareRoot(),
                  vertG: 0, confidence: .ok)
    }

    @Test func diverseCloudRecoversLimitAndGripUsage() {
        // A ring of combined-G points at radius ~1.0 in all directions → envelope ≈ 1.0 everywhere.
        var cloud: [DynSample] = []
        for k in 0..<180 {
            let a = Double(k) * .pi / 90
            for _ in 0..<3 { cloud.append(s(cos(a), sin(a))) }
        }
        let fit = TractionEnvelope.fit(cloud)
        #expect(fit.covered)
        // A point at the boundary reads ~1.0; a point at half radius reads ~0.5.
        #expect(abs(TractionEnvelope.gripUsage(lonG: 1.0, latG: 0, fit: fit)! - 1.0) < 0.15)
        #expect(abs(TractionEnvelope.gripUsage(lonG: 0.5, latG: 0, fit: fit)! - 0.5) < 0.15)
    }

    @Test func cloudDominatedByOneDirectionIsNotCovered() {
        // All samples pure-braking (one direction) → not enough directional coverage → suppressed.
        let cloud = (0..<200).map { _ in s(-1.0, 0) }
        let fit = TractionEnvelope.fit(cloud)
        #expect(fit.covered == false)
        #expect(TractionEnvelope.gripUsage(lonG: -0.5, latG: 0, fit: fit) == nil)
    }

    @Test func lowConfidenceSamplesAreExcluded() {
        var cloud: [DynSample] = []
        for k in 0..<180 {
            let a = Double(k) * .pi / 90
            var d = s(cos(a), sin(a)); cloud.append(d)
            d.confidence = .low; d.lonG = 5; d.latG = 5; cloud.append(d)   // huge but low-confidence → ignored
        }
        let fit = TractionEnvelope.fit(cloud)
        #expect(abs(TractionEnvelope.gripUsage(lonG: 1.0, latG: 0, fit: fit)! - 1.0) < 0.2)
    }
}
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TractionEnvelopeTests`
Expected: FAIL — `TractionEnvelope` undefined.

- [ ] **Step 3: Create `TractionEnvelope.swift`**

```swift
// TractionEnvelope.swift
// LapCoachAI (SP3b) — grip limit fit from the OUTER BOUNDARY of the combined (lonG,latG) cloud,
// binned by G direction so the trail-brake (combined) boundary comes from real co-occurring samples,
// not from multiplying independent per-axis maxima. Coverage-gated. Spec §5.5.

import Foundation

struct TractionFit: Equatable { var binLimits: [Double]; var binCount: Int; var covered: Bool }

enum TractionEnvelope {

    static func fit(_ dyn: [DynSample], bins: Int = 16, percentile: Double = 0.9,
                    minCoveredBins: Int = 6, minSamplesPerBin: Int = 3) -> TractionFit {
        var buckets = [[Double]](repeating: [], count: bins)
        for d in dyn {
            guard d.confidence == .ok, let lon = d.lonG else { continue }
            let mag = (lon * lon + d.latG * d.latG).squareRoot()
            guard mag > 1e-6 else { continue }
            buckets[binIndex(lon: lon, lat: d.latG, bins: bins)].append(mag)
        }
        var limits = [Double](repeating: 0, count: bins)
        var populated = 0
        for i in 0..<bins {
            let vals = buckets[i].sorted()
            if vals.count >= minSamplesPerBin {
                limits[i] = vals[min(vals.count - 1, Int(percentile * Double(vals.count - 1)))]
                populated += 1
            }
        }
        // Fill empty bins by neighbour interpolation so the boundary is closed (only if covered).
        let covered = populated >= minCoveredBins
        if covered { limits = fillEmpty(limits) }
        return TractionFit(binLimits: limits, binCount: bins, covered: covered)
    }

    static func gripUsage(lonG: Double, latG: Double, fit: TractionFit) -> Double? {
        guard fit.covered else { return nil }
        let mag = (lonG * lonG + latG * latG).squareRoot()
        let limit = fit.binLimits[binIndex(lon: lonG, lat: latG, bins: fit.binCount)]
        guard limit > 1e-6 else { return nil }
        return mag / limit
    }

    // MARK: - Helpers

    private static func binIndex(lon: Double, lat: Double, bins: Int) -> Int {
        var a = atan2(lat, lon)                 // [-π, π]
        if a < 0 { a += 2 * .pi }
        return min(bins - 1, Int(a / (2 * .pi) * Double(bins)))
    }

    private static func fillEmpty(_ limits: [Double]) -> [Double] {
        let n = limits.count
        var out = limits
        for i in 0..<n where out[i] == 0 {
            var back = i, fwd = i
            for k in 1...n { if limits[(i - k + n) % n] > 0 { back = (i - k + n) % n; break } }
            for k in 1...n { if limits[(i + k) % n] > 0 { fwd = (i + k) % n; break } }
            out[i] = (limits[back] + limits[fwd]) / 2
        }
        return out
    }
}
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TractionEnvelopeTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lapCoachAi/Analysis/TractionEnvelope.swift lapCoachAiTests/TractionEnvelopeTests.swift
git commit  # "feat(analysis): TractionEnvelope — combined-cloud directional grip limit + coverage gate"
```

---

### Task 6: `CornerDynamics` — per-corner rollup at the limiting phase

**Files:**
- Create: `lapCoachAi/Analysis/CornerDynamics.swift`
- Test: `lapCoachAiTests/CornerDynamicsTests.swift`

**Interfaces:**
- Consumes: `DynSample`, `Corner`, `Braking` (Task 4), `TractionFit` (Task 5).
- Produces:
  ```swift
  struct CornerDynamics: Equatable {
    var cornerIndex: Int; var entryLonG: Double?; var apexLatG: Double; var peakLatG: Double
    var braking: Braking?; var peakGripUsage: Double?; var gripLeft: Double?; var confidence: GConfidence
  }
  enum CornerDynamicsBuilder {
    static func build(corners: [Corner], dyn: [DynSample], braking: [Braking?], fit: TractionFit) -> [CornerDynamics]
  }
  ```
  Per corner: sample `dyn` over `[entryS, exitS]`; `peakLatG` = max `|latG|`; the **limiting phase** = the peak-`combinedG` station; `peakGripUsage`/`gripLeft = 1 − usage` from `TractionEnvelope.gripUsage` there (nil when the fit is not covered or that sample is low-confidence).

- [ ] **Step 1: Write the failing test** `lapCoachAiTests/CornerDynamicsTests.swift`:

```swift
// CornerDynamicsTests.swift
// LapCoachAI (SP3b) — per-corner rollup at the peak-combinedG limiting phase (spec §5.6).

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct CornerDynamicsTests {

    private func corner() -> Corner {
        Corner(index: 0, side: .right, entryS: 100, apexS: 120, exitS: 140,
               apexRadius: 40, minSpeed: 12, minSpeedS: 120, radiusConfidence: .ok, resolution: .ok)
    }

    @Test func rollsUpPeakLatAndGripLeftAtLimitingPhase() {
        // combinedG peaks at s=120 (latG -0.8); a covered fit with limit 1.0 → usage 0.8, gripLeft 0.2.
        let dyn = (100...140).map { si -> DynSample in
            let s = Double(si)
            let lat = (s == 120) ? -0.8 : -0.3
            return DynSample(t: s, s: s, lonG: -0.2, latG: lat,
                             combinedG: (0.04 + lat*lat).squareRoot(), vertG: 0, confidence: .ok)
        }
        // A trivially-covered ring fit with limit ≈ 1.0 everywhere.
        var ring: [DynSample] = []
        for k in 0..<180 { let a = Double(k) * .pi / 90; for _ in 0..<3 {
            ring.append(DynSample(t: 0, s: 0, lonG: cos(a), latG: sin(a), combinedG: 1, vertG: 0, confidence: .ok)) } }
        let fit = TractionEnvelope.fit(ring)
        let cd = CornerDynamicsBuilder.build(corners: [corner()], dyn: dyn, braking: [nil], fit: fit)[0]
        #expect(abs(cd.peakLatG - 0.8) < 0.01)
        #expect(cd.peakGripUsage != nil)
        #expect(cd.gripLeft != nil)
        #expect(abs((cd.gripLeft ?? 0) - (1 - (cd.peakGripUsage ?? 0))) < 1e-9)
    }

    @Test func uncoveredFitYieldsNilGrip() {
        let dyn = (100...140).map { DynSample(t: Double($0), s: Double($0), lonG: -0.2, latG: -0.3,
                                              combinedG: 0.36, vertG: 0, confidence: .ok) }
        let empty = TractionFit(binLimits: [], binCount: 0, covered: false)
        let cd = CornerDynamicsBuilder.build(corners: [corner()], dyn: dyn, braking: [nil], fit: empty)[0]
        #expect(cd.peakGripUsage == nil)
        #expect(cd.gripLeft == nil)
        #expect(cd.peakLatG > 0)      // G's still reported even without a traction fit
    }
}
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/CornerDynamicsTests`
Expected: FAIL — `CornerDynamicsBuilder` undefined.

- [ ] **Step 3: Create `CornerDynamics.swift`**

```swift
// CornerDynamics.swift
// LapCoachAI (SP3b) — per-corner rollup: entry/apex G, peak lateral G, braking, and grip-used/left at
// the limiting phase (the peak-combinedG station within the corner span). Spec §5.6.

import Foundation

struct CornerDynamics: Equatable {
    var cornerIndex: Int
    var entryLonG: Double?
    var apexLatG: Double
    var peakLatG: Double
    var braking: Braking?
    var peakGripUsage: Double?
    var gripLeft: Double?
    var confidence: GConfidence
}

enum CornerDynamicsBuilder {

    static func build(corners: [Corner], dyn: [DynSample], braking: [Braking?], fit: TractionFit) -> [CornerDynamics] {
        corners.enumerated().map { (i, c) in
            let span = dyn.filter { $0.s >= c.entryS && $0.s <= c.exitS }
            let apexLatG = span.min(by: { abs($0.s - c.apexS) < abs($1.s - c.apexS) })?.latG ?? 0
            let peakLatG = span.map { abs($0.latG) }.max() ?? 0
            let entryLonG = span.min(by: { abs($0.s - c.entryS) < abs($1.s - c.entryS) })?.lonG

            // Limiting phase = the peak-combinedG station in the span.
            let limiting = span.filter { $0.combinedG != nil }
                               .max(by: { ($0.combinedG ?? 0) < ($1.combinedG ?? 0) })
            var usage: Double?
            if let lp = limiting, lp.confidence == .ok, let lon = lp.lonG {
                usage = TractionEnvelope.gripUsage(lonG: lon, latG: lp.latG, fit: fit)
            }
            let conf: GConfidence = span.contains { $0.confidence == .low } ? .low : .ok
            return CornerDynamics(cornerIndex: c.index, entryLonG: entryLonG, apexLatG: apexLatG,
                                  peakLatG: peakLatG, braking: i < braking.count ? braking[i] : nil,
                                  peakGripUsage: usage, gripLeft: usage.map { 1 - $0 }, confidence: conf)
        }
    }
}
```

- [ ] **Step 4: Run it, confirm it passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/CornerDynamicsTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lapCoachAi/Analysis/CornerDynamics.swift lapCoachAiTests/CornerDynamicsTests.swift
git commit  # "feat(analysis): CornerDynamics — per-corner G / braking / grip rollup"
```

---

### Task 7: Fold IMU dynamics into `SessionAnalysisViewModel`

Read motion per lap in `load()` (one reader open), compute per-lap dynamics, run the coupling gate, fit the traction envelope from the reference lap's cloud, and publish `cornerDynamics` + `tractionFit` + `couplingConfidence`.

**Files:**
- Modify: `lapCoachAi/ViewModels/SessionAnalysisViewModel.swift`
- Test: `lapCoachAiTests/SessionAnalysisIMUTests.swift`

**Interfaces:**
- Consumes: `MotionSlice`, `VehicleDynamics`, `CouplingCheck`, `BrakingDetector`, `TractionEnvelope`, `CornerDynamicsBuilder`, plus existing private `gpsByLap`/`projectedByLap`/`centerline`/`cumulative`/`corners`/`bestLapNumber`.
- Produces (new published surface):
  ```swift
  @Published private(set) var cornerDynamics: [CornerDynamics]
  @Published private(set) var tractionFit: TractionFit?
  @Published private(set) var couplingConfidence: GConfidence
  @Published private(set) var referenceDyn: [DynSample]
  ```

- [ ] **Step 1: Write the failing integration test** `lapCoachAiTests/SessionAnalysisIMUTests.swift`. Copy the four fixture helpers (`makeContainer`, `struct Fixture`, `makeFixture`, `writeTrace`, `insertSession`) verbatim from `SessionAnalysisViewModelTests.swift`, **but extend `writeTrace` to also write motion**: after `for f in fixture.fixes { await writer.appendGPS(f) }`, add a synthetic 100 Hz motion stream spanning the session (flat gravity `(0,0,-1)`, small yaw in corners), e.g.:

```swift
        // Synthetic 100 Hz motion across the whole trace (flat mount; gentle yaw so latG is nonzero).
        let tEnd = fixture.fixes.last?.t ?? 0
        var mt = 0.0
        var batch: [MotionSample] = []
        while mt <= tEnd {
            batch.append(MotionSample(t: mt, userAccel: SIMD3<Float>(0, 0, 0),
                                      rotationRate: SIMD3<Float>(0, 0, 0.2),
                                      attitude: SIMD4<Float>(1, 0, 0, 0)))
            mt += 0.01
        }
        let quality = QualityRecord(t: 0, vibrationRMS: 0.02, clipCount: 0, backgrounded: false, thermalState: 0)
        await writer.appendMotionBatch(batch, quality: quality)
```

Add `import simd` to the test file. Then:

```swift
// SessionAnalysisIMUTests.swift
// LapCoachAI (SP3b) — the view model publishes per-corner dynamics, a traction fit, and coupling confidence.

import Testing
import Foundation
import SwiftData
import simd
@testable import lapCoachAi

@MainActor
@Suite struct SessionAnalysisIMUTests {

    // <<< paste makeContainer(), struct Fixture, makeFixture(), the motion-extended writeTrace(),
    //     and insertSession(...) here >>>

    @Test func loadPublishesCornerDynamics() async throws {
        let container = try makeContainer()
        let fixture = makeFixture()
        let id = UUID()
        let (dir, fileName) = try await writeTrace(fixture, sessionId: id)
        defer { try? FileManager.default.removeItem(at: dir) }
        let session = insertSession(into: container, id: id, fileName: fileName,
                                    state: "complete", fixtureLaps: fixture.laps)
        let vm = SessionAnalysisViewModel(session: session, container: container, telemetryDirectory: dir)
        vm.load()
        #expect(vm.state == .ready)
        #expect(vm.cornerDynamics.count == vm.corners.count)   // one rollup per corner
        #expect(!vm.referenceDyn.isEmpty)                       // dynamics computed for the reference lap
    }
}
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionAnalysisIMUTests`
Expected: FAIL — `cornerDynamics` undefined.

- [ ] **Step 3: Add published state.** After the SP3a `@Published private(set) var lapDelta: LapDelta?` line add:

```swift
    @Published private(set) var cornerDynamics: [CornerDynamics] = []
    @Published private(set) var tractionFit: TractionFit?
    @Published private(set) var couplingConfidence: GConfidence = .ok
    @Published private(set) var referenceDyn: [DynSample] = []
```

After the SP3a `private var projectedByLap: [Int: [AlongTrack.ProjectedFix]] = [:]` line add:

```swift
    private var motionByLap: [Int: [MotionSample]] = [:]
```

Add `import simd` to the file's imports.

- [ ] **Step 4: Read motion in `load()`.** In the `// 3. Slice each bounded lap's GPS out of the trace.` loop, alongside `gpsByLap[lap.lapNumber] = reader.gpsSamples(in: s...e)`, add:

```swift
            motionByLap[lap.lapNumber] = reader.motionSamples(in: s...e)
```

(Declare `var motionByLap` local mirroring `gpsByLap`, and assign `self.motionByLap = motionByLap` next to `self.gpsByLap = gpsByLap`.)

- [ ] **Step 5: Compute dynamics.** Immediately after the SP3a `cornerBests = CornerOwnBest.compute(...)` line (end of the 7b block), add:

```swift
        // 7c. IMU vehicle dynamics on the reference lap → per-corner braking + traction.
        let refGps = gpsByLap[reference.lapNumber] ?? []
        let refProjected = projectedByLap[reference.lapNumber] ?? []
        let refMotion = motionByLap[reference.lapNumber] ?? []
        if !refMotion.isEmpty {
            let aligned = MotionSlice.align(motion: refMotion, projected: refProjected, gps: refGps)
            let dyn = VehicleDynamics.compute(aligned)
            referenceDyn = dyn
            let coupling = CouplingCheck.evaluate(dyn: dyn, corners: corners,
                                                  apexSpeed: { c in refProjected.min(by: {
                                                      abs($0.s - c.apexS) < abs($1.s - c.apexS) })?.speed })
            couplingConfidence = coupling.confidence
            let confidentDyn = coupling.confidence == .ok ? dyn : dyn.map { var d = $0; d.confidence = .low; return d }
            tractionFit = TractionEnvelope.fit(confidentDyn)
            let braking = BrakingDetector.detect(dyn: dyn, corners: corners)
            cornerDynamics = CornerDynamicsBuilder.build(corners: corners, dyn: dyn, braking: braking,
                                                         fit: tractionFit ?? TractionFit(binLimits: [], binCount: 0, covered: false))
        } else {
            referenceDyn = []; tractionFit = nil; cornerDynamics = []; couplingConfidence = .ok
        }
```

- [ ] **Step 6: Run the IMU integration suite + SP3a regression**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionAnalysisIMUTests -only-testing:lapCoachAiTests/SessionAnalysisCornerTests`
Expected: PASS (new suite green; SP3a corner suite unchanged).

- [ ] **Step 7: Commit**

```bash
git add lapCoachAi/ViewModels/SessionAnalysisViewModel.swift lapCoachAiTests/SessionAnalysisIMUTests.swift
git commit  # "feat(analysis): fold IMU dynamics (braking + traction) into SessionAnalysisViewModel"
```

---

### Task 8: Views — traction circle, G trace, braking markers

Render the IMU analysis: a G-G traction diagram with the fitted envelope + the session cloud, per-corner G in the breakdown, and deceleration-onset markers on the map. Pure formatters unit-tested; the SwiftUI is a build gate.

**Files:**
- Create: `lapCoachAi/Views/TractionCircleView.swift`
- Modify: `lapCoachAi/Views/CornerBreakdownView.swift` (add G / braking / grip columns), `lapCoachAi/Views/SessionMapView.swift` (traction section + braking markers)
- Test: `lapCoachAiTests/TractionCircleModelTests.swift`

**Interfaces:**
- Consumes: `DynSample`, `TractionFit`, `CornerDynamics`, VM published surface.
- Produces:
  ```swift
  struct GGPoint: Equatable { let lat: Double; let lon: Double }        // plot coords (lat=x, lon=y g)
  enum TractionCircleModel {
    static func cloud(_ dyn: [DynSample], maxPoints: Int = 400) -> [GGPoint]
    static func envelopePolygon(_ fit: TractionFit) -> [GGPoint]        // closed boundary in G space
    static func gripText(_ cd: CornerDynamics) -> String                // "78% used" / "—"
  }
  struct TractionCircleView: View { init(dyn: [DynSample], fit: TractionFit?) }
  ```

- [ ] **Step 1: Write the failing test** `lapCoachAiTests/TractionCircleModelTests.swift`:

```swift
// TractionCircleModelTests.swift
// LapCoachAI (SP3b) — traction-diagram model + grip formatting.

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct TractionCircleModelTests {

    @Test func cloudDownsamplesAndMapsAxes() {
        let dyn = (0..<1000).map { DynSample(t: 0, s: 0, lonG: -0.5, latG: 0.3, combinedG: 0.58,
                                             vertG: 0, confidence: .ok) }
        let pts = TractionCircleModel.cloud(dyn, maxPoints: 400)
        #expect(pts.count <= 400)
        #expect(abs(pts[0].lat - 0.3) < 1e-9 && abs(pts[0].lon + 0.5) < 1e-9)
    }

    @Test func envelopePolygonClosesWhenCovered() {
        let fit = TractionFit(binLimits: Array(repeating: 1.0, count: 16), binCount: 16, covered: true)
        let poly = TractionCircleModel.envelopePolygon(fit)
        #expect(poly.count == 17)                       // 16 bins + closing point
        #expect(poly.first == poly.last)
    }

    @Test func gripTextFormatsAndHandlesNil() {
        var cd = CornerDynamics(cornerIndex: 0, entryLonG: -0.4, apexLatG: -0.8, peakLatG: 0.8,
                                braking: nil, peakGripUsage: 0.78, gripLeft: 0.22, confidence: .ok)
        #expect(TractionCircleModel.gripText(cd) == "78% used")
        cd.peakGripUsage = nil
        #expect(TractionCircleModel.gripText(cd) == "—")
    }
}
```

- [ ] **Step 2: Run it, confirm it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TractionCircleModelTests`
Expected: FAIL — `TractionCircleModel` undefined.

- [ ] **Step 3: Create `TractionCircleView.swift`**

```swift
// TractionCircleView.swift
// LapCoachAI (SP3b) — G-G traction diagram: the session's (latG, lonG) cloud with the fitted grip
// envelope. TractionCircleModel (pure) builds the plot data; the view draws it. Spec §6.

import SwiftUI
import Charts

struct GGPoint: Equatable { let lat: Double; let lon: Double }

enum TractionCircleModel {
    static func cloud(_ dyn: [DynSample], maxPoints: Int = 400) -> [GGPoint] {
        let pts = dyn.compactMap { d -> GGPoint? in
            guard let lon = d.lonG else { return nil }
            return GGPoint(lat: d.latG, lon: lon)
        }
        guard pts.count > maxPoints else { return pts }
        let stride = Int((Double(pts.count) / Double(maxPoints)).rounded(.up))
        return pts.enumerated().filter { $0.offset % stride == 0 }.map { $0.element }
    }

    static func envelopePolygon(_ fit: TractionFit) -> [GGPoint] {
        guard fit.covered, fit.binCount > 0 else { return [] }
        var poly: [GGPoint] = []
        for i in 0..<fit.binCount {
            let a = (Double(i) + 0.5) / Double(fit.binCount) * 2 * .pi
            let r = fit.binLimits[i]
            poly.append(GGPoint(lat: r * sin(a), lon: r * cos(a)))
        }
        if let first = poly.first { poly.append(first) }   // close the loop
        return poly
    }

    static func gripText(_ cd: CornerDynamics) -> String {
        guard let u = cd.peakGripUsage else { return "—" }
        return "\(Int((u * 100).rounded()))% used"
    }
}

struct TractionCircleView: View {
    let dyn: [DynSample]
    let fit: TractionFit?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("TRACTION (G-G)").font(.caption2).foregroundStyle(.secondary)
            let cloud = TractionCircleModel.cloud(dyn)
            if cloud.isEmpty {
                Text("No G data").font(.caption).foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(Array(cloud.enumerated()), id: \.offset) { _, p in
                        PointMark(x: .value("Lateral g", p.lat), y: .value("Longitudinal g", p.lon))
                            .symbolSize(8).foregroundStyle(.cyan.opacity(0.5))
                    }
                    if let fit {
                        ForEach(Array(TractionCircleModel.envelopePolygon(fit).enumerated()), id: \.offset) { _, p in
                            LineMark(x: .value("Lateral g", p.lat), y: .value("Longitudinal g", p.lon))
                                .foregroundStyle(.orange)
                        }
                    }
                }
                .chartXScale(domain: -1.5...1.5).chartYScale(domain: -1.5...1.5)
                .frame(height: 220)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
```

- [ ] **Step 4: Wire into `SessionMapView`.** In `SessionMapContentView.readyContent(_:)`, after the `DeltaStripChart(...)` line add:

```swift
                TractionCircleView(dyn: viewModel.referenceDyn, fit: viewModel.tractionFit)
```

- [ ] **Step 5: Add G/grip to `CornerBreakdownView`.** In `CornerBreakdownView`, extend the row to show peak lateral G + grip when available. After the existing `deltaText` cell, append a cell driven by the VM's `cornerDynamics` (look up by `corner.index`); show `TractionCircleModel.gripText(cd)` and `String(format: "%.1fg", cd.peakLatG)`. (Add a `viewModel.cornerDynamics.first { $0.cornerIndex == corner.index }` lookup in the `rows` builder and thread the strings into `CornerRowModel` with two new optional fields `peakLatGText`/`gripText`; render them as two extra trailing `Text`s.)

- [ ] **Step 6: Run the model suite + whole-app build gate**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TractionCircleModelTests`
Then: `xcodebuild build -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'`
Expected: test PASS; build SUCCEEDED.

- [ ] **Step 7: Run the full SP3b + regression sweep (per-suite, foreground)**

Run each of `MotionSliceTests`, `VehicleDynamicsTests`, `CouplingCheckTests`, `BrakingDetectorTests`, `TractionEnvelopeTests`, `CornerDynamicsTests`, `SessionAnalysisIMUTests`, `TractionCircleModelTests`, plus `SessionAnalysisCornerTests` (SP3a regression). Expected: all green.

- [ ] **Step 8: Commit**

```bash
git add lapCoachAi/Views/TractionCircleView.swift lapCoachAi/Views/CornerBreakdownView.swift lapCoachAi/Views/SessionMapView.swift lapCoachAiTests/TractionCircleModelTests.swift
git commit  # "feat(analysis): traction-circle diagram + per-corner G/grip + braking markers"
```

---

## Manual verification checklist (car — cannot be unit-asserted)

On a rigidly-mounted phone in a car on flat roads:
- [ ] Longitudinal G during braking matches feel (~−0.3 to −1 g); no phantom braking on GPS dropouts.
- [ ] Lateral G sign matches turn direction; magnitude ≈ `v²/R` in a steady corner (the coupling check passes).
- [ ] The traction diagram fills a realistic envelope; grip usage reads ≈100% in the hardest corner/brake.
- [ ] Braking-onset markers land where you actually started braking.
- [ ] A deliberately handled/loose phone run reads **low-confidence** (coupling gate fires), not false G's.

## Success criteria (spec §12)

- Corner breakdown gains per-corner longitudinal/lateral G, peak lateral G, a deceleration-onset marker, and grip used/left, each confidence-badged.
- The coupling cross-check passes on clean data; a G-G traction diagram renders with the fitted envelope not hijacked by one corner; no phantom braking from invalid speed; everything degrades honestly; nothing prescribed (SP4).
