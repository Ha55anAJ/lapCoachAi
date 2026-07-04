# Track Model + 2D Visualization Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build sub-project 2 — derive sector 1/2/3 splits and per-lap sector times from the stored `.lct` telemetry the recording foundation produces, and render a speed-colored racing line, shaded sectors, a lap-vs-lap overlay, and an animated replay on a MapKit Session Map screen.

**Architecture:** A chain of pure analysis units (`GateGeometry`, `ReferenceLapSelector`, `SectorGating`, `SectorTimingEngine`/`IdealLapCalculator`, `PathSmoother`, `SpeedColorRamp`, `LapGeometryBuilder`) turns a session's stored GPS traces into a `RenderedLap`; a `@MainActor` `SessionAnalysisViewModel` + `ReplayController` drive a SwiftUI + MapKit `SessionMapView`. Everything consumes the completed SP1 recording foundation via its frozen interfaces — no new capture. The only SP1 change is a behavior-identical geometry extraction in Task 1, guarded by SP1's existing tests.

**Tech Stack:** Swift 5 (iOS 26), SwiftUI + MapKit (`Map`/`MapReader`/`MapProxy`), Swift Charts, SwiftData, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-07-05-track-model-visualization-design.md`.

## Global Constraints

- iOS 26 deployment target; Swift 5 language mode; `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`.
- File-system-synchronized Xcode groups: new `.swift` files under `lapCoachAi/` and `lapCoachAiTests/` are auto-included in their targets — **no `project.pbxproj` edits**.
- Swift Testing only (`import Testing`; `@Test` / `@Suite` / `#expect` / `#require`) — **not** XCTest.
- Test command: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/<SuiteName>`. Whole-app build: `xcodebuild build -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'`.
- One commit per task. End every commit message with, verbatim:
  ```
  Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB
  ```
- Consumes the completed SP1 recording foundation (frozen interfaces per spec §3). Do not change SP1 behavior except the deliberate `GateGeometry` extraction in Task 1; SP1's existing `LapTimingEngineTests` (7) and `TrackStoreTests` (2) are its regression gate and must stay green.
- New SP2 analysis files live under `lapCoachAi/Analysis/`; the extracted geometry lives under `lapCoachAi/Recording/`; views under `lapCoachAi/Views/`; view models under `lapCoachAi/ViewModels/`.
- Deferred to SP3 (do not build): corner detection, per-corner/braking analysis, and the continuous along-track lap-vs-lap speed/time delta. SP2's comparison is the visual line overlay + the sector-time-table best-sector diff only.

---

### Task 1: Extract `GateGeometry` (pure crossing math) from `LapTimingEngine` + `TrackStore`

Pull `LapTimingEngine`'s equirectangular projection, directional segment intersection, and constant-acceleration crossing-time interpolation — plus `TrackStore`'s perpendicular `gateEndpoints` — into one non-isolated `enum GateGeometry`. Unify the earth radius on `6_371_000` (resolves the SP1 `6_371_000` vs `6_378_137` mismatch, §4.6). `LapTimingEngine` and `TrackStore.calibrateStartFinish` are refactored to call it with **identical behavior**; the existing `LapTimingEngineTests` (7 tests) and `TrackStoreTests` (2 tests) are the regression gates. New `GateGeometryTests` cover forward-crossing detection, direction rejection, constant-accel interpolation, `distanceMeters`, and `gateEndpoints` perpendicularity.

**Files:**
- Create: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Recording/GateGeometry.swift`
- Modify: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Recording/LapTimingEngine.swift` (call `GateGeometry`; delete relocated private geometry)
- Modify: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Services/TrackStore.swift` (call `GateGeometry.gateEndpoints`; delete private `gateEndpoints`)
- Test (create): `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/GateGeometryTests.swift`

**Interfaces:**
- **Consumes (SP1, already in module — do NOT redefine):** `typealias SessionTime = Double`; `struct GPSSample { t; latitude; longitude; speed; horizontalAccuracy; … }` (`speed` m/s, `<0` invalid); `struct GateLine { aLat, aLon, bLat, bLon, expectedBearing }`; `struct LapCrossing`. Callers refactored: `LapTimingEngine.ingest(_:)`, `TrackStore.calibrateStartFinish(...)` (used by `RecordingCoordinator`, `SessionRecoveryTests`, `RecordingCoordinatorTests`, `TrackStoreTests` — behavior preserved within their tolerances).
- **Produces (frozen SP2 contract — later tasks rely on these exact signatures):**
  ```swift
  enum GateGeometry {
    static func gateEndpoints(centerLat: Double, centerLon: Double, courseDegrees: Double, width: Double)
      -> (aLat: Double, aLon: Double, bLat: Double, bLon: Double)
    static func distanceMeters(latA: Double, lonA: Double, latB: Double, lonB: Double) -> Double  // equirectangular, R=6_371_000
    static func forwardCrossingTime(gate: GateLine, fix1: GPSSample, fix2: GPSSample, bearingTolerance: Double = 60) -> SessionTime?
  }
  ```
  Task 3 (`SectorGating`) consumes `gateEndpoints` + `distanceMeters`; Task 4 (`SectorTimingEngine`) consumes `forwardCrossingTime`. The relocated `Vec2`/`project`/`intersectionParameter`/`bearing`/`angularDifference`/`crossingTime` are internal helpers of `GateGeometry` (not new public contract types).

**Steps:**

- [ ] **1. Write the failing test file** `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/GateGeometryTests.swift` (it references `GateGeometry`, which does not yet exist → compile-fail):
  ```swift
  // GateGeometryTests.swift
  // LapCoachAI - Pure crossing-geometry helpers extracted from LapTimingEngine / TrackStore (SP2 §5.7).

  import Testing
  import Foundation
  @testable import lapCoachAi

  // MARK: - Synthetic ENU frame → lat/lon (same origin & radius as LapTimingEngineTests)

  private let kOriginLat = 25.0500
  private let kOriginLon = 55.2416
  private let kEarthRadius = 6_371_000.0

  private func enuCoord(e: Double, n: Double) -> (lat: Double, lon: Double) {
      let lat = kOriginLat + (n / kEarthRadius) * 180 / .pi
      let lon = kOriginLon + (e / (kEarthRadius * cos(kOriginLat * .pi / 180))) * 180 / .pi
      return (lat, lon)
  }

  private func fix(t: Double, e: Double, n: Double, speed: Double = 10, hAcc: Double = 5) -> GPSSample {
      let c = enuCoord(e: e, n: n)
      return GPSSample(
          t: t, latitude: c.lat, longitude: c.lon, altitude: 0,
          speed: speed, speedAccuracy: 1, course: 0, courseAccuracy: 1,
          horizontalAccuracy: hAcc, verticalAccuracy: 5)
  }

  /// Start/finish line 20 m wide, perpendicular to due-north travel (expectedBearing = 0°); midpoint on the origin.
  private func startFinishGate() -> GateLine {
      let a = enuCoord(e: -10, n: 0)
      let b = enuCoord(e:  10, n: 0)
      return GateLine(aLat: a.lat, aLon: a.lon, bLat: b.lat, bLon: b.lon, expectedBearing: 0)
  }

  @Suite struct GateGeometryTests {

      // Northbound straddle → one crossing, time refined by the constant-accel model (not naive linear).
      @Test func forwardCrossingDetectsNorthboundStraddleWithAccelInterpolation() throws {
          let t = GateGeometry.forwardCrossingTime(
              gate: startFinishGate(),
              fix1: fix(t: 10, e: 0, n: -10, speed: 10),
              fix2: fix(t: 12, e: 0, n:  30, speed: 30))   // 2 s gap, accelerates 10 → 30 m/s
          let tc = try #require(t)
          // Line is 10 m into the 40 m segment → s = 0.25; a = 10 m/s²; τ = −1 + √3 ≈ 0.7320508.
          #expect(abs(tc - 10.7320508) < 0.01)
          #expect(abs(tc - 10.5) > 0.1)   // provably NOT the linear estimate (10 + 0.25·2 = 10.5)
      }

      // When speeds are invalid (< 0) the crossing time falls back to the linear estimate.
      @Test func forwardCrossingFallsBackToLinearWhenSpeedInvalid() throws {
          let t = GateGeometry.forwardCrossingTime(
              gate: startFinishGate(),
              fix1: fix(t: 10, e: 0, n: -10, speed: -1),
              fix2: fix(t: 12, e: 0, n:  30, speed: -1))
          let tc = try #require(t)
          #expect(abs(tc - 10.5) < 0.01)   // linear: 10 + 0.25·2
      }

      // Reverse-direction geometric crossing (bearing 180° vs expected 0°) is rejected.
      @Test func reverseDirectionCrossingReturnsNil() {
          let t = GateGeometry.forwardCrossingTime(
              gate: startFinishGate(),
              fix1: fix(t: 1, e: 0, n:  5, speed: 10),
              fix2: fix(t: 2, e: 0, n: -5, speed: 10))
          #expect(t == nil)
      }

      // A segment that never reaches the line yields no crossing.
      @Test func nonCrossingSegmentReturnsNil() {
          let t = GateGeometry.forwardCrossingTime(
              gate: startFinishGate(),
              fix1: fix(t: 1, e: 0, n: 10, speed: 10),
              fix2: fix(t: 2, e: 0, n: 30, speed: 10))   // both north of the line
          #expect(t == nil)
      }

      // Equirectangular distance matches the ENU offsets that built the coordinates.
      @Test func distanceMetersMatchesEnuOffsets() {
          let a     = enuCoord(e: 0,   n: 0)
          let north = enuCoord(e: 0,   n: 100)
          let east  = enuCoord(e: 150, n: 0)
          #expect(abs(GateGeometry.distanceMeters(latA: a.lat, lonA: a.lon, latB: north.lat, lonB: north.lon) - 100) < 0.5)
          #expect(abs(GateGeometry.distanceMeters(latA: a.lat, lonA: a.lon, latB: east.lat,  lonB: east.lon)  - 150) < 0.5)
          #expect(GateGeometry.distanceMeters(latA: a.lat, lonA: a.lon, latB: a.lat, lonB: a.lon) == 0)
      }

      // gateEndpoints: `width` apart, centred on the point, and perpendicular to the course.
      @Test func gateEndpointsAreWidthApartCentredAndPerpendicular() {
          let width = 20.0
          let cosLat = cos(kOriginLat * .pi / 180)

          // Course 0° (northbound) → an east/west line.
          let e0 = GateGeometry.gateEndpoints(centerLat: kOriginLat, centerLon: kOriginLon,
                                              courseDegrees: 0, width: width)
          #expect(abs(GateGeometry.distanceMeters(latA: e0.aLat, lonA: e0.aLon, latB: e0.bLat, lonB: e0.bLon) - width) < 0.1)
          #expect(abs((e0.aLat + e0.bLat) / 2 - kOriginLat) < 1e-9)
          #expect(abs((e0.aLon + e0.bLon) / 2 - kOriginLon) < 1e-9)
          let a0 = GateGeometry.project(lat: e0.aLat, lon: e0.aLon, midLat: kOriginLat, midLon: kOriginLon, cosMidLat: cosLat)
          let b0 = GateGeometry.project(lat: e0.bLat, lon: e0.bLon, midLat: kOriginLat, midLon: kOriginLon, cosMidLat: cosLat)
          let brg0 = GateGeometry.bearing(east: b0.x - a0.x, north: b0.y - a0.y)
          #expect(abs(GateGeometry.angularDifference(brg0, 0) - 90) < 0.5)

          // Course 90° (eastbound) → a north/south line, still perpendicular.
          let e90 = GateGeometry.gateEndpoints(centerLat: kOriginLat, centerLon: kOriginLon,
                                               courseDegrees: 90, width: width)
          let a90 = GateGeometry.project(lat: e90.aLat, lon: e90.aLon, midLat: kOriginLat, midLon: kOriginLon, cosMidLat: cosLat)
          let b90 = GateGeometry.project(lat: e90.bLat, lon: e90.bLon, midLat: kOriginLat, midLon: kOriginLon, cosMidLat: cosLat)
          let brg90 = GateGeometry.bearing(east: b90.x - a90.x, north: b90.y - a90.y)
          #expect(abs(GateGeometry.angularDifference(brg90, 90) - 90) < 0.5)
      }
  }
  ```

- [ ] **2. Run the new suite — expect FAIL (compile error: `cannot find 'GateGeometry' in scope`):**
  ```
  xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/GateGeometryTests
  ```

- [ ] **3. Create the implementation** `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Recording/GateGeometry.swift` (relocate the pure math; one radius `6_371_000`):
  ```swift
  // GateGeometry.swift
  // LapCoachAI - Pure, non-isolated crossing geometry shared by the crossing engine and the
  // sector engine. Extracted from LapTimingEngine (projection + directional intersection +
  // constant-accel crossing time) and TrackStore (perpendicular gate endpoints) per SP2 §5.7.
  // One earth radius (6_371_000, mean-Earth) unifies gate placement and crossing detection (§4.6).

  import Foundation

  enum GateGeometry {

      /// Local tangent-plane offset in metres. x = east, y = north.
      struct Vec2: Equatable { var x: Double; var y: Double }

      /// Mean-Earth radius used by every projection in the app's crossing geometry.
      static let earthRadius = 6_371_000.0

      // MARK: - Relocated low-level helpers (used by LapTimingEngine and by the public API below)

      /// Equirectangular projection of a lat/lon onto the plane tangent at (midLat, midLon).
      static func project(lat: Double, lon: Double,
                          midLat: Double, midLon: Double, cosMidLat: Double) -> Vec2 {
          let dLat = (lat - midLat) * .pi / 180
          let dLon = (lon - midLon) * .pi / 180
          return Vec2(x: dLon * cosMidLat * earthRadius, y: dLat * earthRadius)
      }

      /// Parameter s ∈ [0,1] along P1→P2 where it crosses gate segment A–B (all projected), or nil.
      static func intersectionParameter(p1: Vec2, p2: Vec2, gateA: Vec2, gateB: Vec2) -> Double? {
          let r = Vec2(x: p2.x - p1.x, y: p2.y - p1.y)            // fix segment direction
          let sv = Vec2(x: gateB.x - gateA.x, y: gateB.y - gateA.y)  // gate segment direction
          let denom = r.x * sv.y - r.y * sv.x
          guard abs(denom) > 1e-9 else { return nil }             // parallel / zero-length
          let qpx = gateA.x - p1.x
          let qpy = gateA.y - p1.y
          let s = (qpx * sv.y - qpy * sv.x) / denom               // along the fix segment
          let u = (qpx * r.y - qpy * r.x) / denom                 // along the gate segment
          guard s >= 0, s <= 1, u >= 0, u <= 1 else { return nil }
          return s
      }

      /// Compass bearing (0° = north, clockwise) of an east/north movement vector.
      static func bearing(east: Double, north: Double) -> Double {
          var deg = atan2(east, north) * 180 / .pi
          if deg < 0 { deg += 360 }
          return deg
      }

      /// Smallest absolute angular difference between two bearings, in [0, 180].
      static func angularDifference(_ a: Double, _ b: Double) -> Double {
          var d = abs(a - b).truncatingRemainder(dividingBy: 360)
          if d > 180 { d = 360 - d }
          return d
      }

      /// Crossing time: linear in the intersection parameter s, refined with a constant-acceleration
      /// model from v1,v2 when both speeds are valid; falls back to linear otherwise.
      static func crossingTime(t1: SessionTime, t2: SessionTime, s: Double, v1: Double, v2: Double) -> SessionTime {
          let dt = t2 - t1
          if v1 >= 0, v2 >= 0, dt > 0 {
              let a = (v2 - v1) / dt
              if abs(a) > 1e-6 {
                  let dNorm = v1 * dt + 0.5 * a * dt * dt     // constant-accel arc length (normaliser)
                  let disc = v1 * v1 + 2 * a * s * dNorm      // = v(at s)² ≥ 0 when v2 ≥ 0
                  if disc >= 0 {
                      let tau = (-v1 + disc.squareRoot()) / a
                      if tau >= 0, tau <= dt {
                          return t1 + tau
                      }
                  }
              }
          }
          return t1 + s * dt
      }

      // MARK: - Public API (frozen SP2 contract)

      /// Endpoints of a `width`-metre line centred on `(centerLat, centerLon)` and perpendicular to
      /// `courseDegrees`. A lies at bearing `course + 90°`, B at `course − 90°`, each `width/2` metres
      /// from the centre, using the local equirectangular projection (east = R·cosφ·Δλ, north = R·Δφ).
      static func gateEndpoints(centerLat: Double, centerLon: Double,
                                courseDegrees: Double, width: Double)
          -> (aLat: Double, aLon: Double, bLat: Double, bLon: Double) {
          let halfWidth = width / 2.0
          let cosLat = cos(centerLat * .pi / 180.0)

          func destination(bearingDegrees: Double) -> (lat: Double, lon: Double) {
              let bearingRad = bearingDegrees * .pi / 180.0
              let dEast = halfWidth * sin(bearingRad)
              let dNorth = halfWidth * cos(bearingRad)
              let dLat = (dNorth / earthRadius) * 180.0 / .pi
              let dLon = (dEast / (earthRadius * cosLat)) * 180.0 / .pi
              return (centerLat + dLat, centerLon + dLon)
          }

          let a = destination(bearingDegrees: courseDegrees + 90.0)
          let b = destination(bearingDegrees: courseDegrees - 90.0)
          return (a.lat, a.lon, b.lat, b.lon)
      }

      /// Equirectangular ground distance in metres between two lat/lon points (about their midpoint).
      static func distanceMeters(latA: Double, lonA: Double, latB: Double, lonB: Double) -> Double {
          let midLat = (latA + latB) / 2
          let cosMidLat = cos(midLat * .pi / 180)
          let north = (latB - latA) * .pi / 180 * earthRadius
          let east = (lonB - lonA) * .pi / 180 * cosMidLat * earthRadius
          return (east * east + north * north).squareRoot()
      }

      /// The interpolated session time at which `fix1 → fix2` crosses `gate` in its forward direction,
      /// or nil if the segment does not cross the gate or the movement bearing is outside
      /// `bearingTolerance` of `gate.expectedBearing`. Projects both fixes and the gate about the gate
      /// midpoint, intersects, checks direction, then interpolates via `crossingTime`.
      static func forwardCrossingTime(gate: GateLine, fix1: GPSSample, fix2: GPSSample,
                                      bearingTolerance: Double = 60) -> SessionTime? {
          let midLat = (gate.aLat + gate.bLat) / 2
          let midLon = (gate.aLon + gate.bLon) / 2
          let cosMidLat = cos(midLat * .pi / 180)
          let gateA = project(lat: gate.aLat, lon: gate.aLon, midLat: midLat, midLon: midLon, cosMidLat: cosMidLat)
          let gateB = project(lat: gate.bLat, lon: gate.bLon, midLat: midLat, midLon: midLon, cosMidLat: cosMidLat)
          let p1 = project(lat: fix1.latitude, lon: fix1.longitude, midLat: midLat, midLon: midLon, cosMidLat: cosMidLat)
          let p2 = project(lat: fix2.latitude, lon: fix2.longitude, midLat: midLat, midLon: midLon, cosMidLat: cosMidLat)
          guard let s = intersectionParameter(p1: p1, p2: p2, gateA: gateA, gateB: gateB) else { return nil }
          let moveBearing = bearing(east: p2.x - p1.x, north: p2.y - p1.y)
          guard angularDifference(moveBearing, gate.expectedBearing) <= bearingTolerance else { return nil }
          return crossingTime(t1: fix1.t, t2: fix2.t, s: s, v1: fix1.speed, v2: fix2.speed)
      }
  }
  ```

- [ ] **4. Run the new suite — expect PASS (6 tests green):**
  ```
  xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/GateGeometryTests
  ```

- [ ] **5. Refactor `LapTimingEngine` to call `GateGeometry`** with identical behavior — replace the full contents of `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Recording/LapTimingEngine.swift` with (note: `GateLine`/`LapCrossing` stay here; the private `Vec2`, static/instance `project`, `intersectionParameter`, `bearing`, `angularDifference`, `crossingTime`, and `earthRadius` are deleted — now sourced from `GateGeometry`):
  ```swift
  // LapTimingEngine.swift
  // LapCoachAI - Pure line-crossing lap detection (Foundation only).
  // One value type over (fix stream, gate): unit-tested against synthetic streams and
  // re-run by SessionRecoveryService over a stored blob to rebuild laps after a crash.
  // Geometry (projection / directional intersection / crossing-time interpolation) lives in
  // the shared, non-isolated GateGeometry (SP2 §5.7); this type owns the stateful acceptance policy.

  import Foundation

  // MARK: - Gate & crossing value types

  struct GateLine: Equatable {
      var aLat: Double
      var aLon: Double
      var bLat: Double
      var bLon: Double
      var expectedBearing: Double   // degrees, 0..<360
  }

  struct LapCrossing: Equatable {
      var sessionTime: SessionTime
      var lapNumber: Int            // 0 == out-lap boundary → lap 1 start
      var isOutLap: Bool
  }

  // MARK: - Lap timing engine

  struct LapTimingEngine {

      // Configuration
      private let gate: GateLine
      private let minLapTime: TimeInterval
      private let minLapDistance: Double
      private let accuracyThreshold: Double
      private let degradedAfter: TimeInterval
      private let degradedThreshold: Double

      // Acceptance constants (§6.1)
      private let minCrossingSpeed: Double = 3.0    // m/s
      private let maxBearingDelta: Double = 60.0    // degrees

      // Projected gate (ENU metres about the gate midpoint)
      private let midLat: Double
      private let midLon: Double
      private let cosMidLat: Double
      private let gateA: GateGeometry.Vec2
      private let gateB: GateGeometry.Vec2

      // Mutable state
      private var prevFix: GPSSample?
      private var firstFixT: SessionTime?
      private var lastCrossingT: SessionTime?
      private var distanceSinceCrossing: Double = 0
      private var crossingCount: Int = 0
      private var degradedEngaged: Bool = false

      // Read-only state
      var isArmed: Bool { crossingCount == 0 }
      var currentLapNumber: Int { crossingCount }
      var isDegraded: Bool { degradedEngaged }

      init(gate: GateLine,
           minLapTime: TimeInterval = 10,
           minLapDistance: Double = 100,
           accuracyThreshold: Double = 15,
           degradedAfter: TimeInterval = 180,
           degradedThreshold: Double = 20) {
          self.gate = gate
          self.minLapTime = minLapTime
          self.minLapDistance = minLapDistance
          self.accuracyThreshold = accuracyThreshold
          self.degradedAfter = degradedAfter
          self.degradedThreshold = degradedThreshold

          let mLat = (gate.aLat + gate.bLat) / 2
          let mLon = (gate.aLon + gate.bLon) / 2
          self.midLat = mLat
          self.midLon = mLon
          let cLat = cos(mLat * .pi / 180)
          self.cosMidLat = cLat
          self.gateA = GateGeometry.project(lat: gate.aLat, lon: gate.aLon,
                                            midLat: mLat, midLon: mLon, cosMidLat: cLat)
          self.gateB = GateGeometry.project(lat: gate.bLat, lon: gate.bLon,
                                            midLat: mLat, midLon: mLon, cosMidLat: cLat)
      }

      /// Feed each structurally-valid fix in time order. Returns a crossing when one is accepted.
      mutating func ingest(_ fix: GPSSample) -> LapCrossing? {
          if firstFixT == nil { firstFixT = fix.t }

          // Degraded latch (§6.1): once degradedAfter seconds pass with no crossing since the
          // reference (last crossing, or the first fix), widen the accuracy gate and stay widened.
          let reference = lastCrossingT ?? firstFixT ?? fix.t
          if !degradedEngaged, fix.t - reference >= degradedAfter {
              degradedEngaged = true
          }
          let threshold = degradedEngaged ? degradedThreshold : accuracyThreshold

          guard let prev = prevFix else {
              prevFix = fix
              return nil
          }
          let dt = fix.t - prev.t
          guard dt > 0 else { return nil }   // out-of-order / duplicate timestamp: ignore, keep prev

          let p1 = GateGeometry.project(lat: prev.latitude, lon: prev.longitude,
                                        midLat: midLat, midLon: midLon, cosMidLat: cosMidLat)
          let p2 = GateGeometry.project(lat: fix.latitude, lon: fix.longitude,
                                        midLat: midLat, midLon: midLon, cosMidLat: cosMidLat)
          let segDx = p2.x - p1.x
          let segDy = p2.y - p1.y
          let segLen = (segDx * segDx + segDy * segDy).squareRoot()

          defer { prevFix = fix }

          guard let s = GateGeometry.intersectionParameter(p1: p1, p2: p2, gateA: gateA, gateB: gateB) else {
              distanceSinceCrossing += segLen
              return nil
          }

          // Acceptance gates (§6.1): accuracy (possibly widened), speed, direction, debounce.
          let accOK = prev.horizontalAccuracy > 0 && prev.horizontalAccuracy <= threshold
              && fix.horizontalAccuracy > 0 && fix.horizontalAccuracy <= threshold
          let speedOK = (segLen / dt) > minCrossingSpeed
          let moveBearing = GateGeometry.bearing(east: segDx, north: segDy)
          let dirOK = GateGeometry.angularDifference(moveBearing, gate.expectedBearing) <= maxBearingDelta

          let tCross = GateGeometry.crossingTime(t1: prev.t, t2: fix.t, s: s, v1: prev.speed, v2: fix.speed)

          let distToCrossing = distanceSinceCrossing + s * segLen
          let debounceOK: Bool
          if let last = lastCrossingT {
              debounceOK = (tCross - last) >= minLapTime && distToCrossing >= minLapDistance
          } else {
              debounceOK = true   // the out-lap boundary is never debounced
          }

          guard accOK, speedOK, dirOK, debounceOK else {
              distanceSinceCrossing += segLen
              return nil
          }

          let closingLap = crossingCount             // 0 closes the out-lap, then 1..N close laps
          let isOut = crossingCount == 0
          crossingCount += 1
          lastCrossingT = tCross
          distanceSinceCrossing = (1 - s) * segLen   // carry the post-crossing remainder
          return LapCrossing(sessionTime: tCross, lapNumber: closingLap, isOutLap: isOut)
      }
  }
  ```

- [ ] **6. Regression gate — run `LapTimingEngineTests`, expect PASS (all 7 green, behavior unchanged):**
  ```
  xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/LapTimingEngineTests
  ```

- [ ] **7. Refactor `TrackStore` to call the relocated helper** — replace the full contents of `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Services/TrackStore.swift` with (the private static `gateEndpoints` and its `6_378_137` radius are deleted; `calibrateStartFinish` now calls `GateGeometry.gateEndpoints`, unifying on `6_371_000`):
  ```swift
  // TrackStore.swift
  // LapCoachAI - Track & start/finish gate storage: sample seeding, gate lookup, drive-through calibration.

  import Foundation
  import SwiftData

  @MainActor
  final class TrackStore {
      private let context: ModelContext

      init(context: ModelContext) {
          self.context = context
      }

      // MARK: - Sample seeding

      private struct SampleSeed {
          let name: String
          let lat: Double
          let lon: Double
      }

      private static let sampleSeeds: [SampleSeed] = [
          SampleSeed(name: "ProKart Karachi", lat: 24.9261, lon: 67.0928),
          SampleSeed(name: "Dubai Kartdrome", lat: 25.0502, lon: 55.2416),
          SampleSeed(name: "Bahrain Karting Circuit", lat: 26.0325, lon: 50.5106),
          SampleSeed(name: "Test Track (Current Location)", lat: 37.3352, lon: -122.0096)
      ]

      /// Longitudinal half-extent (~10 m) of the provisional placeholder line; irrelevant while `needsCalibration == true`.
      private static let placeholderHalfWidthDegrees = 0.00009

      /// Seeds the four sample tracks with provisional, uncalibrated start/finish gates. No-op if any track already exists.
      func seedSampleTracksIfNeeded() {
          guard allTracks().isEmpty else { return }
          for seed in Self.sampleSeeds {
              let track = TrackModel(name: seed.name,
                                     legacyStartLat: seed.lat,
                                     legacyStartLon: seed.lon)
              let gate = TrackGate(kind: 0,
                                   orderIndex: 0,
                                   aLat: seed.lat,
                                   aLon: seed.lon - Self.placeholderHalfWidthDegrees,
                                   bLat: seed.lat,
                                   bLon: seed.lon + Self.placeholderHalfWidthDegrees,
                                   expectedBearing: 0,
                                   needsCalibration: true)
              track.gates.append(gate)   // cascade relationship inserts the gate with the track
              context.insert(track)
          }
          do { try context.save() } catch { print("TrackStore: seed save failed - \(error)") }
      }

      // MARK: - Queries

      func allTracks() -> [TrackModel] {
          (try? context.fetch(FetchDescriptor<TrackModel>())) ?? []
      }

      private func track(with id: UUID) -> TrackModel? {
          allTracks().first { $0.id == id }
      }

      /// The calibrated start/finish line, or `nil` while the gate still needs a clean drive-through.
      func startFinishGate(for trackId: UUID) -> GateLine? {
          guard let track = track(with: trackId),
                let gate = track.gates.first(where: { $0.kind == 0 }),
                gate.needsCalibration == false else { return nil }
          return GateLine(aLat: gate.aLat, aLon: gate.aLon,
                          bLat: gate.bLat, bLon: gate.bLon,
                          expectedBearing: gate.expectedBearing)
      }

      // MARK: - Calibration

      /// Writes the real start/finish line from a clean drive-through: a `width`-metre gate centred on the
      /// crossing point and perpendicular to `courseDegrees` (via the shared `GateGeometry.gateEndpoints`,
      /// R = 6_371_000 — the same projection the crossing engine uses), and clears the calibration flag.
      func calibrateStartFinish(trackId: UUID,
                                crossingLat: Double,
                                crossingLon: Double,
                                courseDegrees: Double,
                                width: Double) {
          guard let track = track(with: trackId),
                let gate = track.gates.first(where: { $0.kind == 0 }) else { return }
          let ends = GateGeometry.gateEndpoints(centerLat: crossingLat,
                                                centerLon: crossingLon,
                                                courseDegrees: courseDegrees,
                                                width: width)
          gate.aLat = ends.aLat
          gate.aLon = ends.aLon
          gate.bLat = ends.bLat
          gate.bLon = ends.bLon
          gate.expectedBearing = courseDegrees
          gate.needsCalibration = false
          do { try context.save() } catch { print("TrackStore: calibrate save failed - \(error)") }
      }
  }
  ```

- [ ] **8. Regression gate — run `TrackStoreTests`, expect PASS (both tests green; the ~0.02 m width shift from the radius change stays inside the suite's 0.5 m tolerance, and its perpendicular/centred checks are radius-independent):**
  ```
  xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TrackStoreTests
  ```

- [ ] **9. Belt-and-suspenders regression — run the crossing-consumer suites that also depend on the calibrated gate, expect PASS:**
  ```
  xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionRecoveryTests -only-testing:lapCoachAiTests/RecordingCoordinatorTests
  ```

- [ ] **10. Commit:**
  ```
  git add lapCoachAi/Recording/GateGeometry.swift \
          lapCoachAi/Recording/LapTimingEngine.swift \
          lapCoachAi/Services/TrackStore.swift \
          lapCoachAiTests/GateGeometryTests.swift
  git commit -m "$(cat <<'EOF'
  refactor(geometry): extract shared GateGeometry from LapTimingEngine and TrackStore

  Relocate projection, directional segment intersection, constant-accel crossing-time
  interpolation, and perpendicular gateEndpoints into a pure non-isolated GateGeometry;
  unify the earth radius on 6_371_000 (resolves the SP1 placement/detection mismatch).
  LapTimingEngine and TrackStore.calibrateStartFinish now call it with identical behavior;
  LapTimingEngineTests (7) and TrackStoreTests (2) stay green. Adds forwardCrossingTime +
  distanceMeters for SP2 SectorGating/SectorTimingEngine, covered by new GateGeometryTests.

  Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB
  EOF
  )"
  ```

---

### Task 2: ReferenceLapSelector — pick the fastest analyzable lap

Pure selection unit (§5.1): among a session's laps, choose the fastest lap that is clean enough to derive track geometry from. An **analyzable** lap must be `isComplete && !isOutLap`, carry both crossing times (`startT != nil && endT != nil`), have `>= minFixes` GPS fixes, and cover `>= minDistanceMeters` of along-track distance (the last guard rejects a stationary/idling lap with a long duration but ~0 distance). Rule: among analyzable laps pick the lowest `lapTime`; `nil` if none qualifies.

**Depends on:** Task 1 (`GateGeometry`) must land first — this task calls `GateGeometry.distanceMeters`.

**Files:**
- Create: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Analysis/ReferenceLapSelector.swift` (new `Analysis/` folder; file-system-synchronized Xcode group auto-includes it — no pbxproj edits)
- Test: `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/ReferenceLapSelectorTests.swift`

**Interfaces:**
- Consumes:
  - `GateGeometry.distanceMeters(latA:Double, lonA:Double, latB:Double, lonB:Double) -> Double` (Task 1 — equirectangular, R = 6_371_000)
  - `LapData` (SP1 `@Model`): `lapNumber:Int`, `lapTime:Double`, `startT:Double?`, `endT:Double?`, `isComplete:Bool`, `isOutLap:Bool`
  - `GPSSample` (SP1): `latitude:Double`, `longitude:Double`
- Produces (exact signature later tasks depend on — Tasks 8, 9):
  ```swift
  enum ReferenceLapSelector {
      static func select(laps: [LapData],
                         gpsByLap: [Int: [GPSSample]],
                         minFixes: Int = 10,
                         minDistanceMeters: Double = 200) -> LapData?
  }
  ```

---

1. [ ] **Write the failing test.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/ReferenceLapSelectorTests.swift` with the complete contents below. It mirrors the SP1 synthetic-fix style (local metres about the equator, `cos(lat) = 1`), builds `LapData` rows + a `[lapNumber: [GPSSample]]` map, and asserts each rejection rule plus fastest-wins and nil-when-none.

    ```swift
    // ReferenceLapSelectorTests.swift
    // LapCoachAI - SP2: reference-lap selection (fastest analyzable lap) tests.

    import Testing
    import Foundation
    @testable import lapCoachAi

    // MARK: - Synthetic fixes (local metres about the equator, cos(lat) = 1)

    private let kEarthRadius = 6_371_000.0   // matches GateGeometry.distanceMeters

    /// `count` 1 Hz fixes heading due north, `stepMeters` apart.
    /// Along-track distance ≈ (count - 1) * stepMeters (lat-only change reverses the projection exactly).
    private func northLine(count: Int, stepMeters: Double, speed: Double = 20) -> [GPSSample] {
        (0..<count).map { i in
            let latDeg = (Double(i) * stepMeters / kEarthRadius) * 180 / .pi
            return GPSSample(t: Double(i), latitude: latDeg, longitude: 0, altitude: 0,
                             speed: speed, speedAccuracy: 1, course: 0, courseAccuracy: 1,
                             horizontalAccuracy: 5, verticalAccuracy: 5)
        }
    }

    /// `count` 1 Hz fixes all at the same coordinate — a stationary / idling stint (distance ≈ 0).
    private func idleFixes(count: Int) -> [GPSSample] {
        (0..<count).map { i in
            GPSSample(t: Double(i), latitude: 0, longitude: 0, altitude: 0,
                      speed: 0, speedAccuracy: 1, course: -1, courseAccuracy: -1,
                      horizontalAccuracy: 5, verticalAccuracy: 5)
        }
    }

    private func makeLap(_ n: Int, lapTime: Double,
                         isComplete: Bool = true, isOutLap: Bool = false,
                         startT: Double? = 0, endT: Double? = 100) -> LapData {
        LapData(lapNumber: n, lapTime: lapTime, maxSpeed: 30, avgSpeed: 20,
                startT: startT, endT: endT, isComplete: isComplete, isOutLap: isOutLap)
    }

    /// A clearly-analyzable GPS slice: 30 fixes × 20 m ≈ 580 m, well over the 200 m / 10-fix floors.
    private func validSlice() -> [GPSSample] { northLine(count: 30, stepMeters: 20) }

    @Suite struct ReferenceLapSelectorTests {

        // (1) Among several valid laps, the lowest lapTime wins.
        @Test func picksFastestAnalyzableLap() {
            let laps = [makeLap(1, lapTime: 65),
                        makeLap(2, lapTime: 60),
                        makeLap(3, lapTime: 62)]
            let gps = [1: validSlice(), 2: validSlice(), 3: validSlice()]

            let ref = ReferenceLapSelector.select(laps: laps, gpsByLap: gps)
            #expect(ref?.lapNumber == 2)
        }

        // (2) The out-lap is never the reference, even when it is the fastest.
        @Test func rejectsOutLapEvenIfFastest() {
            let laps = [makeLap(0, lapTime: 40, isOutLap: true),
                        makeLap(1, lapTime: 60)]
            let gps = [0: validSlice(), 1: validSlice()]

            let ref = ReferenceLapSelector.select(laps: laps, gpsByLap: gps)
            #expect(ref?.lapNumber == 1)
        }

        // (3) A stop-mid-lap partial (isComplete == false) is excluded, even when fastest.
        @Test func rejectsPartialLapEvenIfFastest() {
            let laps = [makeLap(1, lapTime: 30, isComplete: false),
                        makeLap(2, lapTime: 60)]
            let gps = [1: validSlice(), 2: validSlice()]

            let ref = ReferenceLapSelector.select(laps: laps, gpsByLap: gps)
            #expect(ref?.lapNumber == 2)
        }

        // (4) A lap with fewer than minFixes GPS fixes is excluded.
        @Test func rejectsTooFewFixes() {
            let laps = [makeLap(1, lapTime: 30),
                        makeLap(2, lapTime: 60)]
            let gps = [1: northLine(count: 8, stepMeters: 40),   // 8 < 10 fixes (but ~280 m)
                       2: validSlice()]

            let ref = ReferenceLapSelector.select(laps: laps, gpsByLap: gps)
            #expect(ref?.lapNumber == 2)
        }

        // (5) An idling lap (many fixes, long duration, ~0 distance) is excluded by the distance floor.
        @Test func rejectsIdlingLap() {
            let laps = [makeLap(1, lapTime: 25),                 // "fastest" but stationary
                        makeLap(2, lapTime: 60)]
            let gps = [1: idleFixes(count: 60),                  // 60 fixes, ~0 m travelled
                       2: validSlice()]

            let ref = ReferenceLapSelector.select(laps: laps, gpsByLap: gps)
            #expect(ref?.lapNumber == 2)
        }

        // (6) When nothing qualifies (out / partial / idle / too-few / missing endT), returns nil.
        @Test func returnsNilWhenNoAnalyzableLap() {
            let laps = [makeLap(0, lapTime: 40, isOutLap: true),
                        makeLap(1, lapTime: 30, isComplete: false),
                        makeLap(2, lapTime: 25),                 // idle slice below
                        makeLap(3, lapTime: 55),                 // too-few-fixes slice below
                        makeLap(4, lapTime: 58, endT: nil)]      // unbounded slice
            let gps = [0: validSlice(),
                       1: validSlice(),
                       2: idleFixes(count: 60),
                       3: northLine(count: 5, stepMeters: 50),
                       4: validSlice()]

            #expect(ReferenceLapSelector.select(laps: laps, gpsByLap: gps) == nil)
            // Empty input is also nil.
            #expect(ReferenceLapSelector.select(laps: [], gpsByLap: [:]) == nil)
        }
    }
    ```

2. [ ] **Run the test — expect FAIL (does not compile).** `ReferenceLapSelector` does not exist yet, so the test target fails to build (unresolved identifier). This is the intended red state.

    ```bash
    xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/ReferenceLapSelectorTests
    ```

3. [ ] **Write the minimal implementation.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Analysis/ReferenceLapSelector.swift` with the complete contents below.

    ```swift
    // ReferenceLapSelector.swift
    // LapCoachAI - SP2: pick the fastest analyzable lap to derive a session's track geometry.

    import Foundation

    /// Chooses the *reference lap* for a session: the fastest lap clean enough to derive
    /// sector geometry from. An **analyzable** lap must be complete, not an out-lap, carry
    /// both crossing times, have at least `minFixes` GPS fixes, and cover at least
    /// `minDistanceMeters` of along-track distance — the last guard rejects a stationary /
    /// idling lap that has a long duration but ~0 distance. Returns `nil` when none qualifies.
    enum ReferenceLapSelector {

        static func select(laps: [LapData],
                           gpsByLap: [Int: [GPSSample]],
                           minFixes: Int = 10,
                           minDistanceMeters: Double = 200) -> LapData? {
            laps
                .filter { lap in
                    guard lap.isComplete,
                          !lap.isOutLap,
                          lap.startT != nil,
                          lap.endT != nil
                    else { return false }
                    let fixes = gpsByLap[lap.lapNumber] ?? []
                    guard fixes.count >= minFixes else { return false }
                    return alongTrackDistanceMeters(fixes) >= minDistanceMeters
                }
                .min { $0.lapTime < $1.lapTime }
        }

        /// Cumulative equirectangular distance along consecutive fixes (metres).
        private static func alongTrackDistanceMeters(_ fixes: [GPSSample]) -> Double {
            guard fixes.count >= 2 else { return 0 }
            var total = 0.0
            for i in 1..<fixes.count {
                total += GateGeometry.distanceMeters(latA: fixes[i - 1].latitude,
                                                     lonA: fixes[i - 1].longitude,
                                                     latB: fixes[i].latitude,
                                                     lonB: fixes[i].longitude)
            }
            return total
        }
    }
    ```

4. [ ] **Run the test — expect PASS.** All six tests green.

    ```bash
    xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/ReferenceLapSelectorTests
    ```

5. [ ] **Commit.**

    ```bash
    cd /Users/hassan/Developer/lapCoachAi
    git add lapCoachAi/Analysis/ReferenceLapSelector.swift lapCoachAiTests/ReferenceLapSelectorTests.swift
    git commit -m "feat(analysis): add ReferenceLapSelector (fastest analyzable lap)

    Pure selector for SP2: filters to complete, non-out laps with both crossing
    times, >=minFixes fixes, and >=minDistanceMeters along-track distance (via
    GateGeometry.distanceMeters), then picks the lowest lapTime. Rejects out-lap,
    partial, too-few-fixes, and idling (~0 distance) laps; nil when none qualify.

    Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>
    Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB"
    ```

---

### Task 3: SectorGating — equal-thirds sector-gate placement

Place the two sector-boundary gates (S1, S2) at 1/3 and 2/3 of the reference lap's along-track distance, each perpendicular to the local travel heading, with a degeneracy guard that returns `nil` for stationary / too-short / <2-fix laps. Pure enum, no persistence (Task 8 persists), no isolation (callable from any context).

**Files:**
- Create: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Analysis/SectorGating.swift`
- Test: `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/SectorGatingTests.swift`
- Modify: none (file-system-synchronized group auto-includes the new `Analysis/` file; no pbxproj edits)

**Interfaces:**

Consumes (must already exist):
- `GateGeometry.distanceMeters(latA:Double, lonA:Double, latB:Double, lonB:Double) -> Double` — Task 1, equirectangular, R=6_371_000
- `GateGeometry.gateEndpoints(centerLat:Double, centerLon:Double, courseDegrees:Double, width:Double) -> (aLat:Double,aLon:Double,bLat:Double,bLon:Double)` — Task 1, perpendicular-line helper
- `GPSSample { t:SessionTime; latitude,longitude,…:Double }` — SP1
- `GateLine { aLat,aLon,bLat,bLon,expectedBearing:Double }` — SP1
- `typealias SessionTime = Double` — SP1

Produces (later tasks — Task 8 `TrackStore.ensureSectorGates`, Task 9 view model — rely on this EXACT signature):
```swift
enum SectorGating {
    // gates at 1/3 & 2/3 along-track distance, perpendicular to local heading, width m;
    // nil if degenerate (D < minDistanceMeters or < 2 fixes)
    static func sectorGates(referenceLap:[GPSSample], width:Double = 20, minDistanceMeters:Double = 200) -> (s1:GateLine, s2:GateLine)?
}
```

---

TDD steps:

- [ ] **1. Write the failing test.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/SectorGatingTests.swift` with a synthetic 300 m square loop (perimeter ~1200 m): its 1/3 point (400 m) falls on the eastbound leg (heading 90°) and its 2/3 point (800 m) on the southbound leg (heading 180°), giving hand-checkable gate centers and headings. Also assert the degeneracy guard for a stationary lap, a too-short lap, and <2 fixes.

```swift
// SectorGatingTests.swift
// LapCoachAI - Sector-gate auto-placement: equal-thirds along-track, perpendicular to heading, degeneracy guard.

import Testing
import Foundation
@testable import lapCoachAi

// MARK: - Synthetic loop helpers (local ENU frame ↔ lat/lon)

private let kOriginLat = 25.0500
private let kOriginLon = 55.2416
private let kEarthRadius = 6_371_000.0

private func enuCoord(e: Double, n: Double) -> (lat: Double, lon: Double) {
    let lat = kOriginLat + (n / kEarthRadius) * 180 / .pi
    let lon = kOriginLon + (e / (kEarthRadius * cos(kOriginLat * .pi / 180))) * 180 / .pi
    return (lat, lon)
}

/// Inverse of `enuCoord`: recover east/north metres about the origin from a coordinate.
private func enuOf(lat: Double, lon: Double) -> (e: Double, n: Double) {
    let n = (lat - kOriginLat) * .pi / 180 * kEarthRadius
    let e = (lon - kOriginLon) * .pi / 180 * kEarthRadius * cos(kOriginLat * .pi / 180)
    return (e, n)
}

private func fix(t: Double, e: Double, n: Double, speed: Double = 15) -> GPSSample {
    let c = enuCoord(e: e, n: n)
    return GPSSample(t: t, latitude: c.lat, longitude: c.lon, altitude: 0,
                     speed: speed, speedAccuracy: 1, course: 0, courseAccuracy: 1,
                     horizontalAccuracy: 5, verticalAccuracy: 5)
}

/// A 300 m square loop (perimeter ~1200 m), one fix every 50 m, closing back to the origin.
/// ⅓ (400 m) lands on the eastbound leg (bearing 90°); ⅔ (800 m) on the southbound leg (bearing 180°).
private func squareLoop() -> [GPSSample] {
    var samples: [GPSSample] = []
    var t = 0.0
    func leg(from: (e: Double, n: Double), to: (e: Double, n: Double)) {
        let steps = 6                       // 6 × 50 m = one 300 m leg; the endpoint is owned by the next leg
        for s in 0..<steps {
            let f = Double(s) / Double(steps)
            samples.append(fix(t: t,
                               e: from.e + (to.e - from.e) * f,
                               n: from.n + (to.n - from.n) * f))
            t += 1
        }
    }
    leg(from: (0, 0),     to: (0, 300))     // north
    leg(from: (0, 300),   to: (300, 300))   // east
    leg(from: (300, 300), to: (300, 0))     // south
    leg(from: (300, 0),   to: (0, 0))       // west
    samples.append(fix(t: t, e: 0, n: 0))   // close the loop
    return samples
}

/// Smallest unsigned angle between two compass bearings (degrees).
private func angularDiff(_ a: Double, _ b: Double) -> Double {
    var d = abs(a - b).truncatingRemainder(dividingBy: 360)
    if d > 180 { d = 360 - d }
    return d
}

@Suite struct SectorGatingTests {

    // (1) Two gates land at ⅓ / ⅔ along-track distance and are perpendicular to the local heading.
    @Test func placesTwoPerpendicularGatesAtThirds() throws {
        let gates = try #require(SectorGating.sectorGates(referenceLap: squareLoop()))

        // ── sector-1 boundary near (e=100, n=300), heading due-east (90°) ──
        let c1 = enuOf(lat: (gates.s1.aLat + gates.s1.bLat) / 2,
                       lon: (gates.s1.aLon + gates.s1.bLon) / 2)
        #expect(abs(c1.e - 100) < 10)
        #expect(abs(c1.n - 300) < 10)
        #expect(angularDiff(gates.s1.expectedBearing, 90) < 5)

        // ── sector-2 boundary near (e=300, n=100), heading due-south (180°) ──
        let c2 = enuOf(lat: (gates.s2.aLat + gates.s2.bLat) / 2,
                       lon: (gates.s2.aLon + gates.s2.bLon) / 2)
        #expect(abs(c2.e - 300) < 10)
        #expect(abs(c2.n - 100) < 10)
        #expect(angularDiff(gates.s2.expectedBearing, 180) < 5)

        // ── s1 line spans ~20 m and is perpendicular to travel (projection onto heading ≈ 0) ──
        let a = enuOf(lat: gates.s1.aLat, lon: gates.s1.aLon)
        let b = enuOf(lat: gates.s1.bLat, lon: gates.s1.bLon)
        let gateE = a.e - b.e
        let gateN = a.n - b.n
        let travelE = sin(gates.s1.expectedBearing * .pi / 180)
        let travelN = cos(gates.s1.expectedBearing * .pi / 180)
        #expect(abs(hypot(gateE, gateN) - 20) < 1.5)               // ~20 m wide
        #expect(abs(gateE * travelE + gateN * travelN) < 1.0)      // ⟂ to travel direction
    }

    // (2) A stationary lap (all fixes coincident, D ≈ 0) trips the degeneracy guard → nil.
    @Test func returnsNilForStationaryLap() {
        let stationary = (0..<20).map { fix(t: Double($0), e: 0, n: 0) }
        #expect(SectorGating.sectorGates(referenceLap: stationary) == nil)
    }

    // (3) A lap shorter than minDistanceMeters (100 m line < 200 m) → nil.
    @Test func returnsNilForTooShortLap() {
        let shortLine = (0...4).map { fix(t: Double($0), e: 0, n: Double($0) * 25) }  // 100 m total
        #expect(SectorGating.sectorGates(referenceLap: shortLine) == nil)
    }

    // (4) Fewer than two fixes → nil.
    @Test func returnsNilForFewerThanTwoFixes() {
        #expect(SectorGating.sectorGates(referenceLap: []) == nil)
        #expect(SectorGating.sectorGates(referenceLap: [fix(t: 0, e: 0, n: 0)]) == nil)
    }
}
```

- [ ] **2. Run the test — expect FAIL (build error).** `SectorGating` does not exist yet, so the test target fails to compile ("Cannot find 'SectorGating' in scope"). This is the red state.

```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SectorGatingTests
```

- [ ] **3. Minimal implementation.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Analysis/SectorGating.swift`. Accumulate along-track distance with `GateGeometry.distanceMeters`, guard on `<2` fixes and `D < minDistanceMeters`, linearly interpolate the coordinate at `D/3` and `2D/3`, and build each perpendicular gate via `GateGeometry.gateEndpoints` with `expectedBearing` = the bracketing segment's compass heading. Marked `nonisolated` so this pure math is callable from any context under `SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor`.

```swift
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
    nonisolated static func sectorGates(referenceLap: [GPSSample],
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
    nonisolated private static func gate(at targetD: Double,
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
    nonisolated private static func compassBearing(fromLat: Double, fromLon: Double,
                                                   toLat: Double, toLon: Double) -> Double {
        let cosLat = cos(fromLat * .pi / 180.0)
        let dEast = (toLon - fromLon) * cosLat
        let dNorth = (toLat - fromLat)
        var deg = atan2(dEast, dNorth) * 180.0 / .pi
        if deg < 0 { deg += 360 }
        return deg
    }
}
```

- [ ] **4. Run the test — expect PASS.** All four tests in `SectorGatingTests` are green (gates at ~⅓/⅔ distance, perpendicular, ~20 m wide; `nil` for stationary / too-short / <2-fix laps).

```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SectorGatingTests
```

- [ ] **5. Commit.**

```
git add lapCoachAi/Analysis/SectorGating.swift lapCoachAiTests/SectorGatingTests.swift
git commit -m "feat(analysis): add SectorGating equal-thirds sector gate placement" -m "Places sector-1/sector-2 boundary GateLines at 1/3 and 2/3 of the reference
lap's along-track distance (GateGeometry.distanceMeters), each perpendicular
to the local heading via GateGeometry.gateEndpoints. Degeneracy guard returns
nil for <2 fixes or total distance below minDistanceMeters (stationary/short).

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB"
```

---

### Task 4: Sector timing (`SectorTimingEngine`) + ideal lap (`IdealLapCalculator`)

Compute per-lap sector 1/2/3 splits from the two interior sector gates by taking the **first forward crossing** of each (via the extracted `GateGeometry.forwardCrossingTime`, whose directional check rejects a reverse/return pass), then compose the within-session theoretical-best "ideal lap" as the min-per-sector sum, tracking which lap each best sector came from. Both units are pure and exhaustively unit-testable with synthetic laps of known crossing times (§5.4, §5.5, §10).

**Files:**
- Create: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Analysis/SectorTiming.swift`
- Test: `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/SectorTimingTests.swift`

**Interfaces:**

Consumes:
- `GPSSample`, `SessionTime`, `GateLine` — SP1 module types.
- `GateGeometry.forwardCrossingTime(gate: GateLine, fix1: GPSSample, fix2: GPSSample, bearingTolerance: Double = 60) -> SessionTime?` — Task 1 (pure, non-isolated). Its directional (movement-bearing vs `expectedBearing`) check and constant-acceleration crossing-time interpolation are what make the reverse-pass rejection and known-crossing tests hold.

Produces (exact signatures later tasks rely on — copied from the contract):
```swift
struct LapSectorTimes: Equatable { var s1: Double?; var s2: Double?; var s3: Double? }
enum SectorTimingEngine {
    static func sectorTimes(lap: [GPSSample], lapStart: SessionTime, lapEnd: SessionTime, s1: GateLine, s2: GateLine) -> LapSectorTimes
}
struct IdealLap: Equatable { var s1: Double; var s2: Double; var s3: Double; var total: Double; var s1Lap: Int; var s2Lap: Int; var s3Lap: Int }
enum IdealLapCalculator {
    static func compute(_ perLap: [(lap: Int, times: LapSectorTimes)]) -> IdealLap?   // best per sector; nil if any sector has no valid time
}
```
Consumed by Task 7 (`LapGeometryBuilder` sector segmentation) and Task 9 (`SessionAnalysisViewModel.sectorTable`, `.idealLap`).

---

#### TDD steps

- [ ] **1. Write the failing `SectorTimingEngine` tests.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/SectorTimingTests.swift`. Reuses the LapTimingEngineTests ENU→lat/lon synthetic-stream idiom so gate crossings land at exact known session times (constant 10 m/s ⇒ the crossing-time model degrades to linear ⇒ half-second crossings). Gates are 20 m wide, perpendicular to due-north travel (`expectedBearing = 0`).

```swift
// SectorTimingTests.swift
// LapCoachAI - Per-lap sector splits from gate crossings + within-session ideal lap.

import Testing
import Foundation
@testable import lapCoachAi

// MARK: - Synthetic-stream helpers (local ENU frame → lat/lon), mirroring LapTimingEngineTests.

private let kOriginLat = 25.0500
private let kOriginLon = 55.2416
private let kEarthRadius = 6_371_000.0

/// East/north metres about the origin → (lat, lon). Motion here is purely north (e = 0),
/// so every fix re-projects to its north coordinate exactly about any north-line gate midpoint.
private func enuCoord(e: Double, n: Double) -> (lat: Double, lon: Double) {
    let lat = kOriginLat + (n / kEarthRadius) * 180 / .pi
    let lon = kOriginLon + (e / (kEarthRadius * cos(kOriginLat * .pi / 180))) * 180 / .pi
    return (lat, lon)
}

private func fix(t: Double, e: Double, n: Double, speed: Double = 10) -> GPSSample {
    let c = enuCoord(e: e, n: n)
    return GPSSample(
        t: t,
        latitude: c.lat,
        longitude: c.lon,
        altitude: 0,
        speed: speed,
        speedAccuracy: 1,
        course: 0,
        courseAccuracy: 1,
        horizontalAccuracy: 5,
        verticalAccuracy: 5
    )
}

/// A 20 m-wide gate (e: −10…10) at north `n`, forward direction = due north (bearing 0).
private func northGate(atNorth n: Double) -> GateLine {
    let a = enuCoord(e: -10, n: n)
    let b = enuCoord(e:  10, n: n)
    return GateLine(aLat: a.lat, aLon: a.lon, bLat: b.lat, bLon: b.lon, expectedBearing: 0)
}

@Suite struct SectorTimingEngineTests {

    // A clean monotonic northbound lap: crossings land at known half-second times.
    // s1 @ n=105 → t=10.5, s2 @ n=205 → t=20.5. lapStart=0, lapEnd=30.
    @Test func cleanLapYieldsKnownSectorTimes() throws {
        let s1 = northGate(atNorth: 105)
        let s2 = northGate(atNorth: 205)
        var lap: [GPSSample] = []
        for i in 0...30 { lap.append(fix(t: Double(i), e: 0, n: 10 * Double(i))) }   // n: 0 → 300

        let times = SectorTimingEngine.sectorTimes(lap: lap, lapStart: 0, lapEnd: 30, s1: s1, s2: s2)

        let a1 = try #require(times.s1)
        let a2 = try #require(times.s2)
        let a3 = try #require(times.s3)
        #expect(abs(a1 - 10.5) < 0.01)   // t(s1)=10.5 − lapStart 0
        #expect(abs(a2 - 10.0) < 0.01)   // t(s2)=20.5 − t(s1)=10.5
        #expect(abs(a3 -  9.5) < 0.01)   // lapEnd 30 − t(s2)=20.5
    }

    // Directional check rejects a return/reverse pass. Within the slice the car first runs
    // SOUTH through both gate lines (reverse — s2 @ t=9.5, s1 @ t=14.5), then NORTH through
    // them (forward — s1 @ t=25.5, s2 @ t=30.5). Sector times must come from the FORWARD
    // crossings only. (A non-directional "first geometric crossing" would instead pick the
    // earlier reverse passes and produce s1=14.5, s2=−5.0 — provably rejected here.)
    @Test func reverseReturnPassIsRejected() throws {
        let s1 = northGate(atNorth: 55)
        let s2 = northGate(atNorth: 105)
        var lap: [GPSSample] = []
        for i in 0...20  { lap.append(fix(t: Double(i), e: 0, n: 200 - 10 * Double(i))) }  // t 0–20: south 200→0
        for i in 21...40 { lap.append(fix(t: Double(i), e: 0, n: 10 * Double(i) - 200)) }  // t 21–40: north 10→200

        let times = SectorTimingEngine.sectorTimes(lap: lap, lapStart: 0, lapEnd: 40, s1: s1, s2: s2)

        let a1 = try #require(times.s1)
        let a2 = try #require(times.s2)
        let a3 = try #require(times.s3)
        #expect(abs(a1 - 25.5) < 0.01)   // forward s1 @25.5 − lapStart 0  (reverse s1 @14.5 rejected)
        #expect(abs(a2 -  5.0) < 0.01)   // forward s2 @30.5 − forward s1 @25.5  (reverse s2 @9.5 rejected)
        #expect(abs(a3 -  9.5) < 0.01)   // lapEnd 40 − forward s2 @30.5
    }

    // A gate never crossed forward yields nil for the sectors that depend on it.
    // s1 @ n=55 crossed at t=5.5; s2 @ n=305 is beyond the lap's reach (peaks at n=250).
    @Test func uncrossedGateYieldsNilSectors() throws {
        let s1 = northGate(atNorth: 55)
        let s2 = northGate(atNorth: 305)
        var lap: [GPSSample] = []
        for i in 0...25 { lap.append(fix(t: Double(i), e: 0, n: 10 * Double(i))) }   // n: 0 → 250

        let times = SectorTimingEngine.sectorTimes(lap: lap, lapStart: 0, lapEnd: 25, s1: s1, s2: s2)

        let a1 = try #require(times.s1)
        #expect(abs(a1 - 5.5) < 0.01)   // s1 crossed forward at t=5.5
        #expect(times.s2 == nil)        // s2 never crossed forward
        #expect(times.s3 == nil)        // s3 depends on s2
    }
}
```

- [ ] **2. Run — expect FAIL (build error).** `SectorTimingEngine`/`LapSectorTimes` do not exist yet, so the test target fails to compile.

```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SectorTimingEngineTests
```
Expected: build failure — `cannot find 'SectorTimingEngine' in scope` (and `cannot find type 'LapSectorTimes' in scope`).

- [ ] **3. Minimal implementation — `LapSectorTimes` + `SectorTimingEngine`.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Analysis/SectorTiming.swift` (file-system-synchronized group — auto-included, no pbxproj edit).

```swift
// SectorTiming.swift
// LapCoachAI - Per-lap sector splits from gate crossings + within-session ideal lap.

import Foundation

/// Sector 1/2/3 durations for a single lap. A component is `nil` when the bounding
/// gate was not cleanly crossed in its forward direction (GPS dropout, missed gate).
struct LapSectorTimes: Equatable {
    var s1: Double?
    var s2: Double?
    var s3: Double?
}

/// Computes per-lap sector times from the two interior sector gates.
///
/// The lap is bounded by `lapStart`/`lapEnd` — the start/finish crossing times, i.e.
/// `LapData.startT` / `LapData.endT`. Using the first *forward* crossing of each gate
/// (`GateGeometry.forwardCrossingTime`, whose directional check rejects a return pass):
///   S1 = t(s1) − lapStart,  S2 = t(s2) − t(s1),  S3 = lapEnd − t(s2).
/// Any gate not cleanly crossed yields `nil` for the sectors that depend on it (§5.4).
enum SectorTimingEngine {
    static func sectorTimes(lap: [GPSSample],
                            lapStart: SessionTime,
                            lapEnd: SessionTime,
                            s1: GateLine,
                            s2: GateLine) -> LapSectorTimes {
        let t1 = firstForwardCrossing(lap: lap, gate: s1)
        let t2 = firstForwardCrossing(lap: lap, gate: s2)

        let sector1 = t1.map { $0 - lapStart }
        let sector2: Double? = (t1 != nil && t2 != nil) ? t2! - t1! : nil
        let sector3 = t2.map { lapEnd - $0 }

        return LapSectorTimes(s1: sector1, s2: sector2, s3: sector3)
    }

    /// The first consecutive fix pair that crosses `gate` in its forward direction.
    /// Reverse/return passes are rejected by `forwardCrossingTime`'s directional check.
    private static func firstForwardCrossing(lap: [GPSSample], gate: GateLine) -> SessionTime? {
        guard lap.count >= 2 else { return nil }
        for i in 0..<(lap.count - 1) {
            if let t = GateGeometry.forwardCrossingTime(gate: gate, fix1: lap[i], fix2: lap[i + 1]) {
                return t
            }
        }
        return nil
    }
}
```

- [ ] **4. Run — expect PASS (3 tests).**

```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SectorTimingEngineTests
```
Expected: `Test Suite 'SectorTimingEngineTests' passed` — 3 tests, 0 failures.

- [ ] **5. Write the failing `IdealLapCalculator` tests.** Append a second suite to `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/SectorTimingTests.swift` (after `SectorTimingEngineTests`).

```swift
@Suite struct IdealLapCalculatorTests {

    // Best-of-each-sector composite, tracking the source lap for every best sector.
    @Test func idealLapIsMinPerSectorSumWithSourceLaps() {
        let perLap: [(lap: Int, times: LapSectorTimes)] = [
            (1, LapSectorTimes(s1: 30, s2: 25, s3: 28)),
            (2, LapSectorTimes(s1: 29, s2: 26, s3: 27)),
            (3, LapSectorTimes(s1: 31, s2: 24, s3: 26))
        ]
        let ideal = IdealLapCalculator.compute(perLap)
        #expect(ideal == IdealLap(s1: 29, s2: 24, s3: 26, total: 79,
                                  s1Lap: 2, s2Lap: 3, s3Lap: 3))
    }

    // Missing (nil) sector times in some laps are skipped; a sector still filled elsewhere resolves.
    @Test func idealLapSkipsNilSectorsPerLap() {
        let perLap: [(lap: Int, times: LapSectorTimes)] = [
            (1, LapSectorTimes(s1: 30, s2: 25, s3: nil)),
            (2, LapSectorTimes(s1: nil, s2: 26, s3: 27))
        ]
        let ideal = IdealLapCalculator.compute(perLap)
        #expect(ideal == IdealLap(s1: 30, s2: 25, s3: 27, total: 82,
                                  s1Lap: 1, s2Lap: 1, s3Lap: 2))
    }

    // If any sector has no valid time across all laps, the ideal lap is undefined.
    @Test func idealLapIsNilWhenASectorIsNeverTimed() {
        let perLap: [(lap: Int, times: LapSectorTimes)] = [
            (1, LapSectorTimes(s1: 30, s2: nil, s3: 28)),
            (2, LapSectorTimes(s1: 29, s2: nil, s3: 27))
        ]
        #expect(IdealLapCalculator.compute(perLap) == nil)
    }

    // No laps at all → nil.
    @Test func idealLapIsNilForEmptyInput() {
        #expect(IdealLapCalculator.compute([]) == nil)
    }
}
```

- [ ] **6. Run — expect FAIL (build error).** `IdealLap`/`IdealLapCalculator` do not exist yet.

```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/IdealLapCalculatorTests
```
Expected: build failure — `cannot find 'IdealLapCalculator' in scope` (and `cannot find 'IdealLap' in scope`).

- [ ] **7. Minimal implementation — `IdealLap` + `IdealLapCalculator`.** Append to `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Analysis/SectorTiming.swift` (after `SectorTimingEngine`).

```swift
/// The within-session theoretical best: the fastest sector 1, 2, and 3 seen across the
/// analyzable laps, summed. Records which lap contributed each best sector (§5.5).
struct IdealLap: Equatable {
    var s1: Double
    var s2: Double
    var s3: Double
    var total: Double
    var s1Lap: Int
    var s2Lap: Int
    var s3Lap: Int
}

enum IdealLapCalculator {
    /// Best (minimum) available S1/S2/S3 independently across laps, summed. Returns `nil`
    /// if any sector has no valid (non-nil) time in any lap (or the input is empty).
    static func compute(_ perLap: [(lap: Int, times: LapSectorTimes)]) -> IdealLap? {
        func best(_ sector: (LapSectorTimes) -> Double?) -> (value: Double, lap: Int)? {
            var winner: (value: Double, lap: Int)?
            for entry in perLap {
                guard let v = sector(entry.times) else { continue }
                if winner == nil || v < winner!.value {
                    winner = (v, entry.lap)
                }
            }
            return winner
        }

        guard let b1 = best({ $0.s1 }),
              let b2 = best({ $0.s2 }),
              let b3 = best({ $0.s3 }) else { return nil }

        return IdealLap(s1: b1.value, s2: b2.value, s3: b3.value,
                        total: b1.value + b2.value + b3.value,
                        s1Lap: b1.lap, s2Lap: b2.lap, s3Lap: b3.lap)
    }
}
```

- [ ] **8. Run — expect PASS (7 tests, both suites).**

```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SectorTimingEngineTests -only-testing:lapCoachAiTests/IdealLapCalculatorTests
```
Expected: both suites pass — 7 tests, 0 failures. (Optionally re-run `-only-testing:lapCoachAiTests/LapTimingEngineTests` to confirm Task 1's extraction is still green — unchanged by this task.)

- [ ] **9. Commit.**

```
git add lapCoachAi/Analysis/SectorTiming.swift lapCoachAiTests/SectorTimingTests.swift
git commit -m "feat(analysis): add per-lap sector timing and ideal-lap calculator

SectorTimingEngine derives S1/S2/S3 from the first forward crossing of the
two interior sector gates (via GateGeometry.forwardCrossingTime, whose
directional check rejects a reverse/return pass); sectors depending on an
uncrossed gate are nil. IdealLapCalculator composes the within-session best
by taking the min available time per sector, tracking the source lap, and
returns nil when any sector is never timed.

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB"
```

---

### Task 5: PathSmoother — centripetal Catmull-Rom racing-line smoothing

Turn the coarse ~1 Hz GPS polyline into a smooth, cusp-free path that interpolates through every fix. Pure math over `CLLocationCoordinate2D` (planar lat/lon approximation — exact enough at track scale), centripetal Catmull-Rom (α = 0.5) with `k` subdivisions per segment and duplicated endpoints so the curve begins/ends exactly on the first/last control point. This is the smoother `LapGeometryBuilder` (Task 7) calls to produce `RenderedLap.smoothed`.

**Files:**
- Create: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Analysis/PathSmoother.swift`
- Test: `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/PathSmootherTests.swift`

(The `Analysis/` group does not exist yet; it is a file-system-synchronized Xcode group, so creating the folder + files auto-includes them — no `pbxproj` edits.)

**Interfaces:**
- **Consumes:** `CLLocationCoordinate2D` (CoreLocation). Nothing else — no SP1 domain symbols (`GPSSample`, `GateLine`) are needed; this is pure geometry over coordinates.
- **Produces** (exact signature Task 7 `LapGeometryBuilder.build` relies on):
  ```swift
  nonisolated enum PathSmoother {
      static func smooth(_ points: [CLLocationCoordinate2D], subdivisions k: Int = 4) -> [CLLocationCoordinate2D]
      // centripetal Catmull-Rom alpha = 0.5; passes through all input points; returns input for < 2 points
  }
  ```
  `nonisolated` matches SP2's pure-helper convention (cf. Task 1 `GateGeometry`) so it is callable from any isolation under `SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor`.

---

#### Steps

- [ ] **1. Write the failing test.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/PathSmootherTests.swift` with the full contents below. It mirrors the SP1 Swift-Testing style (`import Testing`, `@Suite`/`@Test`/`#expect`) and asserts the three properties from the spec (§5.6, §10): output contains every input in order, densifies by ~k, and a synthetic hairpin stays inside a bounded envelope of the control polygon (no overshoot/loop); plus the `< 2` points passthrough.

  ```swift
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
  ```

- [ ] **2. Run the test — expect FAIL (does not compile).** `PathSmoother` does not exist yet, so the test target fails to build.

  ```
  xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/PathSmootherTests
  ```

  Expected: a compile error such as `cannot find 'PathSmoother' in scope` and `** TEST FAILED **`. Do not proceed until you have seen it fail for this reason (the RED of red-green-refactor).

- [ ] **3. Create the minimal implementation.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Analysis/PathSmoother.swift` with the full contents below. It is a pure `nonisolated enum`; the smoothing uses the Barry–Goldman pyramidal (repeated-lerp) evaluation of centripetal Catmull-Rom, each `lerp` guarding a zero-length knot interval so duplicated endpoints and coincident fixes never divide by zero. The last sub-sample of each segment is emitted as the exact control point to avoid float drift (so Step 1's exact-equality check holds).

  ```swift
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
  ```

- [ ] **4. Run the test — expect PASS (GREEN).**

  ```
  xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/PathSmootherTests
  ```

  Expected: all three `PathSmootherTests` cases pass and `** TEST SUCCEEDED **`. If the hairpin envelope assertion fails, verify the sign of the centripetal exponent (`alpha = 0.5`, not `2.0`) and that `knotDelta` uses `squareRoot()` distance before `pow` — a uniform (alpha = 0) or chordal (alpha = 1) parameterization is what overshoots and would trip the 30% envelope.

- [ ] **5. Commit.**

  ```bash
  git add lapCoachAi/Analysis/PathSmoother.swift lapCoachAiTests/PathSmootherTests.swift
  git commit -m "feat(analysis): add PathSmoother centripetal Catmull-Rom line smoothing" \
    -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>" \
    -m "Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB"
  ```


---

### Task 6: SpeedColorRamp — pure speed→bucket quantizer + slow→fast color ramp

**Files:**
- Create: `lapCoachAi/Analysis/SpeedColorRamp.swift`
- Test: `lapCoachAiTests/SpeedColorRampTests.swift`

(The `lapCoachAi/Analysis/` group is a file-system-synchronized Xcode group — the new `.swift` file is auto-included in the app target and the new test file in `lapCoachAiTests`; no `pbxproj` edits.)

**Interfaces:**
- **Consumes:** nothing from SP1 or earlier tasks. Only `import SwiftUI` (for `Color`). Pure, non-isolated — safe to call from `LapGeometryBuilder` (Task 7) when building `ColorRun`s.
- **Produces** (exact signatures Task 7's `LapGeometryBuilder`/`ColorRun` and Task 11's `TrackMapView` rely on):
  ```swift
  enum SpeedColorRamp {
      static func bucket(speed: Double, vMax: Double, buckets: Int = 7) -> Int   // 0=slow..buckets-1=fast, clamped
      static func color(bucket: Int, buckets: Int = 7) -> Color                  // SwiftUI Color, slow->fast ramp
  }
  ```

**Design note (dataviz):** `bucket` quantizes speed so adjacent same-bucket fixes RLE-coalesce into one `MapPolyline` run (spec §5.6 / §4.1). `color` returns a **sequential cool→warm** ramp (blue→green→yellow→red via linear hue interpolation) per the dataviz skill's sequential-palette guidance. The exact ramp hues and on-imagery legibility (a casing under the line may be needed) are validated on-device in Task 11's manual checklist — this task pins the **quantization + clamp + determinism** logic, which is what downstream code depends on.

---

- [ ] **Step 1 — Write the failing tests.** Create `lapCoachAiTests/SpeedColorRampTests.swift` with the complete contents:

  ```swift
  // SpeedColorRampTests.swift
  // LapCoachAI - SP2 · Pure tests for the speed→bucket quantizer and slow→fast color ramp.
  // Pins: monotonic non-decreasing buckets, clamped at both ends, speed 0 → 0,
  // speed ≥ vMax → buckets-1, full bucket range respected, degenerate inputs → 0,
  // and a deterministic/clamped color ramp with distinct slow vs fast ends.

  import Testing
  import SwiftUI
  @testable import lapCoachAi

  @Suite struct SpeedColorRampTests {

      // MARK: - bucket quantization

      @Test func speedZeroIsSlowestBucket() {
          #expect(SpeedColorRamp.bucket(speed: 0, vMax: 70) == 0)
      }

      @Test func speedAtOrAboveVMaxIsFastestBucket() {
          #expect(SpeedColorRamp.bucket(speed: 70, vMax: 70) == 6)     // == vMax clamps up
          #expect(SpeedColorRamp.bucket(speed: 120, vMax: 70) == 6)    // > vMax clamps up
      }

      @Test func negativeSpeedClampsToSlowest() {
          #expect(SpeedColorRamp.bucket(speed: -5, vMax: 70) == 0)
      }

      @Test func bucketsAreMonotonicAndSpanTheFullRange() {
          // Sweep [0, vMax] at 0.5 m/s: index must be non-decreasing and stay in 0..<buckets.
          let vMax = 70.0
          let buckets = 7
          var previous = 0
          for step in 0...140 {
              let speed = Double(step) * 0.5
              let b = SpeedColorRamp.bucket(speed: speed, vMax: vMax, buckets: buckets)
              #expect(b >= previous)                 // monotonic non-decreasing
              #expect(b >= 0 && b < buckets)         // always in range
              previous = b
          }
          // The sweep actually reaches both ends.
          #expect(SpeedColorRamp.bucket(speed: 0, vMax: vMax, buckets: buckets) == 0)
          #expect(SpeedColorRamp.bucket(speed: vMax, vMax: vMax, buckets: buckets) == buckets - 1)
      }

      @Test func customBucketCountRespectsRange() {
          let buckets = 5
          for step in 0...100 {
              let b = SpeedColorRamp.bucket(speed: Double(step), vMax: 50, buckets: buckets)
              #expect(b >= 0 && b < buckets)
          }
          #expect(SpeedColorRamp.bucket(speed: 0, vMax: 50, buckets: buckets) == 0)
          #expect(SpeedColorRamp.bucket(speed: 50, vMax: 50, buckets: buckets) == 4)
      }

      @Test func degenerateInputsCollapseToBucketZero() {
          #expect(SpeedColorRamp.bucket(speed: 10, vMax: 0) == 0)     // vMax ≤ 0
          #expect(SpeedColorRamp.bucket(speed: 10, vMax: -1) == 0)
          #expect(SpeedColorRamp.bucket(speed: 10, vMax: 70, buckets: 1) == 0)  // buckets ≤ 1
      }

      // MARK: - color ramp

      @Test func colorIsDeterministicForABucket() {
          #expect(SpeedColorRamp.color(bucket: 3) == SpeedColorRamp.color(bucket: 3))
      }

      @Test func colorClampsOutOfRangeBucketsToEndpoints() {
          #expect(SpeedColorRamp.color(bucket: -4, buckets: 7) == SpeedColorRamp.color(bucket: 0, buckets: 7))
          #expect(SpeedColorRamp.color(bucket: 99, buckets: 7) == SpeedColorRamp.color(bucket: 6, buckets: 7))
      }

      @Test func slowAndFastEndsAreDistinctColors() {
          #expect(SpeedColorRamp.color(bucket: 0, buckets: 7) != SpeedColorRamp.color(bucket: 6, buckets: 7))
      }

      @Test func rampProducesOneColorPerBucketWithoutCrashing() {
          let buckets = 7
          let ramp = (0..<buckets).map { SpeedColorRamp.color(bucket: $0, buckets: buckets) }
          #expect(ramp.count == buckets)
      }
  }
  ```

- [ ] **Step 2 — Run the tests; expect FAIL (does not compile).** `SpeedColorRamp` does not exist yet, so the test target fails to build with `cannot find 'SpeedColorRamp' in scope`. Run:

  ```
  xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SpeedColorRampTests
  ```

  Confirm the failure is the missing-symbol build error (the expected red), not an unrelated error.

- [ ] **Step 3 — Minimal implementation.** Create `lapCoachAi/Analysis/SpeedColorRamp.swift` with the complete contents:

  ```swift
  // SpeedColorRamp.swift
  // LapCoachAI - SP2 · Pure speed→bucket quantizer and slow→fast color ramp for the
  // speed-colored racing line. Bucketing lets adjacent same-speed fixes RLE-coalesce into
  // one MapPolyline run (spec §5.6 / §4.1). Colors follow the dataviz sequential-palette
  // guidance (cool→warm, blue→red); the quantization/clamp math is what the tests pin.

  import SwiftUI

  /// Maps a GPS speed (m/s) onto one of `buckets` quantized levels and a SwiftUI `Color`
  /// on a slow→fast ramp. Pure and non-isolated: safe to call while building lap geometry.
  enum SpeedColorRamp {

      /// Quantize `speed` in `[0, vMax]` to an index `0..<buckets` (0 = slowest, `buckets-1` = fastest).
      /// Speeds `< 0` clamp to `0`; speeds `>= vMax` clamp to `buckets - 1`. Degenerate inputs
      /// (`buckets <= 1` or `vMax <= 0`) collapse to bucket `0`.
      static func bucket(speed: Double, vMax: Double, buckets: Int = 7) -> Int {
          guard buckets > 1, vMax > 0 else { return 0 }
          let clamped = min(max(speed, 0), vMax)         // speed ∈ [0, vMax]
          let fraction = clamped / vMax                  // ∈ [0, 1]
          let index = Int(fraction * Double(buckets))    // ∈ [0, buckets]  (== buckets only when fraction == 1)
          return min(max(index, 0), buckets - 1)
      }

      /// Slow→fast color for a quantized `bucket`: a sequential cool→warm ramp
      /// (blue → green → yellow → red) via linear hue interpolation. Out-of-range buckets
      /// clamp to the endpoints. Deterministic for a given `(bucket, buckets)`.
      static func color(bucket: Int, buckets: Int = 7) -> Color {
          guard buckets > 1 else {
              return Color(hue: 0, saturation: 0.85, brightness: 0.90)   // single bucket → warm end
          }
          let clamped = min(max(bucket, 0), buckets - 1)
          let fraction = Double(clamped) / Double(buckets - 1)           // 0 (slow) … 1 (fast)
          let hue = (1.0 - fraction) * 0.66                              // 0.66 blue → 0.0 red
          return Color(hue: hue, saturation: 0.85, brightness: 0.90)
      }
  }
  ```

- [ ] **Step 4 — Run the tests; expect PASS.** Run:

  ```
  xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SpeedColorRampTests
  ```

  Confirm all `SpeedColorRampTests` pass (10 tests green). This suite is pure — no simulator state, no fixtures.

- [ ] **Step 5 — Commit.**

  ```
  git add lapCoachAi/Analysis/SpeedColorRamp.swift lapCoachAiTests/SpeedColorRampTests.swift
  git commit -m "feat(analysis): add SpeedColorRamp speed→bucket quantizer + color ramp

  Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB"
  ```

---

### Task 7: Lap geometry — `RenderedLap` + `LapGeometryBuilder` (the telemetry↔view bridge)

Builds a `RenderedLap` from a lap's raw `[GPSSample]` slice: raw coordinates, a centripetal Catmull-Rom smoothed path, per-point speed buckets (from the nearest raw fix, `vMax` = lap max valid speed), RLE-coalesced same-bucket+same-sector `ColorRun`s, per-sector segmentation from the sector crossing times, a padded bounding `MKCoordinateRegion`, and an interpolating `sample(atSessionTime:)` replay sampler. Pure logic (run coalescing, region, sampler) is unit-tested directly; the reader-backed path is proved by an integration test that writes a synthetic `.lct` via `TelemetryWriter`, reads it back, derives sector gates via `SectorGating`, builds the `RenderedLap`, and asserts the runs tile the path, sectors split at ~⅓/⅔ distance, and `sample()` at a midpoint lands on the driven line. Spec §5.6.

**Files:**
- Create: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Analysis/LapGeometry.swift`
- Test: `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/LapGeometryTests.swift`
- Modify: none (file-system-synchronized Xcode group auto-includes the new files; no pbxproj edit).

**Interfaces:**

Consumes (existing SP1 + earlier SP2 tasks — exact symbols):
- SP1: `GPSSample { t, latitude, longitude, speed, … }`, `typealias SessionTime = Double`, `GateLine`, `@Model LapData { lapNumber, startT:Double?, endT:Double?, … }`, `TelemetryWriter(fileURL:header:)` / `appendGPS` / `flush`, `TelemetryReader(fileURL:)` / `allGPS()`, `TelemetryHeader`.
- Task 1: `GateGeometry.distanceMeters(latA:lonA:latB:lonB:) -> Double` (equirectangular, R=6_371_000).
- Task 3 (test only): `SectorGating.sectorGates(referenceLap:width:minDistanceMeters:) -> (s1:GateLine, s2:GateLine)?`.
- Task 4: `SectorTimingEngine.sectorTimes(lap:lapStart:lapEnd:s1:s2:) -> LapSectorTimes` and `struct LapSectorTimes { var s1:Double?; var s2:Double?; var s3:Double? }`.
- Task 5: `PathSmoother.smooth(_ points:[CLLocationCoordinate2D], subdivisions k:Int) -> [CLLocationCoordinate2D]`.
- Task 6: `SpeedColorRamp.bucket(speed:vMax:buckets:) -> Int`.

Produces (exact signatures later tasks rely on — copied from the frozen contract):
```swift
struct ColorRun: Equatable { var bucket:Int; var sector:Int; var coordinates:[CLLocationCoordinate2D] }
struct RenderedLap {
  var lapNumber:Int; var rawCoordinates:[CLLocationCoordinate2D]; var smoothed:[CLLocationCoordinate2D]
  var runs:[ColorRun]; var region:MKCoordinateRegion; var lapStart:SessionTime; var lapEnd:SessionTime
  func sample(atSessionTime t:SessionTime) -> (coordinate:CLLocationCoordinate2D, speed:Double, sector:Int)
}
enum LapGeometryBuilder {
  static func build(lap:LapData, gps:[GPSSample], sectorGates:(s1:GateLine, s2:GateLine)?, buckets:Int = 7, subdivisions:Int = 4) -> RenderedLap
}
```

---

#### Steps

- [ ] **1. Write the failing test.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/LapGeometryTests.swift` with the complete code below. Test A is a pure, in-memory build (no gates → whole line is sector 1) that pins the RLE / region / sampler contract; Test B writes a synthetic `.lct`, reads it back, derives sector gates, builds the `RenderedLap`, and asserts sector segmentation at ~⅓/⅔ and an on-path midpoint sample.

```swift
// LapGeometryTests.swift
// LapCoachAI (SP2) — RenderedLap / LapGeometryBuilder: RLE colour runs, per-sector
// segmentation, bounding region, and the interpolating replay sampler.

import Testing
import Foundation
import SwiftData
import CoreLocation
import MapKit
@testable import lapCoachAi

@Suite struct LapGeometryTests {

    // Metres → degrees at the equator (matches the SP1 synthetic-stream convention).
    private static let mPerDeg = 1.0 / 111_320.0

    // MARK: - (A) Pure: run coalescing, region, sampler (no telemetry file, no gates)

    @Test @MainActor func runsCoalesceCoverPathAndSampleInterpolates() {
        // Straight east line, 21 fixes, triangular speed 5→25→5 so several buckets appear.
        var gps: [GPSSample] = []
        let count = 21
        for i in 0..<count {
            let e = Double(i) * 20.0
            let speed = 5.0 + 20.0 * (1.0 - abs(Double(i) - 10.0) / 10.0)
            gps.append(GPSSample(t: Double(i),
                                 latitude: 0,
                                 longitude: e * Self.mPerDeg,
                                 altitude: 0,
                                 speed: speed, speedAccuracy: 1,
                                 course: 90, courseAccuracy: 1,
                                 horizontalAccuracy: 5, verticalAccuracy: 5))
        }
        let lap = LapData(lapNumber: 1, lapTime: 20, maxSpeed: 25, avgSpeed: 15,
                          startT: 0, endT: 20, isComplete: true, isOutLap: false)

        // No sector gates → whole line is sector 1; runs coalesce purely by speed bucket.
        let r = LapGeometryBuilder.build(lap: lap, gps: gps, sectorGates: nil)

        #expect(r.rawCoordinates.count == count)
        #expect(r.smoothed.count > count)                 // subdivisions inserted interior points
        #expect(!r.runs.isEmpty)
        #expect(r.runs.allSatisfy { $0.sector == 1 })     // default sector when no gates
        #expect(Set(r.runs.map { $0.bucket }).count >= 2) // colour RLE is doing work

        // Runs tile the smoothed path: head→tail, chained without gaps, no redundant splits.
        let first = try? #require(r.runs.first)
        let last = try? #require(r.runs.last)
        #expect(first?.coordinates.first?.longitude == r.smoothed.first?.longitude)
        #expect(last?.coordinates.last?.longitude == r.smoothed.last?.longitude)
        for i in 1..<r.runs.count {
            let a = r.runs[i - 1].coordinates.last!
            let b = r.runs[i].coordinates.first!
            #expect(a.latitude == b.latitude && a.longitude == b.longitude)   // shared bridge vertex
            #expect(r.runs[i - 1].bucket != r.runs[i].bucket)                 // sector uniform → bucket changed
        }

        // Region encloses every raw fix (with padding).
        for c in r.rawCoordinates {
            #expect(abs(c.latitude - r.region.center.latitude) <= r.region.span.latitudeDelta / 2 + 1e-9)
            #expect(abs(c.longitude - r.region.center.longitude) <= r.region.span.longitudeDelta / 2 + 1e-9)
        }

        // Sampler: endpoints pin to the raw ends; a midpoint interpolates on the line.
        let atStart = r.sample(atSessionTime: 0)
        #expect(abs(atStart.coordinate.longitude - gps.first!.longitude) < 1e-9)
        #expect(atStart.sector == 1)
        let atEnd = r.sample(atSessionTime: 20)
        #expect(abs(atEnd.coordinate.longitude - gps.last!.longitude) < 1e-9)
        let atMid = r.sample(atSessionTime: 10.5)
        #expect(atMid.coordinate.longitude > gps[10].longitude && atMid.coordinate.longitude < gps[11].longitude)
        #expect(abs(atMid.coordinate.latitude) < 1e-6)
        #expect(atMid.speed > 0)
    }

    // MARK: - (B) Integration: .lct round-trip → gates → RenderedLap → sector split at ⅓/⅔

    /// A single clean lap driving due north, 62 fixes at ~15 m / 1 Hz, triangular speed for
    /// colour variety. Total distance ≈ 915 m, so ⅓/⅔ splits fall between fixes (no coincident gate).
    private func northLineFixes() -> [GPSSample] {
        var out: [GPSSample] = []
        let count = 62
        for i in 0..<count {
            let n = Double(i) * 15.0
            let peak = 30.5
            let speed = 5.0 + 25.0 * (1.0 - abs(Double(i) - peak) / peak)   // 5 → ~29.6 → 5
            out.append(GPSSample(t: Double(i),
                                 latitude: n * Self.mPerDeg,
                                 longitude: 0,
                                 altitude: 0,
                                 speed: speed, speedAccuracy: 1,
                                 course: 0, courseAccuracy: 1,
                                 horizontalAccuracy: 5, verticalAccuracy: 5))
        }
        return out
    }

    @Test @MainActor func buildFromTelemetryFileSegmentsSectorsAtThirds() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LapGeomTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Write a synthetic .lct (flush, no finalize — the reader tolerates the open tail).
        let sessionId = UUID()
        let fileURL = dir.appendingPathComponent("\(sessionId.uuidString).lct")
        let header = TelemetryHeader(formatVersion: 1, sessionUUID: sessionId,
                                     anchorWallEpoch: 1_700_000_000, anchorUptime: 1_000)
        let writer = try TelemetryWriter(fileURL: fileURL, header: header)
        for f in northLineFixes() { await writer.appendGPS(f) }
        try await writer.flush()

        // Read it back; derive everything from the read-back samples so F32 quantisation cancels.
        let reader = try TelemetryReader(fileURL: fileURL)
        let gps = reader.allGPS()
        #expect(gps.count == 62)

        let firstFix = try #require(gps.first)
        let lastFix = try #require(gps.last)
        let lapStart = firstFix.t
        let lapEnd = lastFix.t
        let lap = LapData(lapNumber: 1, lapTime: lapEnd - lapStart, maxSpeed: 30, avgSpeed: 15,
                          startT: lapStart, endT: lapEnd, isComplete: true, isOutLap: false)

        let gates = try #require(SectorGating.sectorGates(referenceLap: gps))
        let rendered = LapGeometryBuilder.build(lap: lap, gps: gps, sectorGates: gates)

        // Raw coords 1:1 with the fixes.
        #expect(rendered.rawCoordinates.count == gps.count)

        // Runs cover the smoothed path end-to-end and chain without gaps.
        let firstRun = try #require(rendered.runs.first)
        let lastRun = try #require(rendered.runs.last)
        #expect(firstRun.coordinates.first!.latitude == rendered.smoothed.first!.latitude)
        #expect(lastRun.coordinates.last!.latitude == rendered.smoothed.last!.latitude)
        for i in 1..<rendered.runs.count {
            let prevEnd = rendered.runs[i - 1].coordinates.last!
            let curStart = rendered.runs[i].coordinates.first!
            #expect(prevEnd.latitude == curStart.latitude && prevEnd.longitude == curStart.longitude)
        }

        // All three sectors appear, and several speed buckets.
        #expect(Set(rendered.runs.map { $0.sector }) == [1, 2, 3])
        #expect(Set(rendered.runs.map { $0.bucket }).count >= 2)

        // Cumulative along-track distance over the read-back fixes.
        var cum = [0.0]
        for i in 1..<gps.count {
            let d = GateGeometry.distanceMeters(latA: gps[i - 1].latitude, lonA: gps[i - 1].longitude,
                                                latB: gps[i].latitude, lonB: gps[i].longitude)
            cum.append(cum[i - 1] + d)
        }
        let D = cum.last!

        // Sector transitions (by fix session-time) land near D/3 and 2D/3.
        func firstIndex(sector: Int) -> Int? {
            for i in gps.indices where rendered.sample(atSessionTime: gps[i].t).sector == sector { return i }
            return nil
        }
        let s2Start = try #require(firstIndex(sector: 2))
        let s3Start = try #require(firstIndex(sector: 3))
        #expect(abs(cum[s2Start] - D / 3) < D * 0.12)
        #expect(abs(cum[s3Start] - 2 * D / 3) < D * 0.12)

        // sample() at the lap midpoint is on the driven line and in the middle sector.
        let mid = rendered.sample(atSessionTime: (lapStart + lapEnd) / 2)
        #expect(mid.sector == 2)
        #expect(mid.speed > 0 && mid.speed <= 30)
        let nearest = gps.map {
            GateGeometry.distanceMeters(latA: mid.coordinate.latitude, lonA: mid.coordinate.longitude,
                                        latB: $0.latitude, lonB: $0.longitude)
        }.min()!
        #expect(nearest < 15)
    }
}
```

- [ ] **2. Run the test — expect FAIL (does not compile).** `LapGeometry.swift` does not exist yet, so `RenderedLap`, `ColorRun`, and `LapGeometryBuilder` are undefined and the test target fails to build. Confirm the failure references those symbols (Tasks 1–6 symbols must already resolve).
```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/LapGeometryTests
```

- [ ] **3. Minimal implementation.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Analysis/LapGeometry.swift` with the complete code below.

```swift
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
```

- [ ] **4. Run the test — expect PASS.** Both `LapGeometryTests` cases go green.
```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/LapGeometryTests
```

- [ ] **5. Commit.**
```
git add lapCoachAi/Analysis/LapGeometry.swift lapCoachAiTests/LapGeometryTests.swift
git commit -m "feat(analysis): add RenderedLap + LapGeometryBuilder (colour runs, sectors, sampler)" \
  -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>" \
  -m "Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB"
```

---

### Task 8: Persist & query auto-derived sector gates on TrackStore

Extend the `@MainActor` `TrackStore` with the SP2 sector-gate persistence layer: `sectorGates(for:)` reads the two persisted `kind == 1` gates (orderIndex 1 → s1, 2 → s2) back as a `(GateLine, GateLine)` tuple (or `nil` if either is absent), and `ensureSectorGates(trackId:from:)` runs `SectorGating` over a reference lap and, only when the geometry is non-degenerate and no sector gates already exist, inserts two `TrackGate(kind: 1, orderIndex: 1/2, needsCalibration: false)` rows on the `TrackModel` and saves. The methods live in the same file as the class so they can reach `TrackStore`'s `private let context` and `private func track(with:)`.

**Files:**
- Modify: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Services/TrackStore.swift` (append a same-file `extension TrackStore`)
- Test (create): `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/TrackStoreSectorGatesTests.swift`

**Interfaces:**

*Consumes (SP1 / earlier tasks — do not redefine):*
- `@MainActor final class TrackStore { init(context: ModelContext); func seedSampleTracksIfNeeded(); func allTracks() -> [TrackModel] }` plus its `private let context: ModelContext` and `private func track(with id: UUID) -> TrackModel?` (same-file access).
- `@Model final class TrackModel { id: UUID; gates: [TrackGate]; ... }` — cascade `gates` relationship.
- `@Model final class TrackGate { init(id:track:kind:orderIndex:aLat:aLon:bLat:bLon:expectedBearing:needsCalibration:); kind: Int (1 = sector); orderIndex: Int; aLat,aLon,bLat,bLon,expectedBearing: Double; needsCalibration: Bool }`.
- `struct GateLine { var aLat,aLon,bLat,bLon,expectedBearing: Double }`.
- `struct GPSSample { var t: SessionTime; latitude,longitude,altitude,speed,speedAccuracy,course,courseAccuracy,horizontalAccuracy,verticalAccuracy: Double }`.
- Task 3: `enum SectorGating { static func sectorGates(referenceLap: [GPSSample], width: Double = 20, minDistanceMeters: Double = 200) -> (s1: GateLine, s2: GateLine)? }`.

*Produces (exact signatures later tasks — Task 9 `SessionAnalysisViewModel` — rely on; copy from the frozen contract):*
```swift
extension TrackStore {
    func sectorGates(for trackId: UUID) -> (s1: GateLine, s2: GateLine)?
    func ensureSectorGates(trackId: UUID, from referenceLap: [GPSSample])   // persist two kind=1 TrackGate rows if absent and non-degenerate
}
```

---

- [ ] **1. Write the failing test.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/TrackStoreSectorGatesTests.swift` (the file-system-synchronized group auto-includes it — no pbxproj edit). It mirrors `TrackStoreTests`' in-memory `ModelContainer` + seeded-track pattern and the `LapTimingEngineTests` ENU synthetic-fix generator:

```swift
// TrackStoreSectorGatesTests.swift
// LapCoachAI — TrackStore SP2 extension: derive, persist, and query sector gates.

import Testing
import Foundation
import CoreLocation
import SwiftData
@testable import lapCoachAi

// MARK: - Synthetic reference-lap helpers (local ENU frame → lat/lon)

private let kRefOriginLat = 25.0500
private let kRefOriginLon = 55.2416
private let kRefEarthRadius = 6_371_000.0

/// East/north metres about the origin → (lat, lon), matching the crossing engine's projection radius.
private func refCoord(e: Double, n: Double) -> (lat: Double, lon: Double) {
    let lat = kRefOriginLat + (n / kRefEarthRadius) * 180 / .pi
    let lon = kRefOriginLon + (e / (kRefEarthRadius * cos(kRefOriginLat * .pi / 180))) * 180 / .pi
    return (lat, lon)
}

private func refFix(t: Double, e: Double, n: Double, speed: Double = 20) -> GPSSample {
    let c = refCoord(e: e, n: n)
    return GPSSample(t: t, latitude: c.lat, longitude: c.lon, altitude: 0,
                     speed: speed, speedAccuracy: 1, course: 0, courseAccuracy: 1,
                     horizontalAccuracy: 5, verticalAccuracy: 5)
}

/// A ~300 m straight northbound reference lap (11 fixes, 30 m spacing) — well above SectorGating's 200 m minimum.
private func straightReferenceLap() -> [GPSSample] {
    (0...10).map { i in refFix(t: Double(i), e: 0, n: Double(i) * 30) }
}

/// A near-stationary reference lap (~2 m of total travel) — below the minimum distance, so degenerate.
private func degenerateReferenceLap() -> [GPSSample] {
    (0...5).map { i in refFix(t: Double(i), e: 0, n: Double(i) * 0.4) }
}

@MainActor
@Suite("TrackStore sector gates", .serialized)   // @MainActor TrackStore over its own mainless ModelContext;
                                                 // serialize so the tests never share a context concurrently.
struct TrackStoreSectorGatesTests {

    /// A fresh in-memory store over the full app schema (a 2-model subset container traps in SwiftData here,
    /// per TrackStoreTests); a plain ModelContext, not mainContext, matches the working pattern.
    private func makeInMemoryStore() throws -> TrackStore {
        let schema = Schema([LapSession.self, LapData.self, TrackModel.self, TrackGate.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: config)
        return TrackStore(context: ModelContext(container))
    }

    @Test("ensureSectorGates persists two kind==1 gates and sectorGates(for:) round-trips them")
    func ensurePersistsAndRoundTrips() throws {
        let store = try makeInMemoryStore()
        store.seedSampleTracksIfNeeded()
        let track = try #require(store.allTracks().first)

        // Precondition: a seeded track carries only its start/finish (kind 0) gate — no sector gates yet.
        #expect(store.sectorGates(for: track.id) == nil)

        let reference = straightReferenceLap()
        store.ensureSectorGates(trackId: track.id, from: reference)

        // Exactly two sector rows, orderIndex 1 then 2, with the calibration flag cleared.
        let persisted = try #require(store.allTracks().first(where: { $0.id == track.id }))
        let sectorRows = persisted.gates.filter { $0.kind == 1 }.sorted { $0.orderIndex < $1.orderIndex }
        #expect(sectorRows.count == 2)
        #expect(sectorRows.map(\.orderIndex) == [1, 2])
        #expect(sectorRows.allSatisfy { $0.needsCalibration == false })

        // Round-trip: sectorGates(for:) returns the persisted lines, matching the pure SectorGating output.
        let expected = try #require(SectorGating.sectorGates(referenceLap: reference))
        let got = try #require(store.sectorGates(for: track.id))
        #expect(abs(got.s1.aLat - expected.s1.aLat) < 1e-9)
        #expect(abs(got.s1.aLon - expected.s1.aLon) < 1e-9)
        #expect(abs(got.s1.bLat - expected.s1.bLat) < 1e-9)
        #expect(abs(got.s1.bLon - expected.s1.bLon) < 1e-9)
        #expect(abs(got.s1.expectedBearing - expected.s1.expectedBearing) < 1e-9)
        #expect(abs(got.s2.aLat - expected.s2.aLat) < 1e-9)
        #expect(abs(got.s2.aLon - expected.s2.aLon) < 1e-9)
        #expect(abs(got.s2.bLat - expected.s2.bLat) < 1e-9)
        #expect(abs(got.s2.bLon - expected.s2.bLon) < 1e-9)
        #expect(abs(got.s2.expectedBearing - expected.s2.expectedBearing) < 1e-9)
    }

    @Test("ensureSectorGates is idempotent — a second call adds no further gates")
    func ensureIsIdempotent() throws {
        let store = try makeInMemoryStore()
        store.seedSampleTracksIfNeeded()
        let track = try #require(store.allTracks().first)
        let reference = straightReferenceLap()

        store.ensureSectorGates(trackId: track.id, from: reference)
        store.ensureSectorGates(trackId: track.id, from: reference)   // second call must be a no-op

        let persisted = try #require(store.allTracks().first(where: { $0.id == track.id }))
        #expect(persisted.gates.filter { $0.kind == 1 }.count == 2)
    }

    @Test("a degenerate reference lap persists no sector gates")
    func degenerateReferenceCreatesNoGates() throws {
        let store = try makeInMemoryStore()
        store.seedSampleTracksIfNeeded()
        let track = try #require(store.allTracks().first)

        store.ensureSectorGates(trackId: track.id, from: degenerateReferenceLap())

        let persisted = try #require(store.allTracks().first(where: { $0.id == track.id }))
        #expect(persisted.gates.filter { $0.kind == 1 }.isEmpty)
        #expect(store.sectorGates(for: track.id) == nil)
    }
}
```

- [ ] **2. Run the test — expect FAIL.** `store.sectorGates(for:)` and `store.ensureSectorGates(trackId:from:)` do not exist yet, so the test target fails to compile ("value of type 'TrackStore' has no member 'sectorGates'/'ensureSectorGates'"). (`SectorGating` already exists from Task 3.)

```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TrackStoreSectorGatesTests
```

- [ ] **3. Minimal implementation.** In `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Services/TrackStore.swift`, append this `extension` **after** the closing `}` of `final class TrackStore` (same file, so `context` and `track(with:)` remain reachable). No new imports are needed — `GPSSample`, `GateLine`, and `SectorGating` are all in-module:

```swift

// MARK: - Sector gates (SP2)

extension TrackStore {

    /// The two persisted sector-boundary lines for a track — `kind == 1` gates at `orderIndex` 1
    /// (sector-1 boundary → `s1`) and 2 (sector-2 boundary → `s2`). Returns `nil` unless both are present,
    /// so callers can fall back to ephemeral gates derived from the reference lap.
    func sectorGates(for trackId: UUID) -> (s1: GateLine, s2: GateLine)? {
        guard let track = track(with: trackId) else { return nil }
        let sectors = track.gates.filter { $0.kind == 1 }
        guard let a = sectors.first(where: { $0.orderIndex == 1 }),
              let b = sectors.first(where: { $0.orderIndex == 2 }) else { return nil }
        return (GateLine(aLat: a.aLat, aLon: a.aLon, bLat: a.bLat, bLon: a.bLon, expectedBearing: a.expectedBearing),
                GateLine(aLat: b.aLat, aLon: b.aLon, bLat: b.bLat, bLon: b.bLon, expectedBearing: b.expectedBearing))
    }

    /// Derives sector gates from `referenceLap` via `SectorGating` and persists them as two `kind == 1`
    /// `TrackGate` rows (orderIndex 1 and 2) on the track. No-op if the track is unknown, sector gates already
    /// exist (idempotent), or the reference geometry is degenerate (`SectorGating` returns `nil`). Persistence
    /// is a consistency optimization, never a prerequisite for the visualization.
    func ensureSectorGates(trackId: UUID, from referenceLap: [GPSSample]) {
        guard let track = track(with: trackId) else { return }
        guard !track.gates.contains(where: { $0.kind == 1 }) else { return }
        guard let gates = SectorGating.sectorGates(referenceLap: referenceLap) else { return }

        let s1 = TrackGate(kind: 1, orderIndex: 1,
                           aLat: gates.s1.aLat, aLon: gates.s1.aLon,
                           bLat: gates.s1.bLat, bLon: gates.s1.bLon,
                           expectedBearing: gates.s1.expectedBearing,
                           needsCalibration: false)
        let s2 = TrackGate(kind: 1, orderIndex: 2,
                           aLat: gates.s2.aLat, aLon: gates.s2.aLon,
                           bLat: gates.s2.bLat, bLon: gates.s2.bLon,
                           expectedBearing: gates.s2.expectedBearing,
                           needsCalibration: false)
        track.gates.append(s1)   // cascade relationship inserts each gate with the track
        track.gates.append(s2)
        do { try context.save() } catch { print("TrackStore: ensureSectorGates save failed - \(error)") }
    }
}
```

- [ ] **4. Run the test — expect PASS.** All three tests green: non-degenerate ref lap persists two orderIndex 1/2 gates that round-trip and match the pure `SectorGating` output; the second `ensureSectorGates` call is a no-op; a degenerate ref lap persists nothing and `sectorGates(for:)` stays `nil`.

```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TrackStoreSectorGatesTests
```

- [ ] **5. Commit.**

```bash
git add lapCoachAi/Services/TrackStore.swift lapCoachAiTests/TrackStoreSectorGatesTests.swift
git commit -m "feat(analysis): derive, persist & query sector gates on TrackStore" -m "$(cat <<'EOF'
Add TrackStore.sectorGates(for:) reading the two persisted kind==1 gates
(orderIndex 1/2) as an (s1, s2) GateLine tuple, and ensureSectorGates(trackId:from:)
which runs SectorGating over a reference lap and persists two non-calibrated
sector-boundary TrackGate rows when none exist and the geometry is non-degenerate.
Idempotent; degenerate laps persist nothing.

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB
EOF
)"
```

---

### Task 9: SessionAnalysisViewModel — orchestrate telemetry → reference lap → sector gates → sector table → ideal lap → rendered laps, with explicit empty states

This is the @MainActor orchestration layer for the Session Map screen. It has no view surface, so it is fully unit-testable: we drive `load()`/`select(lapNumber:)` over an in-memory `ModelContainer` + a synthetic `.lct` written via `TelemetryWriter` (exactly as `SessionRecoveryTests` do) and assert the state machine, the sector table, the ideal lap, and the comparison-disable rule. No build-gate / visual checklist step is needed — every published output is asserted.

**Files:**
- Create: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/ViewModels/SessionAnalysisViewModel.swift`
- Test: `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/SessionAnalysisViewModelTests.swift`

**Interfaces:**

Consumes (SP1 + earlier SP2 tasks — all already in the module by the time this task runs):
- SP1: `LapSession` (`.telemetryFileName`, `.trackId`, `.state`, `.lapData`), `LapData` (`.lapNumber`, `.lapTime`, `.startT`, `.endT`, `.isComplete`, `.isOutLap`, `.session`), `GPSSample`, `GateLine`, `SessionTime`, `TelemetryReader(fileURL:) throws` → `gpsSamples(in:) -> [GPSSample]`, `TelemetryWriter(fileURL:header:)`/`appendGPS`/`finalize` (test only), `TelemetryHeader` (test only), `SessionStore.telemetryDirectory()`, `TrackModel`/`TrackGate`/`ModelContainer`/`ModelConfiguration`/`Schema` (test setup).
- Task 2: `ReferenceLapSelector.select(laps:gpsByLap:minFixes:minDistanceMeters:) -> LapData?`
- Task 3: `SectorGating.sectorGates(referenceLap:width:minDistanceMeters:) -> (s1:GateLine, s2:GateLine)?`
- Task 4: `LapSectorTimes`, `SectorTimingEngine.sectorTimes(lap:lapStart:lapEnd:s1:s2:) -> LapSectorTimes`, `IdealLap`, `IdealLapCalculator.compute(_:) -> IdealLap?`
- Task 7: `RenderedLap`, `LapGeometryBuilder.build(lap:gps:sectorGates:buckets:subdivisions:) -> RenderedLap`
- Task 8: `TrackStore(context:)`, `TrackStore.sectorGates(for:) -> (s1:GateLine, s2:GateLine)?`, `TrackStore.ensureSectorGates(trackId:from:)`

Produces (later tasks — Task 10 `ReplayController`, Task 11 `SessionMapView`/`TrackMapView`, Task 12 chart — rely on these EXACT signatures):
```swift
@MainActor final class SessionAnalysisViewModel: ObservableObject {
  enum LoadState: Equatable { case loading, ready, noTelemetry, noAnalyzableLap, error(String) }
  @Published private(set) var state: LoadState
  @Published private(set) var laps: [LapData]                        // analyzable, sorted
  @Published var selectedLapNumber: Int?
  @Published private(set) var comparisonLapNumber: Int?              // session best; nil if selected==best or single lap
  @Published private(set) var renderedLap: RenderedLap?
  @Published private(set) var comparisonRendered: RenderedLap?
  @Published private(set) var sectorTable: [(lap: Int, times: LapSectorTimes)]
  @Published private(set) var idealLap: IdealLap?
  init(session: LapSession, container: ModelContainer, telemetryDirectory: URL = SessionStore.telemetryDirectory())
  func load()
  func select(lapNumber: Int)
}
```

---

- [ ] **9.1 — Write the failing test.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/SessionAnalysisViewModelTests.swift` with the complete code below. It mirrors `SessionRecoveryTests`: an in-memory `ModelContainer`, a synthetic multi-lap `.lct` (out-lap + three closed 400 m loops + a stop-mid-lap partial) written through `TelemetryWriter`, and a persisted `LapSession` carrying `startT`/`endT` per lap. It asserts (a) `noTelemetry` for a nil file and for a `"recording"` session, (b) `error` for a missing file, (c) the `ready` happy path with `laps == [1,2,3]`, `sectorTable.count == 3`, a non-nil `idealLap` and `renderedLap`, default selection = fastest (lap 2 = session best) with comparison disabled, and the comparison rule flipping on `select(...)`.

```swift
// SessionAnalysisViewModelTests.swift
// LapCoachAI — drives SessionAnalysisViewModel.load()/select() over an in-memory
// ModelContainer + a synthetic .lct written via TelemetryWriter (mirrors SessionRecoveryTests).

import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@MainActor
@Suite struct SessionAnalysisViewModelTests {

    // MARK: - Fixtures

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([LapSession.self, LapData.self, TrackModel.self, TrackGate.self])
        return try ModelContainer(for: schema,
                                  configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private struct Fixture {
        var fixes: [GPSSample]
        var laps: [(lapNumber: Int, startT: Double, endT: Double,
                    isOutLap: Bool, isComplete: Bool, lapTime: Double)]
    }

    /// An out-lap + three complete rectangular loops (each ~400 m, past the analyzable
    /// minimum) + a stop-mid-lap partial. lapTimes make lap 2 the fastest (session best),
    /// lap 3 second, lap 1 slowest. Built in a metres frame at (0,0) so cos(lat)=1.
    private func makeFixture() -> Fixture {
        let m = 1.0 / 111_320.0   // metres → degrees near the origin
        var fixes: [GPSSample] = []
        var t = 0.0

        func bearing(_ dN: Double, _ dE: Double) -> Double {
            let deg = atan2(dE, dN) * 180 / .pi
            return deg < 0 ? deg + 360 : deg
        }
        func drive(fromN: Double, fromE: Double, toN: Double, toE: Double, speed: Double) {
            let dN = toN - fromN, dE = toE - fromE
            let dist = (dN * dN + dE * dE).squareRoot()
            let steps = max(1, Int((dist / speed).rounded()))
            let course = bearing(dN, dE)
            let dt = dist / speed / Double(steps)
            for i in 1...steps {
                let f = Double(i) / Double(steps)
                t += dt
                fixes.append(GPSSample(t: t,
                                       latitude: (fromN + dN * f) * m,
                                       longitude: (fromE + dE * f) * m,
                                       altitude: 10,
                                       speed: speed, speedAccuracy: 1,
                                       course: course, courseAccuracy: 5,
                                       horizontalAccuracy: 5, verticalAccuracy: 5))
            }
        }
        // A closed 100 m × 100 m loop (perimeter 400 m) starting/ending at the origin.
        func loop(speed: Double) {
            drive(fromN: 0,   fromE: 0,   toN: 100, toE: 0,   speed: speed) // N
            drive(fromN: 100, fromE: 0,   toN: 100, toE: 100, speed: speed) // E
            drive(fromN: 100, fromE: 100, toN: 0,   toE: 100, speed: speed) // S
            drive(fromN: 0,   fromE: 100, toN: 0,   toE: 0,   speed: speed) // W
        }

        var laps: [(lapNumber: Int, startT: Double, endT: Double,
                    isOutLap: Bool, isComplete: Bool, lapTime: Double)] = []
        func lap(_ n: Int, isOutLap: Bool, isComplete: Bool, lapTime: Double, speed: Double) {
            let start = t
            if isComplete { loop(speed: speed) }
            else { drive(fromN: 0, fromE: 0, toN: 100, toE: 0, speed: speed) } // half a loop, never closed
            laps.append((n, start, t, isOutLap, isComplete, lapTime))
        }

        lap(0, isOutLap: true,  isComplete: true,  lapTime: 41, speed: 15) // out-lap (fastest time, still excluded)
        lap(1, isOutLap: false, isComplete: true,  lapTime: 45, speed: 15)
        lap(2, isOutLap: false, isComplete: true,  lapTime: 43, speed: 15) // fastest analyzable → session best
        lap(3, isOutLap: false, isComplete: true,  lapTime: 44, speed: 15)
        lap(4, isOutLap: false, isComplete: false, lapTime: 0,  speed: 15) // partial, ~100 m

        return Fixture(fixes: fixes, laps: laps)
    }

    /// Writes the fixture's fixes to a finalized .lct and returns (dir, fileName).
    private func writeTrace(_ fixture: Fixture, sessionId: UUID) async throws -> (dir: URL, fileName: String) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnalysisTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileName = "\(sessionId.uuidString).lct"
        let header = TelemetryHeader(formatVersion: 1, sessionUUID: sessionId,
                                     anchorWallEpoch: 1_700_000_000, anchorUptime: 1_000)
        let writer = try TelemetryWriter(fileURL: dir.appendingPathComponent(fileName), header: header)
        for f in fixture.fixes { await writer.appendGPS(f) }
        _ = try await writer.finalize()
        return (dir, fileName)
    }

    @discardableResult
    private func insertSession(into container: ModelContainer,
                              id: UUID,
                              fileName: String?,
                              state: String,
                              fixtureLaps: [(lapNumber: Int, startT: Double, endT: Double,
                                             isOutLap: Bool, isComplete: Bool, lapTime: Double)]) -> LapSession {
        let context = container.mainContext
        let session = LapSession(id: id, trackName: "Synthetic", date: Date(),
                                 totalLaps: 3, bestLapTime: 43,
                                 telemetryFileName: fileName, trackId: nil, state: state)
        context.insert(session)
        for l in fixtureLaps {
            let row = LapData(lapNumber: l.lapNumber, lapTime: l.lapTime,
                              maxSpeed: 16, avgSpeed: 15,
                              startT: l.startT, endT: l.endT,
                              isComplete: l.isComplete, isOutLap: l.isOutLap)
            context.insert(row)
            row.session = session   // sets the inverse; row joins session.lapData
        }
        try? context.save()
        return session
    }

    // MARK: - Empty states

    @Test func loadWithoutTraceIsNoTelemetry() throws {
        let container = try makeContainer()
        let session = insertSession(into: container, id: UUID(), fileName: nil,
                                    state: "complete", fixtureLaps: makeFixture().laps)
        let vm = SessionAnalysisViewModel(session: session, container: container,
                                          telemetryDirectory: FileManager.default.temporaryDirectory)
        vm.load()
        #expect(vm.state == .noTelemetry)
        #expect(vm.laps.isEmpty)
        #expect(vm.renderedLap == nil)
    }

    @Test func loadRecordingSessionIsNoTelemetry() async throws {
        let container = try makeContainer()
        let fixture = makeFixture()
        let id = UUID()
        let (dir, fileName) = try await writeTrace(fixture, sessionId: id)
        defer { try? FileManager.default.removeItem(at: dir) }
        // A real trace exists, but the session is still "recording" → excluded (spec §9).
        let session = insertSession(into: container, id: id, fileName: fileName,
                                    state: "recording", fixtureLaps: fixture.laps)
        let vm = SessionAnalysisViewModel(session: session, container: container, telemetryDirectory: dir)
        vm.load()
        #expect(vm.state == .noTelemetry)
    }

    @Test func loadMissingFileIsError() throws {
        let container = try makeContainer()
        let session = insertSession(into: container, id: UUID(), fileName: "does-not-exist.lct",
                                    state: "complete", fixtureLaps: makeFixture().laps)
        let vm = SessionAnalysisViewModel(session: session, container: container,
                                          telemetryDirectory: FileManager.default.temporaryDirectory)
        vm.load()
        #expect(vm.state == .error("Telemetry unavailable for this session"))
    }

    // MARK: - Happy path

    @Test func loadReadyBuildsSectorTableIdealAndComparison() async throws {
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
        // out-lap (0) + partial (4) excluded → laps 1,2,3 remain, sorted by lapNumber.
        #expect(vm.laps.map { $0.lapNumber } == [1, 2, 3])
        #expect(vm.sectorTable.map { $0.lap } == [1, 2, 3])
        #expect(vm.idealLap != nil)
        #expect(vm.renderedLap != nil)

        // Default selection = fastest analyzable (lap 2 = session best) → comparison disabled.
        #expect(vm.selectedLapNumber == 2)
        #expect(vm.comparisonLapNumber == nil)
        #expect(vm.comparisonRendered == nil)

        // Selecting a slower lap enables comparison against the session best (lap 2).
        vm.select(lapNumber: 3)
        #expect(vm.selectedLapNumber == 3)
        #expect(vm.comparisonLapNumber == 2)
        #expect(vm.comparisonRendered != nil)
        #expect(vm.renderedLap?.lapNumber == 3)

        // Selecting the best lap again disables comparison (best-vs-best would be all zeros).
        vm.select(lapNumber: 2)
        #expect(vm.selectedLapNumber == 2)
        #expect(vm.comparisonLapNumber == nil)
        #expect(vm.comparisonRendered == nil)

        // An out-of-range selection is ignored, not fatal.
        vm.select(lapNumber: 99)
        #expect(vm.selectedLapNumber == 2)
    }
}
```

- [ ] **9.2 — Run the test; expect it to FAIL to compile.** `SessionAnalysisViewModel` does not exist yet (all consumed Task 1–8 symbols already do). Run:
```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionAnalysisViewModelTests
```
Expect a build failure: `cannot find 'SessionAnalysisViewModel' in scope`.

- [ ] **9.3 — Write the minimal implementation.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAi/ViewModels/SessionAnalysisViewModel.swift` with the complete code below. `load()` is synchronous (the reader and every analysis unit are synchronous). It reuses `ReferenceLapSelector.select` as the single source of truth for "analyzable" (a lap is analyzable iff `select([lap], …)` is non-nil), so the criteria are never duplicated. Sector gates persist via `TrackStore` when the session has a `trackId`, else fall back to ephemeral `SectorGating`. `gpsByLap`, the resolved `sectorGates`, and the `bestLapNumber` are cached so `select(lapNumber:)` re-renders without re-reading the trace.

```swift
// SessionAnalysisViewModel.swift
// LapCoachAI — orchestrates a finalized session's telemetry into the Session Map screen's
// state: reference lap → sector gates → per-lap sector table → ideal lap → RenderedLap(s).
// Owns the explicit empty states (no trace / unreadable / no analyzable lap). Opens the
// TelemetryReader once; all downstream units are pure (spec §6.2, §9).

import Foundation
import SwiftData
import Combine

@MainActor
final class SessionAnalysisViewModel: ObservableObject {

    enum LoadState: Equatable {
        case loading
        case ready
        case noTelemetry
        case noAnalyzableLap
        case error(String)
    }

    // MARK: - Published surface (bound by SessionMapView / TrackMapView / ReplayController)

    @Published private(set) var state: LoadState = .loading
    @Published private(set) var laps: [LapData] = []
    @Published var selectedLapNumber: Int?
    @Published private(set) var comparisonLapNumber: Int?
    @Published private(set) var renderedLap: RenderedLap?
    @Published private(set) var comparisonRendered: RenderedLap?
    @Published private(set) var sectorTable: [(lap: Int, times: LapSectorTimes)] = []
    @Published private(set) var idealLap: IdealLap?

    // MARK: - Inputs

    private let session: LapSession
    private let container: ModelContainer
    private let telemetryDirectory: URL

    // MARK: - Resolved once by load(), reused by select()

    private var gpsByLap: [Int: [GPSSample]] = [:]
    private var sectorGates: (s1: GateLine, s2: GateLine)?
    private var bestLapNumber: Int?

    init(session: LapSession,
         container: ModelContainer,
         telemetryDirectory: URL = SessionStore.telemetryDirectory()) {
        self.session = session
        self.container = container
        self.telemetryDirectory = telemetryDirectory
    }

    // MARK: - Load

    func load() {
        state = .loading

        // 1. Legacy / in-progress sessions carry no analyzable trace (spec §9).
        guard let fileName = session.telemetryFileName, session.state != "recording" else {
            state = .noTelemetry
            return
        }

        // 2. Open the trace; a missing/torn file surfaces as an error state, never a crash.
        let fileURL = telemetryDirectory.appendingPathComponent(fileName)
        let reader: TelemetryReader
        do {
            reader = try TelemetryReader(fileURL: fileURL)
        } catch {
            state = .error("Telemetry unavailable for this session")
            return
        }

        // 3. Slice each bounded lap's GPS out of the trace.
        var gpsByLap: [Int: [GPSSample]] = [:]
        for lap in session.lapData {
            guard let s = lap.startT, let e = lap.endT, e >= s else { continue }
            gpsByLap[lap.lapNumber] = reader.gpsSamples(in: s...e)
        }
        self.gpsByLap = gpsByLap

        // 4. Fastest analyzable lap = reference; none → explicit empty state.
        guard let reference = ReferenceLapSelector.select(laps: session.lapData, gpsByLap: gpsByLap) else {
            state = .noAnalyzableLap
            return
        }
        bestLapNumber = reference.lapNumber

        // 5. The analyzable laps, sorted. Reuse the selector as the single definition of
        //    "analyzable": a lap qualifies iff select([lap], …) accepts it.
        let analyzable = session.lapData
            .filter { ReferenceLapSelector.select(laps: [$0], gpsByLap: gpsByLap) != nil }
            .sorted { $0.lapNumber < $1.lapNumber }
        laps = analyzable

        // 6. Sector gates from the reference lap: persist via TrackStore when the session
        //    has a track, else derive ephemeral gates for this view only (spec §5.3).
        let referenceGPS = gpsByLap[reference.lapNumber] ?? []
        if let trackId = session.trackId {
            let trackStore = TrackStore(context: container.mainContext)
            trackStore.ensureSectorGates(trackId: trackId, from: referenceGPS)
            sectorGates = trackStore.sectorGates(for: trackId)
        } else {
            sectorGates = SectorGating.sectorGates(referenceLap: referenceGPS)
        }

        // 7. Per-lap sector times + the theoretical ideal lap.
        sectorTable = analyzable.map { (lap: $0.lapNumber, times: sectorTimes(for: $0)) }
        idealLap = IdealLapCalculator.compute(sectorTable)

        // 8. Default selection = the reference (session best); render it (+ comparison).
        selectedLapNumber = reference.lapNumber
        rebuildRendered()
        state = .ready
    }

    // MARK: - Selection

    func select(lapNumber: Int) {
        guard laps.contains(where: { $0.lapNumber == lapNumber }) else { return }
        selectedLapNumber = lapNumber
        rebuildRendered()
    }

    // MARK: - Private

    private func sectorTimes(for lap: LapData) -> LapSectorTimes {
        guard let gates = sectorGates,
              let start = lap.startT, let end = lap.endT,
              let gps = gpsByLap[lap.lapNumber] else {
            return LapSectorTimes(s1: nil, s2: nil, s3: nil)
        }
        return SectorTimingEngine.sectorTimes(lap: gps, lapStart: start, lapEnd: end,
                                              s1: gates.s1, s2: gates.s2)
    }

    /// Recompute the comparison rule (spec §9) and rebuild the rendered lap(s).
    /// Comparison = the session best, unless the selected lap *is* the best or it is the
    /// only analyzable lap (best-vs-best is all zeros → disabled).
    private func rebuildRendered() {
        if let selected = selectedLapNumber, let best = bestLapNumber,
           laps.count > 1, selected != best {
            comparisonLapNumber = best
        } else {
            comparisonLapNumber = nil
        }
        renderedLap = selectedLapNumber.flatMap { buildRendered(lapNumber: $0) }
        comparisonRendered = comparisonLapNumber.flatMap { buildRendered(lapNumber: $0) }
    }

    private func buildRendered(lapNumber: Int) -> RenderedLap? {
        guard let lap = laps.first(where: { $0.lapNumber == lapNumber }),
              let gps = gpsByLap[lapNumber] else { return nil }
        return LapGeometryBuilder.build(lap: lap, gps: gps, sectorGates: sectorGates)
    }
}
```

- [ ] **9.4 — Run the test; expect it to PASS.** The new file is auto-included (file-system-synchronized group). Run:
```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionAnalysisViewModelTests
```
Expect all four tests green: the three empty-state transitions and the `ready` path (`laps == [1,2,3]`, `sectorTable.count == 3`, non-nil `idealLap`/`renderedLap`, default selection = lap 2 with comparison off, comparison flipping to lap 2 on `select(3)` and back off on `select(2)`).

- [ ] **9.5 — Commit.**
```
git add lapCoachAi/ViewModels/SessionAnalysisViewModel.swift lapCoachAiTests/SessionAnalysisViewModelTests.swift
git commit -m "feat(analysis): add SessionAnalysisViewModel orchestrating telemetry → sectors → rendered laps

Loads a finalized session's .lct, selects the reference lap, derives (and
persists when a track exists) sector gates, builds the per-lap sector table +
ideal lap, and renders the selected/comparison laps. Explicit empty states for
no-trace, in-progress, unreadable, and no-analyzable-lap sessions (spec §5–§9).

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB"
```

---

### Task 10: ReplayController — deterministic play head over a RenderedLap

Drives a play head over a lap's `[lapStart, lapEnd]` session-time window: `load`/`play`/`pause`/`seek(to:)`, a `1×`/`2×` `rate`, and a `current` sample. Production advances the head via a `CADisplayLink` at ~60 Hz, but the tick body is factored into an **internal `advance(by:)`** so all timing behavior is unit-tested deterministically with **no real timer** (per §6.4 / §10). MapKit tweening, the `MapProxy`-positioned replay dot, and the actual display link are wired up and visually verified in Task 11 — this task ships only the pure state machine.

**Files:**
- **Create:** `/Users/hassan/Developer/lapCoachAi/lapCoachAi/ViewModels/ReplayController.swift`
- **Test (create):** `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/ReplayControllerTests.swift`

**Interfaces:**

_Consumes:_
- `RenderedLap` (Task 7, `lapCoachAi/Analysis/LapGeometry.swift`): reads `var lapStart: SessionTime`, `var lapEnd: SessionTime`, and `func sample(atSessionTime t: SessionTime) -> (coordinate: CLLocationCoordinate2D, speed: Double, sector: Int)`.
- `LapGeometryBuilder.build(lap: LapData, gps: [GPSSample], sectorGates: (s1: GateLine, s2: GateLine)?, buckets: Int, subdivisions: Int) -> RenderedLap` (Task 7) — **test only**, to construct a real `RenderedLap`.
- SP1: `typealias SessionTime = Double`, `struct GPSSample`, `@Model final class LapData` (init `LapData(lapNumber:lapTime:maxSpeed:avgSpeed:id:startT:endT:isComplete:isOutLap:)`).
- `CLLocationCoordinate2D` (CoreLocation).

_Produces (exact — later tasks/contract rely on these):_
```swift
@MainActor final class ReplayController: ObservableObject {
  @Published private(set) var t: SessionTime
  @Published private(set) var isPlaying: Bool
  @Published var rate: Double                 // 1 or 2
  func load(_ lap: RenderedLap)               // resets t = lap.lapStart, pauses
  func play(); func pause(); func seek(to: SessionTime)
  var current: (coordinate: CLLocationCoordinate2D, speed: Double, sector: Int)?  // lap.sample(atSessionTime: t)
  // internal, timer-free tick for tests + the display link:
  func advance(by dt: Double)                 // t += dt*rate, clamped to [lapStart,lapEnd]; pauses at lapEnd
}
```

---

#### TDD steps

- [ ] **1. Write the failing test.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/ReplayControllerTests.swift`. Builds a real `RenderedLap` from a straight 10 s northbound lap (10 m/s, `lapStart = 0`, `lapEnd = 10`) via `LapGeometryBuilder.build`, then exercises load/reset, play/pause, `advance(by:)` scaling+clamp+auto-pause, `seek` clamp, and `current == lap.sample(...)`.

```swift
// ReplayControllerTests.swift
// LapCoachAI - deterministic play-head advance/clamp/seek/sample tests (no real timer).

import Testing
import Foundation
import CoreLocation
@testable import lapCoachAi

@MainActor
@Suite struct ReplayControllerTests {

    /// A straight 10 s northbound lap (10 m/s) → RenderedLap with lapStart 0, lapEnd 10.
    private func makeRenderedLap() -> RenderedLap {
        let originLat = 25.05
        let earthR = 6_371_000.0
        var gps: [GPSSample] = []
        for i in 0...10 {
            let t = Double(i)
            let n = 10.0 * t                                   // 10 m/s due north
            let lat = originLat + (n / earthR) * 180 / .pi
            gps.append(GPSSample(t: t,
                                 latitude: lat, longitude: 55.2416,
                                 altitude: 0, speed: 10, speedAccuracy: 1,
                                 course: 0, courseAccuracy: 1,
                                 horizontalAccuracy: 5, verticalAccuracy: 5))
        }
        let lap = LapData(lapNumber: 1, lapTime: 10, maxSpeed: 10, avgSpeed: 10,
                          id: UUID(), startT: 0, endT: 10,
                          isComplete: true, isOutLap: false)
        return LapGeometryBuilder.build(lap: lap, gps: gps,
                                        sectorGates: nil, buckets: 7, subdivisions: 4)
    }

    @Test func loadResetsToLapStartAndPauses() {
        let c = ReplayController()
        c.load(makeRenderedLap())
        #expect(c.t == 0)
        #expect(c.isPlaying == false)
        #expect(c.current != nil)
    }

    @Test func currentIsNilBeforeAnyLapIsLoaded() {
        let c = ReplayController()
        #expect(c.current == nil)
    }

    @Test func playThenPauseTogglesIsPlaying() {
        let c = ReplayController()
        c.load(makeRenderedLap())
        c.play()
        #expect(c.isPlaying == true)
        c.pause()
        #expect(c.isPlaying == false)
    }

    @Test func advanceMovesByRateThenClampsAndPausesAtEnd() {
        let c = ReplayController()
        c.load(makeRenderedLap())
        c.play()
        c.advance(by: 3)                       // 1× → +3 s
        #expect(abs(c.t - 3) < 1e-9)
        #expect(c.isPlaying == true)
        c.advance(by: 5)                       // → +5 s
        #expect(abs(c.t - 8) < 1e-9)
        c.advance(by: 5)                       // overshoot → pin to lapEnd, pause
        #expect(abs(c.t - 10) < 1e-9)
        #expect(c.isPlaying == false)
    }

    @Test func advanceScalesDeltaByRate() {
        let c = ReplayController()
        c.load(makeRenderedLap())
        c.rate = 2
        c.play()
        c.advance(by: 3)                       // 3 s wall × 2× = 6 s of lap time
        #expect(abs(c.t - 6) < 1e-9)
        #expect(c.isPlaying == true)
    }

    @Test func seekClampsToLapBounds() {
        let c = ReplayController()
        c.load(makeRenderedLap())
        c.seek(to: -5)
        #expect(c.t == 0)                      // clamps to lapStart
        c.seek(to: 999)
        #expect(c.t == 10)                     // clamps to lapEnd
        c.seek(to: 4)
        #expect(abs(c.t - 4) < 1e-9)
    }

    @Test func currentMatchesLapSampleAtCurrentTime() throws {
        let lap = makeRenderedLap()
        let c = ReplayController()
        c.load(lap)
        c.seek(to: 5)
        let cur = try #require(c.current)
        let s = lap.sample(atSessionTime: 5)
        #expect(cur.coordinate.latitude == s.coordinate.latitude)
        #expect(cur.coordinate.longitude == s.coordinate.longitude)
        #expect(cur.speed == s.speed)
        #expect(cur.sector == s.sector)
    }
}
```

- [ ] **2. Run — expect FAIL.** `ReplayController` does not exist yet, so the suite fails to compile (`cannot find 'ReplayController' in scope`).

```bash
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/ReplayControllerTests
```

- [ ] **3. Minimal implementation.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAi/ViewModels/ReplayController.swift`.

```swift
// ReplayController.swift
// LapCoachAI - @MainActor play head over a RenderedLap's [lapStart, lapEnd] session-time.
// Production advances the head from a CADisplayLink; the tick body is factored into the
// timer-free advance(by:) so all timing behavior is deterministically unit-tested.

import Foundation
import Combine
import QuartzCore
import CoreLocation

@MainActor
final class ReplayController: ObservableObject {

    @Published private(set) var t: SessionTime = 0
    @Published private(set) var isPlaying: Bool = false
    @Published var rate: Double = 1                 // 1× or 2×

    private var lap: RenderedLap?
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?

    // MARK: - Lifecycle

    /// Load a lap: pause, then reset the head to lapStart. Playback does not auto-resume (§6.4).
    func load(_ lap: RenderedLap) {
        pause()
        self.lap = lap
        t = lap.lapStart
    }

    // MARK: - Transport

    func play() {
        guard lap != nil, !isPlaying else { return }
        isPlaying = true
        startDisplayLink()
    }

    func pause() {
        isPlaying = false
        stopDisplayLink()
    }

    /// Scrub: clamp the requested time into [lapStart, lapEnd].
    func seek(to time: SessionTime) {
        guard let lap else { return }
        t = min(max(time, lap.lapStart), lap.lapEnd)
    }

    /// The interpolated head sample; nil until a lap is loaded.
    var current: (coordinate: CLLocationCoordinate2D, speed: Double, sector: Int)? {
        lap?.sample(atSessionTime: t)
    }

    // MARK: - Testable tick

    /// Advance the head by `dt` wall-seconds × `rate`, clamped to the lap bounds.
    /// At (or past) lapEnd the head pins to lapEnd and playback pauses.
    /// The display link calls this each frame; tests call it directly (no real timer).
    func advance(by dt: Double) {
        guard let lap else { return }
        let next = t + dt * rate
        if next >= lap.lapEnd {
            t = lap.lapEnd
            pause()
        } else {
            t = max(next, lap.lapStart)
        }
    }

    // MARK: - Display link (production only; unit tests drive advance(by:) directly)

    private func startDisplayLink() {
        stopDisplayLink()
        lastTimestamp = nil
        let link = CADisplayLink(target: self, selector: #selector(handleTick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = nil
    }

    @objc private func handleTick(_ link: CADisplayLink) {
        let now = link.timestamp
        defer { lastTimestamp = now }
        guard let last = lastTimestamp else { return }   // first frame seeds the clock
        advance(by: now - last)
    }
}
```

- [ ] **4. Run — expect PASS.** All seven tests green.

```bash
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/ReplayControllerTests
```

- [ ] **5. Commit.**

```bash
git add lapCoachAi/ViewModels/ReplayController.swift lapCoachAiTests/ReplayControllerTests.swift
git commit -m "feat(analysis): add ReplayController play head over RenderedLap

Timer-free advance(by:) advances t by dt*rate, clamps to [lapStart,lapEnd],
and auto-pauses at lapEnd; load resets to lapStart, seek clamps, current
returns lap.sample(atSessionTime:t). CADisplayLink drives advance in
production; deterministic unit tests drive it directly.

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB"
```


---

### Task 11: Session Map screen — `SessionMapView` + `TrackMapView`

The visualization surface. `SessionMapView(session:)` owns a `@StateObject SessionAnalysisViewModel` (Task 9) and a `@StateObject ReplayController` (Task 10), renders one branch per `LoadState` (loading spinner; `noTelemetry` / `noAnalyzableLap` / `error` empty states via `ContentUnavailableView`; `ready` → the analysis screen). `TrackMapView` draws the satellite base, the speed-colored RLE racing line, a subdued dashed comparison line, sector-gate markers, and the replay dot as a `MapProxy`-positioned SwiftUI `Circle` (outside `MapContent`, per spec §6.3). Because the map can't be unit-asserted, the gate is a `xcodebuild build` step plus a manual visual checklist; the one pure helper (`ReplayReadout`, the speed/sector readout formatter) is unit-tested with Swift Testing.

**Files:**
- Create: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Views/SessionMapView.swift`
- Test: `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/ReplayReadoutTests.swift`

**Interfaces:**

Consumes (SP1 + earlier SP2 tasks):
- `LapSession`, `LapData` (SP1 `@Model`s); `Double.formattedTime()` (`Utilities/Extensions.swift`); `ModelContext.container` / `ModelContainer` (SwiftData); `CLLocationCoordinate2D`, `MKCoordinateRegion` (MapKit/CoreLocation).
- Task 6 — `SpeedColorRamp.color(bucket:Int, buckets:Int = 7) -> Color`.
- Task 7 — `struct RenderedLap { var lapNumber:Int; var smoothed:[CLLocationCoordinate2D]; var runs:[ColorRun]; var region:MKCoordinateRegion; var lapStart:SessionTime; var lapEnd:SessionTime; ... }` and `struct ColorRun { var bucket:Int; var sector:Int; var coordinates:[CLLocationCoordinate2D] }`.
- Task 9 — `@MainActor final class SessionAnalysisViewModel: ObservableObject` with `enum LoadState: Equatable { case loading, ready, noTelemetry, noAnalyzableLap, error(String) }`; published `state`, `laps`, `selectedLapNumber`, `comparisonLapNumber`, `renderedLap`, `comparisonRendered`; `init(session:LapSession, container:ModelContainer, telemetryDirectory:URL = SessionStore.telemetryDirectory())`; `func load()`; `func select(lapNumber:Int)`.
- Task 10 — `@MainActor final class ReplayController: ObservableObject` with published `t`, `isPlaying`, `rate`; `func load(_ lap:RenderedLap)`; `func play()`; `func pause()`; `func seek(to:SessionTime)`; `var current:(coordinate:CLLocationCoordinate2D, speed:Double, sector:Int)?`.

Produces (exact signatures later tasks rely on):
```swift
// Task 13 pushes this via NavigationLink; init signature is frozen.
struct SessionMapView: View { init(session: LapSession) }

// Internal screen composition (not referenced by later tasks, but grounded here).
struct TrackMapView: View {
    init(rendered: RenderedLap,
         comparison: RenderedLap?,
         replayPoint: (coordinate: CLLocationCoordinate2D, speed: Double, sector: Int)?,
         buckets: Int)
}

// Pure, non-isolated readout formatter (unit-tested).
enum ReplayReadout {
    static func speedText(metersPerSecond speed: Double) -> String   // km/h whole number; "— km/h" if speed<0
    static func sectorText(_ sector: Int) -> String                  // 0-based → "S1"…"S3", clamped
}
```

---

#### TDD steps

- [ ] **1. Write the failing test for the pure readout helper.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/ReplayReadoutTests.swift`:

```swift
// ReplayReadoutTests.swift
// LapCoachAI (SP2) — pure readout-formatting helper for the Session Map replay HUD.

import Testing
@testable import lapCoachAi

@Suite struct ReplayReadoutTests {

    @Test func speedTextConvertsMetersPerSecondToWholeKmh() {
        #expect(ReplayReadout.speedText(metersPerSecond: 10) == "36 km/h")     // 10 * 3.6 = 36.0
        #expect(ReplayReadout.speedText(metersPerSecond: 0) == "0 km/h")
        #expect(ReplayReadout.speedText(metersPerSecond: 27.78) == "100 km/h") // 27.78 * 3.6 = 100.008 → 100
    }

    @Test func speedTextRendersInvalidNegativeSpeedAsDash() {
        #expect(ReplayReadout.speedText(metersPerSecond: -1) == "— km/h")
    }

    @Test func sectorTextIsOneBasedAndClamped() {
        #expect(ReplayReadout.sectorText(0) == "S1")
        #expect(ReplayReadout.sectorText(1) == "S2")
        #expect(ReplayReadout.sectorText(2) == "S3")
        #expect(ReplayReadout.sectorText(7) == "S3")   // clamps above range
        #expect(ReplayReadout.sectorText(-4) == "S1")  // clamps below range
    }
}
```

- [ ] **2. Run the test — expect FAIL** (compile error: `ReplayReadout` is undefined):

```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/ReplayReadoutTests
```

- [ ] **3. Minimal impl — create the file with only the pure helper.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Views/SessionMapView.swift` containing just the imports and `ReplayReadout` (the views are added in step 5, anchored on the trailing marker):

```swift
// SessionMapView.swift
// LapCoachAI (SP2) — Session Map analysis screen: satellite base, speed-colored
// racing line, sector-gate markers, a subdued lap-vs-lap overlay, and an animated
// replay play head. All geometry comes from stored .lct via the analysis view model.

import SwiftUI
import MapKit
import CoreLocation
import SwiftData

// MARK: - Pure readout helper (unit-tested)

/// Formats the live replay readout (speed + current sector). Pure and non-isolated
/// so it is trivially unit-testable; the view layer only strings these together.
enum ReplayReadout {
    /// A live speed in m/s as a whole-number km/h readout, e.g. 10 → "36 km/h".
    /// A negative (invalid) speed renders as "— km/h".
    static func speedText(metersPerSecond speed: Double) -> String {
        guard speed >= 0 else { return "— km/h" }
        return "\(Int((speed * 3.6).rounded())) km/h"
    }

    /// Maps a 0-based sector index to a 1-based display label, clamped to S1…S3.
    static func sectorText(_ sector: Int) -> String {
        let clamped = min(max(sector, 0), 2)
        return "S\(clamped + 1)"
    }
}

// SESSION-MAP-VIEWS-ANCHOR
```

- [ ] **4. Run the test — expect PASS:**

```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/ReplayReadoutTests
```

- [ ] **5. Build the screen — add `SessionMapView` + `TrackMapView`.** Edit `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Views/SessionMapView.swift`, replacing the anchor line `// SESSION-MAP-VIEWS-ANCHOR` with the full view code:

```swift
// MARK: - Screen entry point

/// Pushed from `SessionDetailView` (Task 13) when the session is finalized and has a
/// trace. Owns the analysis view model + replay controller and renders one branch per
/// `LoadState`. The frozen init is `init(session:)`; the ModelContainer the view model
/// needs is sourced from the environment and forwarded to a private content view.
struct SessionMapView: View {
    private let session: LapSession
    @Environment(\.modelContext) private var modelContext

    init(session: LapSession) {
        self.session = session
    }

    var body: some View {
        SessionMapContentView(session: session, container: modelContext.container)
    }
}

/// Owns the `@StateObject`s. Split out so `SessionMapView.init` can stay `init(session:)`
/// while still constructing the view model with a container from the environment.
private struct SessionMapContentView: View {
    @StateObject private var viewModel: SessionAnalysisViewModel
    @StateObject private var replay = ReplayController()

    init(session: LapSession, container: ModelContainer) {
        _viewModel = StateObject(
            wrappedValue: SessionAnalysisViewModel(session: session, container: container)
        )
    }

    var body: some View {
        content
            .navigationTitle("Session Map")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { viewModel.load() }
            // Load the replay head once analysis is ready…
            .onChange(of: viewModel.state) { _, newState in
                if newState == .ready, let lap = viewModel.renderedLap {
                    replay.load(lap)
                }
            }
            // …and re-load (which pauses + resets t to the new lapStart) on lap switch.
            .onChange(of: viewModel.selectedLapNumber) { _, _ in
                if let lap = viewModel.renderedLap { replay.load(lap) }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .loading:
            ProgressView("Analyzing…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .noTelemetry:
            ContentUnavailableView(
                "Telemetry Unavailable",
                systemImage: "externaldrive.badge.xmark",
                description: Text("Telemetry unavailable for this session.")
            )

        case .noAnalyzableLap:
            ContentUnavailableView(
                "Not Enough Lap Data",
                systemImage: "flag.slash",
                description: Text("Not enough lap data to analyze.")
            )

        case .error(let message):
            ContentUnavailableView(
                "Analysis Failed",
                systemImage: "exclamationmark.triangle",
                description: Text(message)
            )

        case .ready:
            if let rendered = viewModel.renderedLap {
                readyContent(rendered)
            } else {
                // Ready with no geometry shouldn't occur, but degrade rather than crash.
                ContentUnavailableView(
                    "Not Enough Lap Data",
                    systemImage: "flag.slash",
                    description: Text("Not enough lap data to analyze.")
                )
            }
        }
    }

    // MARK: Ready screen

    private func readyContent(_ rendered: RenderedLap) -> some View {
        VStack(spacing: 12) {
            lapPicker

            TrackMapView(
                rendered: rendered,
                comparison: viewModel.comparisonRendered,
                replayPoint: replay.current,
                buckets: 7
            )
            .frame(minHeight: 320)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            readout

            transportControls(rendered)
        }
        .padding()
    }

    private var lapPicker: some View {
        // Selection routes through `select(lapNumber:)` so the VM rebuilds the
        // RenderedLap + comparison; a plain binding to selectedLapNumber would not.
        Picker("Lap", selection: Binding(
            get: { viewModel.selectedLapNumber ?? viewModel.laps.first?.lapNumber ?? 0 },
            set: { viewModel.select(lapNumber: $0) }
        )) {
            ForEach(viewModel.laps, id: \.lapNumber) { lap in
                Text("Lap \(lap.lapNumber)").tag(lap.lapNumber)
            }
        }
        .pickerStyle(.menu)
    }

    private var readout: some View {
        let point = replay.current
        return HStack(spacing: 32) {
            VStack(spacing: 2) {
                Text("SPEED").font(.caption2).foregroundStyle(.secondary)
                Text(ReplayReadout.speedText(metersPerSecond: point?.speed ?? -1))
                    .font(.title3.monospacedDigit().bold())
            }
            VStack(spacing: 2) {
                Text("SECTOR").font(.caption2).foregroundStyle(.secondary)
                Text(point.map { ReplayReadout.sectorText($0.sector) } ?? "—")
                    .font(.title3.monospacedDigit().bold())
            }
            if let compLap = viewModel.comparisonLapNumber {
                VStack(spacing: 2) {
                    Text("VS LAP").font(.caption2).foregroundStyle(.secondary)
                    Text("\(compLap)")
                        .font(.title3.monospacedDigit().bold())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func transportControls(_ rendered: RenderedLap) -> some View {
        // Defensive: an analyzable lap always has lapStart < lapEnd, but keep the
        // Slider range non-empty regardless.
        let upper = max(rendered.lapEnd, rendered.lapStart + 0.001)
        return VStack(spacing: 8) {
            Slider(
                value: Binding(get: { replay.t }, set: { replay.seek(to: $0) }),
                in: rendered.lapStart...upper
            )
            HStack(spacing: 20) {
                Button {
                    replay.isPlaying ? replay.pause() : replay.play()
                } label: {
                    Image(systemName: replay.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.largeTitle)
                }

                Button {
                    replay.rate = (replay.rate == 1 ? 2 : 1)   // 1× / 2× only
                } label: {
                    Text(replay.rate == 1 ? "1×" : "2×")
                        .font(.headline.monospaced())
                        .frame(width: 44, height: 32)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                }

                Spacer()

                Text(replay.t.formattedTime())
                    .font(.body.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Map

/// The satellite base map with the speed-colored racing line, sector markers, an
/// optional subdued comparison line, and a `MapProxy`-positioned replay dot.
///
/// Per spec §6.3 the replay dot is a SwiftUI `Circle` in an `.overlay` — NOT in the
/// `MapContent` builder — so per-frame head updates never re-diff the polylines
/// (the dominant, benchmark-invisible cost).
struct TrackMapView: View {
    let rendered: RenderedLap
    let comparison: RenderedLap?
    let replayPoint: (coordinate: CLLocationCoordinate2D, speed: Double, sector: Int)?
    let buckets: Int

    @State private var position: MapCameraPosition

    init(
        rendered: RenderedLap,
        comparison: RenderedLap?,
        replayPoint: (coordinate: CLLocationCoordinate2D, speed: Double, sector: Int)?,
        buckets: Int
    ) {
        self.rendered = rendered
        self.comparison = comparison
        self.replayPoint = replayPoint
        self.buckets = buckets
        _position = State(initialValue: .region(rendered.region))
    }

    /// Sector-boundary markers derived from the rendered runs' sector transitions:
    /// the first coordinate overall is S/F; the first run entering sector 1/2 marks the
    /// S1/S2 split line. (The VM does not publish gate lines, so markers are placed from
    /// the runs' `sector` field — fully grounded in the frozen contract.)
    private var sectorMarkers: [SectorMarker] {
        var markers: [SectorMarker] = []
        if let sf = rendered.runs.first?.coordinates.first {
            markers.append(SectorMarker(label: "S/F", coordinate: sf))
        }
        for sector in [1, 2] {
            if let run = rendered.runs.first(where: { $0.sector == sector }),
               let coord = run.coordinates.first {
                markers.append(SectorMarker(label: "S\(sector)", coordinate: coord))
            }
        }
        return markers
    }

    var body: some View {
        MapReader { proxy in
            Map(position: $position) {
                // Wide dark casing beneath the colored line for contrast on imagery.
                MapPolyline(coordinates: rendered.smoothed)
                    .stroke(.black.opacity(0.55), lineWidth: 8)

                // Subdued dashed comparison line (session best), visually subordinate.
                if let comparison {
                    MapPolyline(coordinates: comparison.smoothed)
                        .stroke(
                            .white.opacity(0.7),
                            style: StrokeStyle(lineWidth: 2, dash: [6, 5])
                        )
                }

                // Speed-colored RLE runs (tens of multi-vertex polylines, not hundreds).
                ForEach(Array(rendered.runs.enumerated()), id: \.offset) { _, run in
                    MapPolyline(coordinates: run.coordinates)
                        .stroke(
                            SpeedColorRamp.color(bucket: run.bucket, buckets: buckets),
                            lineWidth: 5
                        )
                }

                // Static sector-gate markers.
                ForEach(sectorMarkers) { marker in
                    Annotation(marker.label, coordinate: marker.coordinate) {
                        ZStack {
                            Circle().fill(.black).frame(width: 12, height: 12)
                            Circle().strokeBorder(.white, lineWidth: 2).frame(width: 12, height: 12)
                        }
                    }
                }
            }
            .mapStyle(.imagery)
            .overlay {
                // Replay dot — outside MapContent, repositioned each frame via MapProxy.
                if let replayPoint,
                   let pt = proxy.convert(replayPoint.coordinate, to: .local) {
                    Circle()
                        .fill(.white)
                        .frame(width: 16, height: 16)
                        .overlay(Circle().stroke(.black, lineWidth: 2))
                        .position(pt)
                        .allowsHitTesting(false)
                }
            }
            // Re-frame the camera when a different lap is rendered.
            .onChange(of: rendered.lapNumber) { _, _ in
                position = .region(rendered.region)
            }
        }
    }
}

private struct SectorMarker: Identifiable {
    let label: String
    let coordinate: CLLocationCoordinate2D
    var id: String { label }
}
```

- [ ] **6. Re-run the pure-helper test to confirm nothing regressed — expect PASS:**

```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/ReplayReadoutTests
```

- [ ] **7. BUILD GATE — the map is view code with no unit assertions; compile the whole app:**

```
xcodebuild build -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'
```

Expect **BUILD SUCCEEDED** (only unused-import / benign warnings allowed).

- [ ] **8. Manual visual checklist** (run on device/simulator via the entry point wired in Task 13; verify each item):
  - [ ] Satellite (`.imagery`) base renders; camera is framed to the selected lap's `region`.
  - [ ] The racing line is visibly speed-colored (slow→fast ramp) and legible over the tiles thanks to the dark casing beneath it.
  - [ ] `S/F`, `S1`, `S2` markers sit at roughly the lap start, ⅓, and ⅔ points.
  - [ ] With a lap other than the session best selected, the comparison lap appears as **one** subdued dashed line; selecting the session best removes the comparison (`comparisonLapNumber == nil`, "VS LAP" hidden).
  - [ ] The lap picker switches laps: camera reframes, the replay head resets to the new `lapStart`, and playback is paused (does not auto-resume).
  - [ ] Pressing play animates the dot smoothly around the line; the SPEED (km/h) and SECTOR (S1/S2/S3) readouts update live and stay in sync with the dot.
  - [ ] The slider scrubs the head; the dot follows immediately; the 1×/2× button changes playback speed.
  - [ ] **Benchmark during ACTIVE replay** (not a static frame): no polyline stutter — confirms the dot overlay is not forcing `MapContent` re-diffs (spec §6.3, §10, §11).
  - [ ] Legacy / in-progress / trace-less / no-analyzable / degenerate sessions land on the correct `ContentUnavailableView` (or spinner), never crash.

- [ ] **9. Commit:**

```
git add lapCoachAi/Views/SessionMapView.swift lapCoachAiTests/ReplayReadoutTests.swift
git commit -m "feat(viz): add SessionMapView + TrackMapView session-map screen

SessionMapView(session:) owns SessionAnalysisViewModel + ReplayController and
renders per LoadState (spinner / ContentUnavailableView empty states / analysis
screen). TrackMapView draws the imagery base, speed-colored RLE MapPolyline runs,
a subdued dashed comparison line, sector-gate Annotations, and the replay dot as a
MapProxy-positioned SwiftUI Circle overlaid outside MapContent. Pure readout
formatter (ReplayReadout) is unit-tested; the map is gated by a build + manual
visual checklist.

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB"
```


---

### Task 12: SpeedTraceChart — speed-vs-distance chart with a replay-synced marker

Build a Swift Charts view of speed (km/h) versus cumulative along-track distance for the selected `RenderedLap`, with a dashed `RuleMark` that tracks the `ReplayController` play head. The chart itself is a BUILD + visual step, but its data comes from a **pure series builder** (`SpeedTraceSeries`) that is fully unit-tested: it samples the `RenderedLap` at a fixed cadence, accumulates distance via `GateGeometry.distanceMeters`, and converts m/s → km/h.

**Files:**
- Create: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Views/SpeedTraceChart.swift`
- Test: `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/SpeedTraceChartTests.swift`

**Interfaces:**

Consumes (all already in the module by Task 12):
- SP1: `GPSSample`, `SessionTime`, `LapData` (init `LapData(lapNumber:lapTime:maxSpeed:avgSpeed:id:startT:endT:isComplete:isOutLap:)`).
- Task 1: `GateGeometry.distanceMeters(latA:lonA:latB:lonB:) -> Double` (equirectangular, R = 6_371_000).
- Task 7: `RenderedLap` (`lapStart`, `lapEnd`, `sample(atSessionTime:) -> (coordinate:CLLocationCoordinate2D, speed:Double, sector:Int)`) and `LapGeometryBuilder.build(lap:gps:sectorGates:buckets:subdivisions:) -> RenderedLap`.
- Task 10: `ReplayController` (`@Published private(set) var t:SessionTime`) — observed by the view to move the marker.

Produces (used by Task 11's screen / no later task depends on these signatures, but the view row wires them in):
```swift
struct SpeedTracePoint: Equatable { var distance:Double; var speedKmh:Double; var t:SessionTime }
enum SpeedTraceSeries {
    static func build(_ lap: RenderedLap, sampleInterval: SessionTime = 0.5) -> [SpeedTracePoint]
    static func markerDistance(_ points: [SpeedTracePoint], at t: SessionTime) -> Double?   // clamped; nil if empty
}
struct SpeedTraceChart: View { init(lap: RenderedLap, replay: ReplayController) }
```

---

- [ ] **Step 1 — Write the failing test for the pure series builder.**
  Create `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/SpeedTraceChartTests.swift`. Mirrors the SP1 synthetic-stream style (equator frame, `cos(lat)=1`) and builds the `RenderedLap` through `LapGeometryBuilder` exactly as `SessionRecoveryTests` build state from raw fixes.

```swift
// SpeedTraceChartTests.swift
// LapCoachAI - SP2: speed-trace series-builder correctness on a synthetic lap.

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct SpeedTraceChartTests {

    /// 11 fixes at 1 Hz, due north at a constant 10 m/s over 100 m (t = 0...10).
    /// Equator frame (cos(lat) = 1) so 1/111320 deg == 1 m.
    private func straightNorthLap() -> [GPSSample] {
        let m = 1.0 / 111_320.0
        var gps: [GPSSample] = []
        for i in 0...10 {
            let north = Double(i) * 10.0
            gps.append(GPSSample(t: Double(i),
                                 latitude: north * m, longitude: 0,
                                 altitude: 0,
                                 speed: 10, speedAccuracy: 1,
                                 course: 0, courseAccuracy: 1,
                                 horizontalAccuracy: 5, verticalAccuracy: 5))
        }
        return gps
    }

    private func renderedStraightLap() -> RenderedLap {
        let gps = straightNorthLap()
        let lap = LapData(lapNumber: 1, lapTime: 10,
                          maxSpeed: 10, avgSpeed: 10,
                          id: UUID(), startT: 0, endT: 10,
                          isComplete: true, isOutLap: false)
        return LapGeometryBuilder.build(lap: lap, gps: gps, sectorGates: nil)
    }

    @Test func seriesIsMonotonicDistanceAndKmhSpeed() {
        let series = SpeedTraceSeries.build(renderedStraightLap())

        #expect(series.count > 2)
        #expect(series.first?.distance == 0)
        #expect(series.first?.t == 0)
        #expect(abs((series.last?.t ?? .nan) - 10) < 1e-9)

        // Distance never decreases along the trace.
        for i in 1..<series.count {
            #expect(series[i].distance >= series[i - 1].distance - 1e-6)
        }

        // ~100 m total (straight, constant speed; centripetal smoothing passes through the fixes).
        let total = series.last?.distance ?? 0
        #expect(total > 95 && total < 105)

        // Constant 10 m/s -> 36 km/h at every sample.
        for p in series {
            #expect(abs(p.speedKmh - 36) < 2)
        }
    }

    @Test func markerDistanceInterpolatesAndClamps() {
        let series = SpeedTraceSeries.build(renderedStraightLap())
        let total = series.last?.distance ?? 0

        // Midpoint in time -> about half the distance.
        let mid = SpeedTraceSeries.markerDistance(series, at: 5)
        #expect(mid != nil)
        if let mid { #expect(abs(mid - total / 2) < 8) }

        // Clamped below the start and above the end of the trace.
        #expect(SpeedTraceSeries.markerDistance(series, at: -1) == series.first?.distance)
        #expect(SpeedTraceSeries.markerDistance(series, at: 999) == series.last?.distance)

        // Empty series -> nil.
        #expect(SpeedTraceSeries.markerDistance([], at: 5) == nil)
    }
}
```

- [ ] **Step 2 — Run the test; expect it to FAIL to compile** (`SpeedTraceSeries`/`SpeedTracePoint` do not exist yet).

```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SpeedTraceChartTests
```

Expected: build failure — `cannot find 'SpeedTraceSeries' in scope` / `cannot find type 'SpeedTracePoint' in scope`.

- [ ] **Step 3 — Add the minimal pure implementation** (`SpeedTracePoint` + `SpeedTraceSeries`).
  Create `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Views/SpeedTraceChart.swift` with the imports and the pure builder only (the `import SwiftUI`/`import Charts` are included now so Step 5 is a pure append; unused-import produces no error). This file lives in the file-system-synchronized `Views` group, so it is auto-included in the target.

```swift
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
}
```

- [ ] **Step 4 — Run the test; expect it to PASS.**

```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SpeedTraceChartTests
```

Expected: `SpeedTraceChartTests` — 2 tests pass (`seriesIsMonotonicDistanceAndKmhSpeed`, `markerDistanceInterpolatesAndClamps`).

- [ ] **Step 5 — Add the `SpeedTraceChart` SwiftUI view** (append to `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Views/SpeedTraceChart.swift`, after the `SpeedTraceSeries` enum).
  The series is built once in `init` (not in `body`) so 60 fps `replay.t` updates only move the `RuleMark`, mirroring §6.3/§6.4's rule that the play head must never re-diff the heavy content. Concrete color follows the dataviz palette; a single-series line uses one accent stroke.

```swift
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
        Chart {
            ForEach(series, id: \.t) { point in
                LineMark(
                    x: .value("Distance", point.distance),
                    y: .value("Speed", point.speedKmh)
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(Color.accentColor)
            }
            if let markerX {
                RuleMark(x: .value("Now", markerX))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .foregroundStyle(.secondary)
            }
        }
        .chartXAxisLabel("Distance (m)")
        .chartYAxisLabel("Speed (km/h)")
        .chartYScale(domain: .automatic(includesZero: true))
        .frame(height: 180)
        .accessibilityLabel("Speed trace, km/h versus distance")
    }
}
```

- [ ] **Step 6 — BUILD gate: compile the whole module** (the chart view cannot be unit-asserted, so the gate is a clean build proving `SpeedTraceChart` type-checks against `RenderedLap`, `ReplayController`, and Swift Charts).

```
xcodebuild build -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'
```

Expected: `BUILD SUCCEEDED`. Then re-run the suite to confirm nothing regressed:

```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SpeedTraceChartTests
```

- [ ] **Step 7 — Manual visual checklist** (verify on the iPhone 17 simulator once `SpeedTraceChart` is embedded under the map in Task 11's screen, driving a `RenderedLap` from a real recorded session):
  - Line renders speed rising/falling along distance; X axis in metres, Y axis in km/h, Y includes 0.
  - The dashed vertical marker sits at distance 0 when paused at `lapStart` and at the far right at `lapEnd`.
  - Pressing play sweeps the marker left→right smoothly and in lock-step with the map replay dot; scrubbing the slider jumps the marker to the matching distance.
  - At 2× rate the marker moves ~twice as fast; the line itself does not flicker/rebuild during playback (per §10, benchmark during **active replay**, not just static display).
  - Switching to a different lap rebuilds the line to the new shape and snaps the marker back to distance 0 (no auto-resume).
  - Line contrast is legible; if the accent stroke washes out, revisit the dataviz palette (a casing/second stroke is the escape hatch, consistent with the map line).

- [ ] **Step 8 — Commit.**

```
git add lapCoachAi/Views/SpeedTraceChart.swift lapCoachAiTests/SpeedTraceChartTests.swift
git commit -m "feat(analysis): add SpeedTraceChart speed-vs-distance view + tested series builder

Pure SpeedTraceSeries samples a RenderedLap at a fixed cadence, accumulates
distance via GateGeometry.distanceMeters, and converts m/s->km/h; SpeedTraceChart
draws it in Swift Charts with a RuleMark synced to ReplayController.t (series built
once in init so play-head updates only move the marker).

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB"
```

---

### Task 13: Wire the Session Map entry point into SessionDetailView (terminal task)

The final wiring task. Add a prominent `NavigationLink` from `SessionDetailView` (in `HomeView.swift`) into `SessionMapView(session:)`, shown **only** when the session is finalized and has a trace: `session.telemetryFileName != nil && session.state != "recording"` (§6.1, §9). The `NavigationLink` itself can't be unit-asserted, so the gate condition is extracted into a pure, testable computed property `LapSession.canShowSessionMap`; the view change is guarded by a `build` step; end-to-end behavior is confirmed by a full-suite test run plus an explicit device/visual checklist.

**Files:**
- Modify: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Views/HomeView.swift` (add `LapSession.canShowSessionMap` extension + the `NavigationLink` in `SessionDetailView`)
- Test: `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/SessionMapEntryTests.swift` (new; auto-included via file-system-synchronized group)

**Interfaces:**

Consumes:
- `SessionMapView(session:)` — `struct SessionMapView: View { let session: LapSession; init(session: LapSession) }` (Task 11).
- `LapSession` (SP1 `@Model`): reads `var telemetryFileName: String?` and `var state: String` (state ∈ {"recording","complete","recovered"}); constructed in the test via its SP1 init `LapSession(trackName:date:totalLaps:bestLapTime:telemetryFileName:state:)`.
- `Color.racingBlue` — existing asset color already used in `HomeView.swift`.

Produces (this is the terminal task; only the pure gate seam is a stable symbol):
```swift
extension LapSession {
    var canShowSessionMap: Bool   // telemetryFileName != nil && state != "recording"
}
```

#### TDD steps

- [ ] **1. Write the failing test.** Create `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/SessionMapEntryTests.swift` with the complete contents below. It references `canShowSessionMap`, which does not exist yet, so the suite will fail to compile.

```swift
// SessionMapEntryTests.swift
// LapCoachAI - SP2 Task 13: entry-point gate for the Session Map screen.
// Pure test of the finalized-and-has-trace condition (§6.1, §9) that decides
// whether SessionDetailView shows the "Session Map" NavigationLink.

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct SessionMapEntryTests {

    /// A LapSession can be built standalone (no ModelContext) for a pure read of
    /// stored properties — no persistence involved.
    private func makeSession(telemetryFileName: String?, state: String) -> LapSession {
        LapSession(
            trackName: "Test Track",
            date: Date(),
            totalLaps: 3,
            bestLapTime: 42.0,
            telemetryFileName: telemetryFileName,
            state: state
        )
    }

    @Test func finalizedSessionWithTraceShowsMap() {
        let s = makeSession(telemetryFileName: "session.lct", state: "complete")
        #expect(s.canShowSessionMap == true)
    }

    @Test func recoveredSessionWithTraceShowsMap() {
        // A crash-recovered session is finalized (state != "recording") and has a
        // trace, so the map is still analyzable.
        let s = makeSession(telemetryFileName: "session.lct", state: "recovered")
        #expect(s.canShowSessionMap == true)
    }

    @Test func recordingSessionHidesMap() {
        // In-progress session over a partial trace is excluded (§6.1).
        let s = makeSession(telemetryFileName: "session.lct", state: "recording")
        #expect(s.canShowSessionMap == false)
    }

    @Test func legacySessionWithoutTraceHidesMap() {
        // Legacy session: no .lct → nothing to analyze (§9).
        let s = makeSession(telemetryFileName: nil, state: "complete")
        #expect(s.canShowSessionMap == false)
    }

    @Test func recordingWithoutTraceHidesMap() {
        let s = makeSession(telemetryFileName: nil, state: "recording")
        #expect(s.canShowSessionMap == false)
    }
}
```

- [ ] **2. Run the test — expect FAIL (compile error: `canShowSessionMap` unresolved).**

```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionMapEntryTests
```

- [ ] **3. Minimal impl — add the pure gate property.** In `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Views/HomeView.swift`, add this extension immediately above `// MARK: - Session Detail View` (just before `struct SessionDetailView`):

```swift
// MARK: - Session Map Entry Gate
extension LapSession {
    /// True when the session is **finalized and has a telemetry trace**, i.e. the
    /// Session Map / analysis screen can be opened for it (spec §6.1, §9):
    /// `telemetryFileName != nil && state != "recording"`. An in-progress or
    /// recovering session over a partial trace is excluded.
    var canShowSessionMap: Bool {
        telemetryFileName != nil && state != "recording"
    }
}
```

- [ ] **4. Run the test — expect PASS (5/5).**

```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionMapEntryTests
```

- [ ] **5. Wire the NavigationLink into `SessionDetailView` (view code — no unit assertion; guarded by the build step next).** In `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Views/HomeView.swift`, replace the entire existing `struct SessionDetailView { ... }` with the version below. The only change is the new leading `if session.canShowSessionMap { Section { NavigationLink(...) } }`; every other section is byte-for-byte the original.

```swift
// MARK: - Session Detail View
struct SessionDetailView: View {
    let session: LapSession

    var body: some View {
        List {
            // Prominent entry point to the SP2 Session Map — only for finalized
            // sessions that have a telemetry trace (spec §6.1).
            if session.canShowSessionMap {
                Section {
                    NavigationLink(destination: SessionMapView(session: session)) {
                        Label("Session Map", systemImage: "map")
                            .font(.headline)
                            .foregroundStyle(Color.racingBlue)
                    }
                }
            }

            Section("Session Info") {
                LabeledContent("Track", value: session.trackName)
                LabeledContent("Date", value: session.date.formattedString())
                LabeledContent("Total Laps", value: "\(session.totalLaps)")
                LabeledContent("Total Time", value: session.formattedTotalTime)
                LabeledContent("Avg Speed", value: session.averageSpeed.formattedSpeedKmh())
            }

            Section("Performance") {
                LabeledContent("Best Lap", value: session.formattedBestLapTime)
                if !session.lapData.isEmpty {
                    let avgLapTime = session.totalTime / Double(session.totalLaps)
                    LabeledContent("Avg Lap Time", value: avgLapTime.formattedTime())
                }
            }

            if !session.lapData.isEmpty {
                Section("Laps") {
                    ForEach(session.lapData.sorted(by: { $0.lapNumber < $1.lapNumber })) { lap in
                        HStack {
                            Text("Lap \(lap.lapNumber)")
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(lap.formattedLapTime)
                                    .foregroundStyle(lap.lapTime == session.bestLapTime ? Color.fastLap : .primary)
                                Text("\(lap.avgSpeed.formattedSpeedKmh())")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Session Details")
        .navigationBarTitleDisplayMode(.inline)
    }
}
```

- [ ] **6. Build the app target — expect SUCCESS.** Confirms `SessionMapView(session:)` (Task 11) resolves and the modified view compiles.

```
xcodebuild build -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'
```

- [ ] **7. Run the FULL test suite — expect ALL GREEN** (SP1 suites + every SP2 suite through Task 13). This is the terminal integration gate for the whole sub-project.

```
xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests
```

- [ ] **8. Device / visual checklist (manual — the map, replay, and charts cannot be unit-asserted; §10–§12).** Run on a physical device with a real SP1-recorded session and confirm each item:
  - [ ] Open a **finalized** session (`state == "complete"` or `"recovered"`, has a `.lct`) → `SessionDetailView` shows the **"Session Map"** row at the top; tapping it pushes `SessionMapView`.
  - [ ] The map shows the driven racing line on real satellite tiles, **speed color-run-length-encoded** (slow→fast ramp), split into **three shaded sectors** with a gate marker (S/F, S1, S2) at each split.
  - [ ] The **per-lap sector-time table** (S1/S2/S3 + total) and the **ideal-lap** row are shown; best-sector highlight/diff reads correctly against a known trace.
  - [ ] Selecting a **second lap** overlays it as one subdued/dashed line; selecting the **session best** disables the comparison overlay.
  - [ ] Pressing **play** animates the replay dot around the lap with a live **speed + current-sector** readout; the **speed-trace chart** marker stays synced; scrubbing seeks; **1×/2×** works; switching laps pauses and resets the head cleanly.
  - [ ] **Benchmark during active replay** (not just static display) — the line does not stutter while the play head runs (§10, §11).
  - [ ] Open a **recording / legacy (no `.lct`)** session → the "Session Map" row is **hidden**; the lap list still renders.
  - [ ] Open a **degenerate / no-analyzable-lap** session → the map screen shows the correct empty state, never crashes (§9).

- [ ] **9. Commit.**

```
git add lapCoachAi/Views/HomeView.swift lapCoachAiTests/SessionMapEntryTests.swift
git commit -m "feat(analysis): wire Session Map entry point into SessionDetailView

Add LapSession.canShowSessionMap gate (finalized + has trace) and a
prominent 'Session Map' NavigationLink into SessionMapView, shown only
for finalized sessions with a telemetry trace (spec §6.1, §9). Terminal
SP2 wiring task: full suite green.

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB"
```

---

