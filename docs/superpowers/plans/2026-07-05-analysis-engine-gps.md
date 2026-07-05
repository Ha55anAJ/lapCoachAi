# Analysis Engine — GPS Layer (SP3a) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn a session's stored ~1 Hz GPS trace into corner-and-comparison analysis — corner detection (entry/apex/exit, side, radius, min-speed), the continuous VBOX-style lap-vs-lap time delta with authoritative per-sector splits, and your-own-best per corner — all correct and unit-testable from GPS alone (no IMU).

**Architecture:** A chain of pure analysis units — `AlongTrack` (shared arc-length station + centerline projection), `CornerDetector` (curvature-from-course → corners), `LapDeltaCalculator` (speed-based Δt(s) + measured per-sector delta + per-corner decomposition), `CornerOwnBest` (best-of per corner across laps) — feeds the existing `@MainActor SessionAnalysisViewModel` (extended, not replaced, so it keeps its single `TelemetryReader` open and its already-private `gpsByLap`/`sectorGates`/`bestLapNumber`). Two SwiftUI additions render it: a corner-by-corner breakdown table and a delta strip synced to the SP2 replay head. Everything consumes the completed SP1+SP2 frozen interfaces; the only change to existing code is a behavior-identical distance-loop extraction in Task 1.

**Tech Stack:** Swift 5 (iOS 26), SwiftUI + Swift Charts + MapKit, SwiftData, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-07-05-analysis-engine-gps-design.md`.

## Global Constraints

- iOS 26 deployment target; Swift 5 language mode; `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`. Top-level types default to MainActor isolation. **Do not mark the new analysis units `nonisolated`** — they call `GateGeometry` (default-MainActor), and a `nonisolated` func calling a default-MainActor func is a hard compile error. Match `SectorGating` (no isolation keyword); all callers are MainActor. (`PathSmoother` is the lone `nonisolated enum` because it touches only `CLLocationCoordinate2D` math; do not copy that keyword onto units that call `GateGeometry`.)
- File-system-synchronized Xcode groups: new `.swift` files under `lapCoachAi/` and `lapCoachAiTests/` are auto-included in their targets — **no `project.pbxproj` edits**.
- Swift Testing only (`import Testing`; `@Test` / `@Suite` / `#expect` / `#require`) — **not** XCTest.
- Test command: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/<SuiteName>`. Whole-app build gate: `xcodebuild build -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'`. SourceKit/index errors ("No such module 'Testing'", "Cannot find type X", "unable to type-check in reasonable time") are false positives outside `xcodebuild` — trust `xcodebuild` only.
- One commit per task. End every commit message with, verbatim:
  ```
  Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB
  ```
- Consumes the completed SP1+SP2 frozen interfaces (spec §3). Do not change their behavior except the deliberate distance-loop extraction in Task 1; `SectorGatingTests` is that task's regression gate and must stay green.
- New SP3a analysis files live under `lapCoachAi/Analysis/`; view-model changes in `lapCoachAi/ViewModels/`; views under `lapCoachAi/Views/`.
- Deferred to SP3b (do NOT build): vehicle-frame longitudinal/lateral G, deceleration-onset ("braking") detection, the traction-circle physics optimum. SP3a's only "should-have" reference is your-own-best. The physics "optimum" must be visibly absent.
- **Correctness rules the spec review locked in (do not regress):** (a) per-**corner** deltas do NOT sum to the lap-time difference — only per-**sector** deltas do (sectors tile the lap; corners do not); (b) the continuous Doppler-speed Δt(s) is the VBOX *approximation*, and the **measured** `SectorTimingEngine` gate-crossing times are the authoritative per-sector delta, with the continuous curve reconciled and its residual surfaced; (c) corner segmentation uses an **epoch-based** merge + κ **hysteresis** (a metre-denominated merge gap can never fire at 1 Hz).

## Frozen SP1/SP2 interfaces this plan consumes (already in the module — do NOT redefine)

```swift
typealias SessionTime = Double                                   // TelemetryTypes.swift
struct GPSSample { var t: SessionTime; var latitude, longitude, altitude: Double
  var speed: Double            // m/s, <0 invalid
  var speedAccuracy: Double
  var course: Double           // deg 0..<360, <0 invalid
  var courseAccuracy: Double
  var horizontalAccuracy, verticalAccuracy: Double }
@Model final class LapData { var lapNumber: Int; var lapTime: Double
  var startT: Double?; var endT: Double?; var isComplete: Bool; var isOutLap: Bool /* … */ }
struct GateLine { var aLat, aLon, bLat, bLon: Double; var expectedBearing: Double }
enum GateGeometry {
  static func distanceMeters(latA: Double, lonA: Double, latB: Double, lonB: Double) -> Double     // equirectangular, R=6_371_000
  static func bearing(east: Double, north: Double) -> Double                                       // 0°=N, clockwise
  static func angularDifference(_ a: Double, _ b: Double) -> Double                                // [0,180]
  static let earthRadius: Double                                                                   // 6_371_000
}
nonisolated enum PathSmoother { static func smooth(_ points: [CLLocationCoordinate2D], subdivisions k: Int = 4) -> [CLLocationCoordinate2D] }
enum ReferenceLapSelector { static func select(laps: [LapData], gpsByLap: [Int:[GPSSample]], minFixes: Int = 10, minDistanceMeters: Double = 200) -> LapData? }
struct LapSectorTimes { var s1, s2, s3: Double? }
enum SectorTimingEngine { static func sectorTimes(lap: [GPSSample], lapStart: SessionTime, lapEnd: SessionTime, s1: GateLine, s2: GateLine) -> LapSectorTimes }
enum SectorGating { static func sectorGates(referenceLap: [GPSSample], width: Double = 20, minDistanceMeters: Double = 200) -> (s1: GateLine, s2: GateLine)? }
```

`SessionAnalysisViewModel` (SP2, `@MainActor`, extended in Task 6) already owns, all `private`: `gpsByLap: [Int:[GPSSample]]`, `sectorGates: (s1:GateLine, s2:GateLine)?`, `bestLapNumber: Int?`, and published `laps: [LapData]`, `selectedLapNumber`, `comparisonLapNumber`, `sectorTable`, `renderedLap`. Folding SP3a in reuses that private state and the one open reader.

---

### Task 1: `AlongTrack.cumulativeDistances` + `SectorGating` refactor

Extract `SectorGating`'s inline cumulative-along-track-distance loop into a shared `AlongTrack.cumulativeDistances`, and refactor `SectorGating` to call it. Behavior is identical (same `GateGeometry.distanceMeters` under the hood); `SectorGatingTests` is the regression gate.

**Files:**
- Create: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Analysis/AlongTrack.swift`
- Modify: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Analysis/SectorGating.swift` (build `cumulative` via `AlongTrack`)
- Test (create): `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/AlongTrackTests.swift`

**Interfaces:**
- Consumes: `GateGeometry.distanceMeters(latA:lonA:latB:lonB:)`.
- Produces:
  ```swift
  enum AlongTrack {
    static func cumulativeDistances(_ coords: [CLLocationCoordinate2D]) -> [Double]
  }
  ```
  `cumulativeDistances(coords)[i]` = equirectangular metres from `coords[0]` to `coords[i]`; `[0]` for `<2` points; element 0 is always `0`.

- [ ] **Step 1: Write the failing test** `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/AlongTrackTests.swift`:

```swift
// AlongTrackTests.swift
// LapCoachAI (SP3a) — shared arc-length station: cumulative equirectangular distance.

import Testing
import CoreLocation
@testable import lapCoachAi

@Suite struct AlongTrackCumulativeTests {

    @Test func emptyAndSingleReturnZeroPrefix() {
        #expect(AlongTrack.cumulativeDistances([]) == [])
        let one = [CLLocationCoordinate2D(latitude: 40, longitude: -3)]
        #expect(AlongTrack.cumulativeDistances(one) == [0])
    }

    @Test func cumulativeMatchesKnownEastwardOffsets() {
        // Three points spaced ~10 m east at 45° latitude. cumulative[0]=0, and each
        // step ≈ the same known distance, so cumulative is ~[0, d, 2d].
        let lat = 45.0
        let metresPerDegLon = .pi / 180 * GateGeometry.earthRadius * cos(lat * .pi / 180)
        let dLon = 10.0 / metresPerDegLon
        let coords = [
            CLLocationCoordinate2D(latitude: lat, longitude: 0),
            CLLocationCoordinate2D(latitude: lat, longitude: dLon),
            CLLocationCoordinate2D(latitude: lat, longitude: 2 * dLon),
        ]
        let cum = AlongTrack.cumulativeDistances(coords)
        #expect(cum.count == 3)
        #expect(cum[0] == 0)
        #expect(abs(cum[1] - 10) < 0.05)
        #expect(abs(cum[2] - 20) < 0.1)
    }

    @Test func monotonicNonDecreasing() {
        let coords = [
            CLLocationCoordinate2D(latitude: 40.0, longitude: -3.0),
            CLLocationCoordinate2D(latitude: 40.001, longitude: -3.0),
            CLLocationCoordinate2D(latitude: 40.001, longitude: -2.999),
        ]
        let cum = AlongTrack.cumulativeDistances(coords)
        for i in 1..<cum.count { #expect(cum[i] >= cum[i - 1]) }
    }
}
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/AlongTrackCumulativeTests`
Expected: FAIL — `AlongTrack` is undefined.

- [ ] **Step 3: Create `AlongTrack.swift` with the extracted loop**

```swift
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
```

- [ ] **Step 4: Refactor `SectorGating` to call it.** In `SectorGating.sectorGates(...)` replace the inline cumulative loop (the `var cumulative = [Double](repeating: 0, count: referenceLap.count)` block through the closing of its `for i in 1..<referenceLap.count` loop) with:

```swift
        // cumulative[i] = along-track distance from the first fix to fix i (shared definition).
        let coords = referenceLap.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        let cumulative = AlongTrack.cumulativeDistances(coords)
```

Leave everything else in `SectorGating` unchanged (`total`, the `gate(at:)` calls, the `guard total >= minDistanceMeters`).

- [ ] **Step 5: Run both suites — new passes, SectorGating regression stays green**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/AlongTrackCumulativeTests -only-testing:lapCoachAiTests/SectorGatingTests`
Expected: PASS (both suites).

- [ ] **Step 6: Commit**

```bash
git add lapCoachAi/Analysis/AlongTrack.swift lapCoachAi/Analysis/SectorGating.swift lapCoachAiTests/AlongTrackTests.swift
git commit  # message: "feat(analysis): extract AlongTrack.cumulativeDistances; SectorGating reuses it"
```

---

### Task 2: `AlongTrack.project` / `projectLap` — centerline projection onto the common station

Project any fix onto the reference centerline, returning its arc-length `s` and perpendicular cross-track. Constrain the search to a forward `s`-window around the previous match and gate on heading agreement so track crossovers / hairpin returns don't snap to the wrong branch; wrap the window at the start/finish seam. `projectLap` threads the window across a lap and returns a per-fix `(s, t, speed, crossTrack)` series.

**Files:**
- Modify: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Analysis/AlongTrack.swift` (add the projection API + private helpers)
- Test (create): `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/AlongTrackProjectionTests.swift`

**Interfaces:**
- Consumes: `GateGeometry.distanceMeters`, `GateGeometry.bearing`, `GateGeometry.angularDifference`, `AlongTrack.cumulativeDistances` (Task 1), `GPSSample`.
- Produces:
  ```swift
  extension AlongTrack {
    struct Projection: Equatable { var s: Double; var crossTrack: Double; var ambiguous: Bool }
    struct ProjectedFix: Equatable { var s: Double; var t: SessionTime; var speed: Double; var crossTrack: Double }
    static func project(_ coord: CLLocationCoordinate2D, course: Double,
                        ontoCenterline centerline: [CLLocationCoordinate2D],
                        cumulative: [Double], nearPrevS: Double?,
                        windowMeters: Double = 80, headingToleranceDegrees: Double = 90) -> Projection
    static func projectLap(_ fixes: [GPSSample],
                           ontoCenterline centerline: [CLLocationCoordinate2D],
                           cumulative: [Double], windowMeters: Double = 80) -> [ProjectedFix]
  }
  ```
  `project` picks the centerline segment whose foot-of-perpendicular is nearest **within** the forward window `[nearPrevS, nearPrevS+windowMeters]` (wrapping past `L` at the seam; whole-line search when `nearPrevS == nil`), preferring segments whose tangent bearing agrees with `course` within `headingToleranceDegrees`; when none agree it returns the nearest overall with `ambiguous = true`. `projectLap` maps a lap's fixes through `project`, seeding `nearPrevS` from the prior fix's `s`, using `course` when valid (`>= 0`) else the previous→current bearing.

- [ ] **Step 1: Write the failing test** `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/AlongTrackProjectionTests.swift`:

```swift
// AlongTrackProjectionTests.swift
// LapCoachAI (SP3a) — centerline projection onto the common arc-length station (spec §5.1).

import Testing
import CoreLocation
@testable import lapCoachAi

@Suite struct AlongTrackProjectionTests {

    // A straight east-running centerline at 45°N, ~200 m long in 5 m steps.
    private func straightCenterline() -> (coords: [CLLocationCoordinate2D], cum: [Double]) {
        let lat = 45.0
        let mPerDegLon = .pi / 180 * GateGeometry.earthRadius * cos(lat * .pi / 180)
        let step = 5.0 / mPerDegLon
        let coords = (0...40).map { CLLocationCoordinate2D(latitude: lat, longitude: Double($0) * step) }
        return (coords, AlongTrack.cumulativeDistances(coords))
    }

    @Test func onLinePointProjectsToItsStationWithNearZeroCrossTrack() {
        let (coords, cum) = straightCenterline()
        // A point sitting on the line at ~100 m.
        let mPerDegLon = .pi / 180 * GateGeometry.earthRadius * cos(45.0 * .pi / 180)
        let p = CLLocationCoordinate2D(latitude: 45.0, longitude: 100.0 / mPerDegLon)
        let proj = AlongTrack.project(p, course: 90, ontoCenterline: coords, cumulative: cum, nearPrevS: nil)
        #expect(abs(proj.s - 100) < 1.0)
        #expect(proj.crossTrack < 0.5)
        #expect(proj.ambiguous == false)
    }

    @Test func offLinePointKeepsStationAndReportsCrossTrack() {
        let (coords, cum) = straightCenterline()
        let mPerDegLon = .pi / 180 * GateGeometry.earthRadius * cos(45.0 * .pi / 180)
        let mPerDegLat = .pi / 180 * GateGeometry.earthRadius
        // 100 m along, 8 m north of the line.
        let p = CLLocationCoordinate2D(latitude: 45.0 + 8.0 / mPerDegLat, longitude: 100.0 / mPerDegLon)
        let proj = AlongTrack.project(p, course: 90, ontoCenterline: coords, cumulative: cum, nearPrevS: nil)
        #expect(abs(proj.s - 100) < 1.5)
        #expect(abs(proj.crossTrack - 8) < 1.0)
    }

    @Test func headingGateKeepsForwardBranchAtACrossover() {
        // Two overlapping legs: an east-running leg then, ~1 m north, a west-running return
        // leg through the same ground. A fix on the east leg with course≈90 must project to
        // the east leg's station, not jump onto the geometrically-just-as-near return leg.
        let lat = 45.0
        let mPerDegLon = .pi / 180 * GateGeometry.earthRadius * cos(lat * .pi / 180)
        let mPerDegLat = .pi / 180 * GateGeometry.earthRadius
        let step = 5.0 / mPerDegLon
        var coords: [CLLocationCoordinate2D] = (0...20).map {           // east leg: s 0..100
            CLLocationCoordinate2D(latitude: lat, longitude: Double($0) * step)
        }
        coords += (0...20).map {                                        // return leg 1 m north: s 100..200
            CLLocationCoordinate2D(latitude: lat + 1.0 / mPerDegLat, longitude: Double(20 - $0) * step)
        }
        let cum = AlongTrack.cumulativeDistances(coords)
        // Fix on the east leg at ~50 m, heading east (course 90).
        let p = CLLocationCoordinate2D(latitude: lat + 0.2 / mPerDegLat, longitude: 50.0 / mPerDegLon)
        let proj = AlongTrack.project(p, course: 90, ontoCenterline: coords, cumulative: cum, nearPrevS: 45)
        #expect(proj.s < 100)               // stayed on the east (outbound) leg
        #expect(proj.ambiguous == false)
    }

    @Test func projectLapProducesMonotonicStationsForACleanLap() {
        let (coords, cum) = straightCenterline()
        let mPerDegLon = .pi / 180 * GateGeometry.earthRadius * cos(45.0 * .pi / 180)
        // A lap that walks the line east at 1 fix / 10 m, speed 30 m/s, course 90.
        let fixes: [GPSSample] = (0...18).map { i in
            GPSSample(t: Double(i), latitude: 45.0, longitude: Double(i) * 10.0 / mPerDegLon,
                      altitude: 0, speed: 30, speedAccuracy: 1, course: 90, courseAccuracy: 2,
                      horizontalAccuracy: 3, verticalAccuracy: 3)
        }
        let proj = AlongTrack.projectLap(fixes, ontoCenterline: coords, cumulative: cum)
        #expect(proj.count == fixes.count)
        for i in 1..<proj.count { #expect(proj[i].s >= proj[i - 1].s - 0.5) }
        #expect(proj.last!.speed == 30)
        #expect(proj.last!.t == 18)
    }
}
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/AlongTrackProjectionTests`
Expected: FAIL — `project` / `projectLap` undefined.

- [ ] **Step 3: Add the projection API to `AlongTrack.swift`** (append inside the `enum AlongTrack { … }`, after `cumulativeDistances`):

```swift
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
```

- [ ] **Step 4: Run the projection suite — passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/AlongTrackProjectionTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lapCoachAi/Analysis/AlongTrack.swift lapCoachAiTests/AlongTrackProjectionTests.swift
git commit  # message: "feat(analysis): AlongTrack centerline projection (forward window + heading gate)"
```

---

### Task 3: `CornerDetector` — curvature-from-course → corner segments

Segment the reference lap into corners from GPS heading-curvature: heading from `course` (fallback to path bearing), κ = Δψ/Δs on the shared station, a Schmitt-trigger threshold with epoch-based merge, and per-corner side / apex (min-speed, geometric fallback) / radius / resolution + confidence flags.

**Files:**
- Create: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Analysis/CornerDetector.swift`
- Test (create): `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/CornerDetectorTests.swift`

**Interfaces:**
- Consumes: `GPSSample`, `SessionTime`.
- Produces:
  ```swift
  enum CornerSide: Equatable { case left, right }
  enum RadiusConfidence: Equatable { case ok, low }
  enum CornerResolution: Equatable { case ok, insufficient }
  struct Corner: Equatable {
    var index: Int; var side: CornerSide
    var entryS: Double; var apexS: Double; var exitS: Double
    var apexRadius: Double?; var minSpeed: Double; var minSpeedS: Double
    var radiusConfidence: RadiusConfidence; var resolution: CornerResolution
  }
  enum CornerDetector {
    static func detect(fixes: [GPSSample], stations: [Double],
                       kappaMin: Double = 1.0 / 100, exitFactor: Double = 0.6,
                       mergeGapEpochs: Int = 2, minEpochs: Int = 3,
                       courseAccuracyLimit: Double = 15) -> [Corner]
  }
  ```
  `stations[i]` is `fixes[i]`'s arc-length `s` on the common axis (from `AlongTrack.projectLap`). `side = .right` when the lap turns clockwise (κ>0), `.left` otherwise. `apexS`/`minSpeedS` = the min-speed station (geometric max-|κ| fallback when the min-speed prominence is below the speed noise floor). `apexRadius = 1/max|κ|` only when `resolution == .ok`; `radiusConfidence == .low` when most of the span used the path-bearing fallback (course unusable).

- [ ] **Step 1: Write the failing test** `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/CornerDetectorTests.swift`:

```swift
// CornerDetectorTests.swift
// LapCoachAI (SP3a) — corner detection from GPS course-curvature (spec §5.2).

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct CornerDetectorTests {

    /// Build fixes along a circular arc of radius `R` turning right (clockwise), starting
    /// heading due north, `n` fixes at `ds` metres apart, constant `speed`. `course` is the
    /// exact tangent bearing so curvature-from-course is clean. Returns fixes + their stations.
    private func rightArc(R: Double, n: Int, ds: Double, speed: Double,
                          startLat: Double = 45, startLon: Double = 0,
                          startHeading: Double = 0) -> (fixes: [GPSSample], stations: [Double]) {
        let R_e = GateGeometry.earthRadius
        var fixes: [GPSSample] = []
        var stations: [Double] = []
        var heading = startHeading              // continue from the previous segment's heading
        var lat = startLat, lon = startLon
        let dTheta = ds / R                      // radians of arc per step
        for i in 0..<n {
            fixes.append(GPSSample(t: Double(i), latitude: lat, longitude: lon, altitude: 0,
                                   speed: speed, speedAccuracy: 1,
                                   course: heading.truncatingRemainder(dividingBy: 360),
                                   courseAccuracy: 2, horizontalAccuracy: 3, verticalAccuracy: 3))
            stations.append(Double(i) * ds)
            // advance ds along current heading, then turn right by dTheta
            let east = ds * sin(heading * .pi / 180)
            let north = ds * cos(heading * .pi / 180)
            lat += north / R_e * 180 / .pi
            lon += east / (R_e * cos(lat * .pi / 180)) * 180 / .pi
            heading += dTheta * 180 / .pi
        }
        return (fixes, stations)
    }

    @Test func constantRadiusRightCornerYieldsRadiusSideAndResolution() {
        let (fixes, stations) = rightArc(R: 40, n: 8, ds: 10, speed: 15)  // ~R40 corner, 8 epochs
        let corners = CornerDetector.detect(fixes: fixes, stations: stations)
        #expect(corners.count == 1)
        let c = corners[0]
        #expect(c.side == .right)
        #expect(c.resolution == .ok)
        #expect(c.apexRadius != nil)
        #expect(abs((c.apexRadius ?? 0) - 40) / 40 < 0.35)               // within ~35% at 1 Hz
        #expect(c.radiusConfidence == .ok)
    }

    @Test func apexSitsAtMinimumSpeed() {
        var (fixes, stations) = rightArc(R: 45, n: 9, ds: 10, speed: 20)
        fixes[4].speed = 12                                              // clear speed minimum mid-corner
        let corners = CornerDetector.detect(fixes: fixes, stations: stations)
        #expect(corners.count == 1)
        #expect(abs(corners[0].apexS - stations[4]) < 0.01)
        #expect(corners[0].minSpeed == 12)
    }

    @Test func straightBetweenTwoCornersSplitsIntoTwo() {
        let (a, sA) = rightArc(R: 40, n: 6, ds: 10, speed: 15)
        // a long straight (course constant → κ≈0) then a second corner
        let R_e = GateGeometry.earthRadius
        var fixes = a
        var stations = sA
        var lat = a.last!.latitude, lon = a.last!.longitude
        var s = sA.last!
        let heading = a.last!.course
        for i in 0..<8 {                                                // 8 × 30 m straight
            let east = 30.0 * sin(heading * .pi / 180), north = 30.0 * cos(heading * .pi / 180)
            lat += north / R_e * 180 / .pi
            lon += east / (R_e * cos(lat * .pi / 180)) * 180 / .pi
            s += 30
            fixes.append(GPSSample(t: Double(100 + i), latitude: lat, longitude: lon, altitude: 0,
                                   speed: 40, speedAccuracy: 1, course: heading, courseAccuracy: 2,
                                   horizontalAccuracy: 3, verticalAccuracy: 3))
            stations.append(s)
        }
        // arc2 continues the straight's heading (no course discontinuity → no phantom corner).
        let (b, sB) = rightArc(R: 40, n: 6, ds: 10, speed: 15, startLat: lat, startLon: lon, startHeading: heading)
        fixes += b.enumerated().map { (i, f) in
            GPSSample(t: Double(200 + i), latitude: f.latitude, longitude: f.longitude, altitude: 0,
                      speed: f.speed, speedAccuracy: 1, course: f.course, courseAccuracy: 2,
                      horizontalAccuracy: 3, verticalAccuracy: 3)
        }
        stations += sB.map { s + 30 + $0 }
        let corners = CornerDetector.detect(fixes: fixes, stations: stations)
        #expect(corners.count == 2)
    }

    @Test func shortUnderResolvedCornerReportsMinSpeedButNoRadius() {
        // n=3 clears detect()'s `n >= 3` guard, but the corner spans only ~1 curvature epoch
        // (hiI-loI == 1 < minEpochs-1) → .insufficient. n=2 would return [] and never test it.
        let (fixes, stations) = rightArc(R: 25, n: 3, ds: 12, speed: 10)
        let corners = CornerDetector.detect(fixes: fixes, stations: stations)
        #expect(corners.count == 1)
        #expect(corners[0].resolution == .insufficient)
        #expect(corners[0].apexRadius == nil)
        #expect(corners[0].minSpeed == 10)
    }

    @Test func courseUnusableCornerFlagsLowConfidenceRadius() {
        var (fixes, stations) = rightArc(R: 40, n: 8, ds: 10, speed: 15)
        for i in fixes.indices { fixes[i].course = -1; fixes[i].courseAccuracy = 40 }  // course unusable
        let corners = CornerDetector.detect(fixes: fixes, stations: stations)
        if let c = corners.first {
            #expect(c.radiusConfidence == .low)
        }
    }
}
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/CornerDetectorTests`
Expected: FAIL — `CornerDetector` undefined.

- [ ] **Step 3: Create `CornerDetector.swift`**

```swift
// CornerDetector.swift
// LapCoachAI (SP3a) — segment the reference lap into corners from GPS course-curvature.
// κ(s) = Δψ/Δs on the shared along-track station; Schmitt-trigger threshold with an
// epoch-based merge; apex = min-speed (geometric max-|κ| fallback). Spec §5.2 / §4.4.

import Foundation

enum CornerSide: Equatable { case left, right }
enum RadiusConfidence: Equatable { case ok, low }
enum CornerResolution: Equatable { case ok, insufficient }

struct Corner: Equatable {
    var index: Int
    var side: CornerSide
    var entryS: Double
    var apexS: Double
    var exitS: Double
    var apexRadius: Double?
    var minSpeed: Double
    var minSpeedS: Double
    var radiusConfidence: RadiusConfidence
    var resolution: CornerResolution
}

enum CornerDetector {

    static func detect(fixes: [GPSSample], stations: [Double],
                       kappaMin: Double = 1.0 / 100, exitFactor: Double = 0.6,
                       mergeGapEpochs: Int = 2, minEpochs: Int = 3,
                       courseAccuracyLimit: Double = 15) -> [Corner] {
        let n = min(fixes.count, stations.count)
        guard n >= 3 else { return [] }

        // 1. Heading ψ per fix: course when usable, else path bearing from neighbours. Track fallback.
        var psi = [Double](repeating: 0, count: n)
        var usedFallback = [Bool](repeating: false, count: n)
        for i in 0..<n {
            let f = fixes[i]
            if f.course >= 0 && f.courseAccuracy <= courseAccuracyLimit {
                psi[i] = f.course
            } else {
                let a = fixes[max(i - 1, 0)], b = fixes[min(i + 1, n - 1)]
                let east = (b.longitude - a.longitude) * cos((a.latitude + b.latitude) / 2 * .pi / 180)
                psi[i] = GateGeometry.bearing(east: east, north: b.latitude - a.latitude)
                usedFallback[i] = true
            }
        }
        // Unwrap to a continuous angle.
        for i in 1..<n {
            var d = psi[i] - psi[i - 1]
            while d > 180 { d -= 360 }
            while d < -180 { d += 360 }
            psi[i] = psi[i - 1] + d
        }

        // 2. Curvature κ[i] at fix i (i≥1): Δψ/Δs, courseAccuracy-weighted, then 3-point smoothed.
        var kappa = [Double](repeating: 0, count: n)
        for i in 1..<n {
            let ds = stations[i] - stations[i - 1]
            // κ in rad/m: Δψ is in degrees (course/bearing), so convert before dividing by Δs,
            // otherwise 1/κ is off by 180/π (~57×). kappaMin = 1/100 is therefore also rad/m.
            // Require ds > 0 (not abs): a backward-jitter station on real projected data would
            // otherwise flip κ's sign and mislabel the corner's side — treat it as zero curvature.
            kappa[i] = ds > 0.5 ? (psi[i] - psi[i - 1]) * .pi / 180 / ds : 0
        }
        var ks = kappa
        for i in 1..<(n - 1) { ks[i] = (kappa[i - 1] + 2 * kappa[i] + kappa[i + 1]) / 4 }

        // 3. Schmitt-trigger spans: enter at |κ|≥kappaMin, exit at |κ|<kappaMin·exitFactor.
        var spans: [(lo: Int, hi: Int)] = []
        var inCorner = false
        var lo = 0
        for i in 0..<n {
            let mag = abs(ks[i])
            if !inCorner, mag >= kappaMin { inCorner = true; lo = i }
            else if inCorner, mag < kappaMin * exitFactor { spans.append((lo, i - 1)); inCorner = false }
        }
        if inCorner { spans.append((lo, n - 1)) }

        // 4. Merge spans separated by ≤ mergeGapEpochs sub-threshold epochs (an ess/double-apex).
        var merged: [(lo: Int, hi: Int)] = []
        for span in spans {
            if let last = merged.last, span.lo - last.hi - 1 <= mergeGapEpochs {
                merged[merged.count - 1] = (last.lo, span.hi)
            } else {
                merged.append(span)
            }
        }

        // 5. Build each Corner.
        var corners: [Corner] = []
        for (idx, span) in merged.enumerated() {
            let loI = span.lo, hiI = span.hi
            let epochs = hiI - loI                                   // usable curvature epochs
            let side: CornerSide = (ks[loI...hiI].reduce(0, +) >= 0) ? .right : .left

            // Min speed (valid speeds only) → primary apex.
            var minSpeed = Double.greatestFiniteMagnitude
            var minSpeedIdx = loI
            for i in loI...hiI where fixes[i].speed >= 0 && fixes[i].speed < minSpeed {
                minSpeed = fixes[i].speed; minSpeedIdx = i
            }
            if minSpeed == .greatestFiniteMagnitude { minSpeed = 0; minSpeedIdx = loI }

            // Geometric apex = max |κ| station.
            var maxK = 0.0, maxKIdx = loI
            for i in loI...hiI where abs(ks[i]) > maxK { maxK = abs(ks[i]); maxKIdx = i }

            // Apex fallback: if the min-speed dip is shallow vs the span's edge speeds, use geometry.
            let edgeSpeed = max(fixes[loI].speed, fixes[hiI].speed)
            let prominence = edgeSpeed - minSpeed
            let apexIdx = prominence < 0.5 ? maxKIdx : minSpeedIdx    // 0.5 m/s ≈ speed noise floor

            let resolution: CornerResolution = epochs >= (minEpochs - 1) ? .ok : .insufficient
            let apexRadius: Double? = (resolution == .ok && maxK > 0) ? 1 / maxK : nil

            let fallbackCount = (loI...hiI).reduce(0) { $0 + (usedFallback[$1] ? 1 : 0) }
            let confidence: RadiusConfidence = fallbackCount * 2 > epochs + 1 ? .low : .ok

            corners.append(Corner(index: idx, side: side,
                                  entryS: stations[loI], apexS: stations[apexIdx], exitS: stations[hiI],
                                  apexRadius: apexRadius, minSpeed: minSpeed, minSpeedS: stations[minSpeedIdx],
                                  radiusConfidence: confidence, resolution: resolution))
        }
        return corners
    }
}
```

- [ ] **Step 4: Run the corner suite — passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/CornerDetectorTests`
Expected: PASS. (If the R40 radius assertion is off, the arc generator and detector share the same 1 Hz discretization, so the ~35% band absorbs it; do not tighten the band to chase the estimator.)

- [ ] **Step 5: Commit**

```bash
git add lapCoachAi/Analysis/CornerDetector.swift lapCoachAiTests/CornerDetectorTests.swift
git commit  # message: "feat(analysis): CornerDetector — curvature-from-course corner segmentation"
```

---

### Task 4: `LapDeltaCalculator` — continuous Δt(s) + authoritative per-sector delta + per-corner decomposition

Compute the continuous speed-based time delta on the common station, the **measured** per-sector delta (authoritative, from `SectorTimingEngine`), the reconciliation residual between them, and the per-corner decomposition of the continuous curve.

**Files:**
- Create: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Analysis/LapDelta.swift`
- Test (create): `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/LapDeltaTests.swift`

**Interfaces:**
- Consumes: `AlongTrack.ProjectedFix` (Task 2), `LapSectorTimes` (SP2), `Corner` (Task 3), `SessionTime`.
- Produces:
  ```swift
  struct LapDelta: Equatable {
    var grid: [Double]                 // s stations, ds apart, [0…L]
    var dt: [Double]                   // continuous Δt(s) = ∫(1/v_analyzed − 1/v_ref) (VBOX approximation)
    var crossTrack: [Double]           // max |cross-track| of the two laps at each grid point
    var sectorDeltas: [Double?]        // [S1,S2,S3] measured (authoritative); nil where a gate was missed
    var sectorResiduals: [Double?]     // continuous Δt at each gate minus cumulative measured delta
  }
  enum LapDeltaCalculator {
    static func compute(analyzed: [AlongTrack.ProjectedFix], reference: [AlongTrack.ProjectedFix],
                        analyzedSectors: LapSectorTimes, referenceSectors: LapSectorTimes,
                        gateStations: [Double], ds: Double = 1, epsilon: Double = 0.5) -> LapDelta
    static func perCornerDeltas(_ corners: [Corner], delta: LapDelta) -> [Double]
  }
  ```
  `dt` is anchored 0 at `grid[0]`; at `v ≤ epsilon` the integrand **holds its last valid value** (never skips). `sectorDeltas[k] = analyzedSectors − referenceSectors` (S1/S2/S3), the one quantity that sums to the lap-time difference. `perCornerDeltas` = `dt(exitS) − dt(entryS)` per corner — a corner-span decomposition, NOT a lap-total tiling.

- [ ] **Step 1: Write the failing test** `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/LapDeltaTests.swift`:

```swift
// LapDeltaTests.swift
// LapCoachAI (SP3a) — lap-vs-lap delta: VBOX continuous shape + measured-sector truth (spec §5.3).

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct LapDeltaTests {

    /// A projected lap: `n` fixes 1 m apart on s, constant `speed`, `t` from ∫ds/v.
    private func lap(n: Int, speed: Double) -> [AlongTrack.ProjectedFix] {
        var t = 0.0
        return (0..<n).map { i in
            if i > 0 { t += 1.0 / speed }
            return AlongTrack.ProjectedFix(s: Double(i), t: t, speed: speed, crossTrack: 0)
        }
    }

    @Test func constantSpeedDifferenceGivesLinearDelta() {
        // analyzed 20 m/s, reference 25 m/s, 100 m. dΔt/ds = 1/20 − 1/25 = 0.01 s/m → +1.0 s at 100 m.
        let a = lap(n: 101, speed: 20), r = lap(n: 101, speed: 25)
        let d = LapDeltaCalculator.compute(analyzed: a, reference: r,
                                           analyzedSectors: LapSectorTimes(s1: nil, s2: nil, s3: nil),
                                           referenceSectors: LapSectorTimes(s1: nil, s2: nil, s3: nil),
                                           gateStations: [])
        #expect(abs(d.dt.last! - 1.0) < 0.02)
        #expect(d.dt.first! == 0)
    }

    @Test func measuredSectorDeltasSumToLapTimeDifference() {
        let a = lap(n: 101, speed: 20), r = lap(n: 101, speed: 25)
        let aSec = LapSectorTimes(s1: 1.0, s2: 1.1, s3: 1.2)   // analyzed slower
        let rSec = LapSectorTimes(s1: 0.9, s2: 1.0, s3: 1.0)
        let d = LapDeltaCalculator.compute(analyzed: a, reference: r,
                                           analyzedSectors: aSec, referenceSectors: rSec,
                                           gateStations: [33, 66])
        let sum = d.sectorDeltas.compactMap { $0 }.reduce(0, +)
        let lapDiff = (1.0 + 1.1 + 1.2) - (0.9 + 1.0 + 1.0)
        #expect(abs(sum - lapDiff) < 1e-9)                     // sectors tile → they sum
    }

    @Test func perCornerDeltaIsCornerSpanOnlyNotLapTotal() {
        // Identical speed through the "corner" span [40,60]; analyzed slower everywhere else.
        var a = lap(n: 101, speed: 22), r = lap(n: 101, speed: 22)
        for i in 0..<a.count where !(40...60).contains(i) { a[i].speed = 20 }  // slower off the corner
        // recompute analyzed t from its speeds
        var t = 0.0
        for i in a.indices { if i > 0 { t += 1.0 / a[i].speed }; a[i].t = t }
        let d = LapDeltaCalculator.compute(analyzed: a, reference: r,
                                           analyzedSectors: LapSectorTimes(s1: nil, s2: nil, s3: nil),
                                           referenceSectors: LapSectorTimes(s1: nil, s2: nil, s3: nil),
                                           gateStations: [])
        let corner = Corner(index: 0, side: .right, entryS: 40, apexS: 50, exitS: 60,
                            apexRadius: 45, minSpeed: 22, minSpeedS: 50,
                            radiusConfidence: .ok, resolution: .ok)
        let perCorner = LapDeltaCalculator.perCornerDeltas([corner], delta: d)
        #expect(abs(perCorner[0]) < 0.01)          // ~0 through the corner (equal speed)
        #expect(d.dt.last! > 0.1)                  // but the lap delta is large — it lives on the straights
    }

    @Test func integrandHoldsLastValueThroughAZeroSpeedGuard() {
        var a = lap(n: 21, speed: 20)
        a[10].speed = 0                            // a nearly-stopped sample
        var t = 0.0
        for i in a.indices { if i > 0 { t += 1.0 / max(a[i].speed, 0.1) }; a[i].t = t }
        let r = lap(n: 21, speed: 20)
        let d = LapDeltaCalculator.compute(analyzed: a, reference: r,
                                           analyzedSectors: LapSectorTimes(s1: nil, s2: nil, s3: nil),
                                           referenceSectors: LapSectorTimes(s1: nil, s2: nil, s3: nil),
                                           gateStations: [])
        #expect(d.dt.allSatisfy { $0.isFinite })   // no NaN/Inf from the guarded 1/v
    }
}
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/LapDeltaTests`
Expected: FAIL — `LapDeltaCalculator` undefined.

- [ ] **Step 3: Create `LapDelta.swift`**

```swift
// LapDelta.swift
// LapCoachAI (SP3a) — lap-vs-lap time delta. The continuous Δt(s) is the VBOX/MoTeC
// time-vs-reference-distance APPROXIMATION (shape only); the authoritative per-sector delta
// is the measured SectorTimingEngine difference (sectors tile → they sum to the lap time).
// Per-corner delta is a corner-span decomposition, not a lap-total tiling. Spec §4.1/§5.3.

import Foundation

struct LapDelta: Equatable {
    var grid: [Double]
    var dt: [Double]
    var crossTrack: [Double]
    var sectorDeltas: [Double?]
    var sectorResiduals: [Double?]
}

enum LapDeltaCalculator {

    static func compute(analyzed: [AlongTrack.ProjectedFix], reference: [AlongTrack.ProjectedFix],
                        analyzedSectors: LapSectorTimes, referenceSectors: LapSectorTimes,
                        gateStations: [Double], ds: Double = 1, epsilon: Double = 0.5) -> LapDelta {
        // Common station range = overlap of the two projected laps.
        let sMax = min(analyzed.last?.s ?? 0, reference.last?.s ?? 0)
        let sMin = max(analyzed.first?.s ?? 0, reference.first?.s ?? 0)
        guard sMax > sMin else {
            return LapDelta(grid: [], dt: [], crossTrack: [],
                            sectorDeltas: sectorDeltas(analyzedSectors, referenceSectors),
                            sectorResiduals: [])
        }

        var grid: [Double] = []
        var s = sMin
        while s <= sMax { grid.append(s); s += ds }

        // Integrand f(s) = 1/v_analyzed − 1/v_ref, holding its last valid value at v ≤ ε so the
        // integral stays additive across a near-stopped sample (§5.3). Precompute in one pass.
        var f = [Double](repeating: 0, count: grid.count)
        var crossTrack = [Double](repeating: 0, count: grid.count)
        var lastValid = 0.0
        for i in grid.indices {
            let vA = speed(at: grid[i], in: analyzed)
            let vR = speed(at: grid[i], in: reference)
            f[i] = (vA > epsilon && vR > epsilon) ? (1 / vA - 1 / vR) : lastValid
            lastValid = f[i]
            crossTrack[i] = max(abs(crossTrackAt(grid[i], analyzed)), abs(crossTrackAt(grid[i], reference)))
        }
        // Trapezoidal cumulative integral, anchored Δt = 0 at grid[0].
        var dt = [Double](repeating: 0, count: grid.count)
        for i in 1..<grid.count { dt[i] = dt[i - 1] + (f[i - 1] + f[i]) / 2 * ds }

        let secDeltas = sectorDeltas(analyzedSectors, referenceSectors)
        var residuals: [Double?] = []
        var cumulativeMeasured = 0.0
        for (k, gs) in gateStations.enumerated() {
            let continuous = interpolate(dt, over: grid, at: gs)
            if k < secDeltas.count, let sd = secDeltas[k] {
                cumulativeMeasured += sd
                residuals.append(continuous - cumulativeMeasured)
            } else {
                residuals.append(nil)
            }
        }

        return LapDelta(grid: grid, dt: dt, crossTrack: crossTrack,
                        sectorDeltas: secDeltas, sectorResiduals: residuals)
    }

    /// Per-corner delta = Δt(exitS) − Δt(entryS). A decomposition of each corner span ONLY —
    /// corners do not tile the lap, so these do not sum to the lap-time difference (spec §5.3).
    static func perCornerDeltas(_ corners: [Corner], delta: LapDelta) -> [Double] {
        corners.map { c in
            interpolate(delta.dt, over: delta.grid, at: c.exitS) - interpolate(delta.dt, over: delta.grid, at: c.entryS)
        }
    }

    // MARK: - Helpers

    private static func sectorDeltas(_ a: LapSectorTimes, _ r: LapSectorTimes) -> [Double?] {
        [zipDelta(a.s1, r.s1), zipDelta(a.s2, r.s2), zipDelta(a.s3, r.s3)]
    }
    private static func zipDelta(_ a: Double?, _ r: Double?) -> Double? {
        guard let a, let r else { return nil }
        return a - r
    }

    /// Linear-interpolated Doppler speed at station `s` (clamped to the series ends).
    private static func speed(at s: Double, in fixes: [AlongTrack.ProjectedFix]) -> Double {
        interpolateField(s, fixes) { $0.speed }
    }
    private static func crossTrackAt(_ s: Double, _ fixes: [AlongTrack.ProjectedFix]) -> Double {
        interpolateField(s, fixes) { $0.crossTrack }
    }
    private static func interpolateField(_ s: Double, _ fixes: [AlongTrack.ProjectedFix],
                                         _ field: (AlongTrack.ProjectedFix) -> Double) -> Double {
        guard let first = fixes.first, let last = fixes.last else { return 0 }
        if s <= first.s { return field(first) }
        if s >= last.s { return field(last) }
        for i in 1..<fixes.count where fixes[i].s >= s {
            let a = fixes[i - 1], b = fixes[i]
            let span = b.s - a.s
            let f = span > 0 ? (s - a.s) / span : 0
            return field(a) + (field(b) - field(a)) * f
        }
        return field(last)
    }

    /// Linear interpolation of a value series sampled on `grid` at station `s`.
    private static func interpolate(_ values: [Double], over grid: [Double], at s: Double) -> Double {
        guard let first = grid.first, let last = grid.last, !values.isEmpty else { return 0 }
        if s <= first { return values.first! }
        if s >= last { return values.last! }
        for i in 1..<grid.count where grid[i] >= s {
            let f = (s - grid[i - 1]) / (grid[i] - grid[i - 1])
            return values[i - 1] + (values[i] - values[i - 1]) * f
        }
        return values.last!
    }
}
```

- [ ] **Step 4: Run the delta suite — passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/LapDeltaTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lapCoachAi/Analysis/LapDelta.swift lapCoachAiTests/LapDeltaTests.swift
git commit  # message: "feat(analysis): LapDeltaCalculator — VBOX shape + measured-sector truth + per-corner decomposition"
```

---

### Task 5: `CornerOwnBest` — best-of per corner across laps

For each reference corner, find the best (highest) minimum speed and the fastest through-corner time across the session's analyzable laps, each tagged with its source lap — SP3a's your-own-best "should-have" reference.

**Files:**
- Create: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Analysis/CornerOwnBest.swift`
- Test (create): `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/CornerOwnBestTests.swift`

**Interfaces:**
- Consumes: `Corner` (Task 3), `AlongTrack.ProjectedFix` (Task 2), `SessionTime`.
- Produces:
  ```swift
  struct CornerBest: Equatable {
    var cornerIndex: Int
    var bestMinSpeed: Double; var bestMinSpeedLap: Int
    var fastestTime: Double?; var fastestTimeLap: Int?
  }
  enum CornerOwnBest {
    static func compute(corners: [Corner], projectedByLap: [Int: [AlongTrack.ProjectedFix]]) -> [CornerBest]
  }
  ```
  For each corner: `bestMinSpeed` = max over laps of the lap's min valid speed within `[entryS, exitS]`; `fastestTime` = min over laps of `t(exitS) − t(entryS)` (interpolated), `nil` if no lap spans the corner.

- [ ] **Step 1: Write the failing test** `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/CornerOwnBestTests.swift`:

```swift
// CornerOwnBestTests.swift
// LapCoachAI (SP3a) — your-own-best per corner across laps (spec §5.4).

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct CornerOwnBestTests {

    private func projected(speeds: [Double], dt: Double) -> [AlongTrack.ProjectedFix] {
        var t = 0.0
        return speeds.enumerated().map { (i, v) in
            if i > 0 { t += dt }
            return AlongTrack.ProjectedFix(s: Double(i) * 10, t: t, speed: v, crossTrack: 0)
        }
    }

    @Test func picksHighestMinSpeedAndFastestTimeAcrossLaps() {
        let corner = Corner(index: 0, side: .right, entryS: 20, apexS: 40, exitS: 60,
                            apexRadius: 45, minSpeed: 0, minSpeedS: 40,
                            radiusConfidence: .ok, resolution: .ok)
        // Lap 1: slower min speed (18), Lap 2: faster min speed (22) and quicker through the span.
        let lap1 = projected(speeds: [30, 25, 20, 18, 20, 25, 30], dt: 0.6)   // s = 0..60
        let lap2 = projected(speeds: [32, 27, 23, 22, 24, 28, 33], dt: 0.4)
        let bests = CornerOwnBest.compute(corners: [corner], projectedByLap: [1: lap1, 2: lap2])
        #expect(bests.count == 1)
        #expect(bests[0].bestMinSpeed == 22)
        #expect(bests[0].bestMinSpeedLap == 2)
        #expect(bests[0].fastestTimeLap == 2)
        // lap2 dt=0.4/step, entryS=20 (i=2)→exitS=60 (i=6) = 4 steps × 0.4 = 1.6 s (lap1 = 2.4 s).
        #expect((bests[0].fastestTime ?? 99) < 1.7)
    }

    @Test func cornerNoLapSpansYieldsNilTime() {
        let corner = Corner(index: 0, side: .left, entryS: 500, apexS: 520, exitS: 540,
                            apexRadius: nil, minSpeed: 0, minSpeedS: 520,
                            radiusConfidence: .ok, resolution: .insufficient)
        let lap1 = projected(speeds: [30, 25, 20], dt: 0.5)                   // s only 0..20
        let bests = CornerOwnBest.compute(corners: [corner], projectedByLap: [1: lap1])
        #expect(bests[0].fastestTime == nil)
    }
}
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/CornerOwnBestTests`
Expected: FAIL — `CornerOwnBest` undefined.

- [ ] **Step 3: Create `CornerOwnBest.swift`**

```swift
// CornerOwnBest.swift
// LapCoachAI (SP3a) — your-own-best per corner: the best min-speed and fastest through-corner
// time across the session's analyzable laps. SP3a's only "should-have" reference (spec §5.4).

import Foundation

struct CornerBest: Equatable {
    var cornerIndex: Int
    var bestMinSpeed: Double
    var bestMinSpeedLap: Int
    var fastestTime: Double?
    var fastestTimeLap: Int?
}

enum CornerOwnBest {

    static func compute(corners: [Corner], projectedByLap: [Int: [AlongTrack.ProjectedFix]]) -> [CornerBest] {
        corners.map { corner in
            var bestMinSpeed = -Double.greatestFiniteMagnitude
            var bestMinSpeedLap = -1
            var fastestTime: Double?
            var fastestTimeLap: Int?

            for (lapNumber, fixes) in projectedByLap {
                let inSpan = fixes.filter { $0.s >= corner.entryS && $0.s <= corner.exitS && $0.speed >= 0 }
                if let minV = inSpan.map({ $0.speed }).min(), minV > bestMinSpeed {
                    bestMinSpeed = minV; bestMinSpeedLap = lapNumber
                }
                if let tEntry = time(at: corner.entryS, in: fixes),
                   let tExit = time(at: corner.exitS, in: fixes), tExit > tEntry {
                    let elapsed = tExit - tEntry
                    if fastestTime == nil || elapsed < fastestTime! {
                        fastestTime = elapsed; fastestTimeLap = lapNumber
                    }
                }
            }

            return CornerBest(cornerIndex: corner.index,
                              bestMinSpeed: bestMinSpeedLap >= 0 ? bestMinSpeed : 0,
                              bestMinSpeedLap: bestMinSpeedLap,
                              fastestTime: fastestTime, fastestTimeLap: fastestTimeLap)
        }
    }

    /// Interpolated session time at station `s`, or nil when `s` is outside the lap's span.
    private static func time(at s: Double, in fixes: [AlongTrack.ProjectedFix]) -> SessionTime? {
        guard let first = fixes.first, let last = fixes.last, s >= first.s, s <= last.s else { return nil }
        for i in 1..<fixes.count where fixes[i].s >= s {
            let a = fixes[i - 1], b = fixes[i]
            let span = b.s - a.s
            let f = span > 0 ? (s - a.s) / span : 0
            return a.t + (b.t - a.t) * f
        }
        return last.t
    }
}
```

- [ ] **Step 4: Run the own-best suite — passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/CornerOwnBestTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lapCoachAi/Analysis/CornerOwnBest.swift lapCoachAiTests/CornerOwnBestTests.swift
git commit  # message: "feat(analysis): CornerOwnBest — best min-speed + fastest time per corner across laps"
```

---

### Task 6: Fold corner/delta/own-best analysis into `SessionAnalysisViewModel`

Extend the SP2 view model (do not add a parallel loader) so it builds the reference centerline + station axis once, projects every analyzable lap onto the common station, detects corners, computes own-best, and recomputes the selected-vs-comparison delta on selection — publishing `corners`, `lapDelta`, `cornerBests` alongside the existing surface, with the empty/single-lap states already covered.

**Files:**
- Modify: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/ViewModels/SessionAnalysisViewModel.swift`
- Test (create): `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/SessionAnalysisCornerTests.swift`

**Interfaces:**
- Consumes: `AlongTrack` (Tasks 1–2), `CornerDetector`/`Corner` (Task 3), `LapDeltaCalculator`/`LapDelta` (Task 4), `CornerOwnBest`/`CornerBest` (Task 5), `PathSmoother`, `SectorTimingEngine`, `GateGeometry`, existing private `gpsByLap`/`sectorGates`/`bestLapNumber`.
- Produces (new published surface — the views in Tasks 7–8 bind these):
  ```swift
  @Published private(set) var corners: [Corner]
  @Published private(set) var cornerBests: [CornerBest]
  @Published private(set) var lapDelta: LapDelta?
  ```

- [ ] **Step 1: Write the failing integration test** `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/SessionAnalysisCornerTests.swift`. It reuses the SP2 test pattern. **Copy these four private helpers verbatim from `lapCoachAiTests/SessionAnalysisViewModelTests.swift` (lines 15–119) into this new suite so it compiles standalone:** `makeContainer() throws -> ModelContainer`, `struct Fixture`, `makeFixture() -> Fixture`, `writeTrace(_:sessionId:) async throws -> (dir: URL, fileName: String)`, and `insertSession(into:id:fileName:state:fixtureLaps:) -> LapSession`. (They are the multi-lap rectangular-loop trace — 4 right-angle corners, sector-crossable — that the SP2 suite already exercises.) Then add these `@Test` methods:

```swift
// SessionAnalysisCornerTests.swift
// LapCoachAI (SP3a) — the view model publishes corners, per-corner/sector deltas, and own-best.

import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@MainActor
@Suite struct SessionAnalysisCornerTests {

    // <<< paste makeContainer(), struct Fixture, makeFixture(), writeTrace(_:sessionId:),
    //     insertSession(into:id:fileName:state:fixtureLaps:) verbatim here >>>

    @Test func loadPublishesCornersAndDeltaForAMultiLapSession() async throws {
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
        #expect(!vm.corners.isEmpty)                          // a rectangular loop has corners
        #expect(vm.cornerBests.count == vm.corners.count)
        // Default selection is the session best (lap 2) → comparison disabled → no delta.
        #expect(vm.lapDelta == nil)
        // Selecting a slower lap enables the delta vs the best.
        vm.select(lapNumber: 3)
        #expect(vm.comparisonLapNumber == 2)
        #expect(vm.lapDelta != nil)
        #expect(vm.lapDelta!.sectorDeltas.contains { $0 != nil })
    }

    @Test func singleAnalyzableLapHasCornersButNoDelta() async throws {
        let container = try makeContainer()
        let fixture = makeFixture()
        let id = UUID()
        let (dir, fileName) = try await writeTrace(fixture, sessionId: id)
        defer { try? FileManager.default.removeItem(at: dir) }
        // Insert only the out-lap (0) + lap 1 → exactly one analyzable lap.
        let onlyLap1 = Array(fixture.laps.prefix(2))
        let session = insertSession(into: container, id: id, fileName: fileName,
                                    state: "complete", fixtureLaps: onlyLap1)
        let vm = SessionAnalysisViewModel(session: session, container: container, telemetryDirectory: dir)
        vm.load()
        #expect(vm.state == .ready)
        #expect(vm.laps.map { $0.lapNumber } == [1])
        #expect(vm.lapDelta == nil)                           // nothing to compare
        #expect(vm.cornerBests.count == vm.corners.count)     // own-best still computes on the one lap
    }
}
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionAnalysisCornerTests`
Expected: FAIL — `corners`/`lapDelta`/`cornerBests` do not exist.

- [ ] **Step 3: Add the published properties + resolved state** to `SessionAnalysisViewModel`. After the existing `@Published private(set) var idealLap: IdealLap?` line add:

```swift
    @Published private(set) var corners: [Corner] = []
    @Published private(set) var cornerBests: [CornerBest] = []
    @Published private(set) var lapDelta: LapDelta?
```

After the existing `private var bestLapNumber: Int?` line add:

```swift
    // Common station axis (reference centerline) + every analyzable lap projected onto it.
    private var centerline: [CLLocationCoordinate2D] = []
    private var cumulative: [Double] = []
    private var gateStations: [Double] = []
    private var projectedByLap: [Int: [AlongTrack.ProjectedFix]] = [:]
```

Add `import CoreLocation` to the file's imports if not already present.

- [ ] **Step 4: Build the analysis in `load()`.** Immediately before the existing `// 8. Default selection …` block (i.e. after `idealLap = IdealLapCalculator.compute(sectorTable)`), insert:

```swift
        // 7b. Common station axis from the reference centerline; project every analyzable lap.
        let refCoords = referenceGPS.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        centerline = PathSmoother.smooth(refCoords)
        cumulative = AlongTrack.cumulativeDistances(centerline)
        projectedByLap = [:]
        for lap in analyzable {
            if let gps = gpsByLap[lap.lapNumber] {
                projectedByLap[lap.lapNumber] = AlongTrack.projectLap(gps, ontoCenterline: centerline, cumulative: cumulative)
            }
        }
        // Gate stations on the common axis (for delta reconciliation), from the sector gate centres.
        gateStations = (sectorGates.map { [$0.s1, $0.s2] } ?? []).map { gate in
            let midLat = (gate.aLat + gate.bLat) / 2, midLon = (gate.aLon + gate.bLon) / 2
            let p = AlongTrack.project(CLLocationCoordinate2D(latitude: midLat, longitude: midLon),
                                       course: gate.expectedBearing, ontoCenterline: centerline,
                                       cumulative: cumulative, nearPrevS: nil)
            return p.s
        }
        // Corners on the reference lap, expressed on the common station.
        let refStations = (projectedByLap[reference.lapNumber] ?? []).map { $0.s }
        corners = CornerDetector.detect(fixes: referenceGPS, stations: refStations)
        cornerBests = CornerOwnBest.compute(corners: corners, projectedByLap: projectedByLap)
```

- [ ] **Step 5: Recompute the delta on selection.** At the end of `rebuildRendered()` (after the `comparisonRendered = …` line) add:

```swift
        lapDelta = computeLapDelta()
```

Then add these private methods to the class (below `buildRendered(lapNumber:)`):

```swift
    /// Selected-vs-comparison delta on the common station; nil when comparison is disabled (§5.3, §8).
    private func computeLapDelta() -> LapDelta? {
        guard let sel = selectedLapNumber, let cmp = comparisonLapNumber,
              let analyzedP = projectedByLap[sel], let referenceP = projectedByLap[cmp],
              let analyzedLap = laps.first(where: { $0.lapNumber == sel }),
              let referenceLap = laps.first(where: { $0.lapNumber == cmp }) else { return nil }
        return LapDeltaCalculator.compute(
            analyzed: analyzedP, reference: referenceP,
            analyzedSectors: sectorTimes(for: analyzedLap),
            referenceSectors: sectorTimes(for: referenceLap),
            gateStations: gateStations)
    }

    /// Per-corner deltas for the current selection (empty when no delta). Consumed by the breakdown view.
    func perCornerDeltas() -> [Double] {
        guard let delta = lapDelta else { return [] }
        return LapDeltaCalculator.perCornerDeltas(corners, delta: delta)
    }
```

- [ ] **Step 6: Run the corner integration suite + the SP2 regression**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionAnalysisCornerTests -only-testing:lapCoachAiTests/SessionAnalysisViewModelTests`
Expected: PASS (new suite green; SP2 view-model suite unchanged).

- [ ] **Step 7: Commit**

```bash
git add lapCoachAi/ViewModels/SessionAnalysisViewModel.swift lapCoachAiTests/SessionAnalysisCornerTests.swift
git commit  # message: "feat(analysis): fold corner/delta/own-best into SessionAnalysisViewModel"
```

---

### Task 7: `CornerBreakdownView` — the corner-by-corner table

Render the corner breakdown under the Session Map: per corner its min-speed, best min-speed (+ source lap), apex radius (or "—" when under-resolved / low-confidence), and time delta vs your best. A pure `CornerRowModel` formatter carries the display logic and is unit-tested; the SwiftUI view is a build gate.

**Files:**
- Create: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Views/CornerBreakdownView.swift`
- Modify: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Views/SessionMapView.swift` (add the section under the map)
- Test (create): `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/CornerRowModelTests.swift`

**Interfaces:**
- Consumes: `Corner`, `CornerBest`, published VM surface + `perCornerDeltas()`.
- Produces:
  ```swift
  struct CornerRowModel: Equatable {
    let title: String; let minSpeedText: String; let bestText: String
    let radiusText: String; let deltaText: String; let underResolved: Bool
    static func make(corner: Corner, best: CornerBest?, delta: Double?) -> CornerRowModel
  }
  struct CornerBreakdownView: View { init(viewModel: SessionAnalysisViewModel) }
  ```

- [ ] **Step 1: Write the failing test** `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/CornerRowModelTests.swift`:

```swift
// CornerRowModelTests.swift
// LapCoachAI (SP3a) — corner-breakdown row formatting.

import Testing
@testable import lapCoachAi

@Suite struct CornerRowModelTests {

    private func corner(index: Int, side: CornerSide, radius: Double?, res: CornerResolution) -> Corner {
        Corner(index: index, side: side, entryS: 0, apexS: 10, exitS: 20, apexRadius: radius,
               minSpeed: 18, minSpeedS: 10, radiusConfidence: .ok, resolution: res)
    }

    @Test func resolvedCornerShowsRadiusSpeedAndSignedDelta() {
        let m = CornerRowModel.make(corner: corner(index: 0, side: .right, radius: 42, res: .ok),
                                    best: CornerBest(cornerIndex: 0, bestMinSpeed: 22, bestMinSpeedLap: 3,
                                                     fastestTime: 2.1, fastestTimeLap: 3),
                                    delta: 0.25)
        #expect(m.title == "Turn 1 R")
        #expect(m.minSpeedText == "65 km/h")           // 18 m/s → 64.8 → 65
        #expect(m.bestText == "79 km/h (L3)")          // 22 m/s → 79.2 → 79
        #expect(m.radiusText == "R42 m")
        #expect(m.deltaText == "+0.25s")
        #expect(m.underResolved == false)
    }

    @Test func underResolvedCornerHidesRadius() {
        let m = CornerRowModel.make(corner: corner(index: 1, side: .left, radius: nil, res: .insufficient),
                                    best: nil, delta: nil)
        #expect(m.title == "Turn 2 L")
        #expect(m.radiusText == "—")
        #expect(m.deltaText == "—")
        #expect(m.underResolved == true)
    }
}
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/CornerRowModelTests`
Expected: FAIL — `CornerRowModel` undefined.

- [ ] **Step 3: Create `CornerBreakdownView.swift`**

```swift
// CornerBreakdownView.swift
// LapCoachAI (SP3a) — corner-by-corner breakdown table under the Session Map. The pure
// CornerRowModel carries all formatting (unit-tested); the View just lays rows out. Spec §6.

import SwiftUI

struct CornerRowModel: Equatable {
    let title: String
    let minSpeedText: String
    let bestText: String
    let radiusText: String
    let deltaText: String
    let underResolved: Bool

    static func make(corner: Corner, best: CornerBest?, delta: Double?) -> CornerRowModel {
        let sideLabel = corner.side == .right ? "R" : "L"
        let minKmh = Int((corner.minSpeed * 3.6).rounded())
        let bestText: String
        if let best, best.bestMinSpeedLap >= 0 {
            bestText = "\(Int((best.bestMinSpeed * 3.6).rounded())) km/h (L\(best.bestMinSpeedLap))"
        } else {
            bestText = "—"
        }
        let radiusText: String = {
            guard corner.resolution == .ok, let r = corner.apexRadius else { return "—" }
            let suffix = corner.radiusConfidence == .low ? " ?" : ""
            return "R\(Int(r.rounded())) m\(suffix)"
        }()
        let deltaText: String = {
            guard let d = delta else { return "—" }
            return String(format: "%+.2fs", d)
        }()
        return CornerRowModel(title: "Turn \(corner.index + 1) \(sideLabel)",
                              minSpeedText: "\(minKmh) km/h",
                              bestText: bestText, radiusText: radiusText,
                              deltaText: deltaText, underResolved: corner.resolution != .ok)
    }
}

struct CornerBreakdownView: View {
    @ObservedObject var viewModel: SessionAnalysisViewModel

    init(viewModel: SessionAnalysisViewModel) { self.viewModel = viewModel }

    private var rows: [CornerRowModel] {
        let deltas = viewModel.perCornerDeltas()
        return viewModel.corners.enumerated().map { (i, corner) in
            CornerRowModel.make(corner: corner,
                                best: viewModel.cornerBests.first { $0.cornerIndex == corner.index },
                                delta: i < deltas.count ? deltas[i] : nil)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("CORNERS").font(.caption2).foregroundStyle(.secondary)
            if rows.isEmpty {
                Text("No corners detected").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack {
                        Text(row.title).frame(width: 84, alignment: .leading)
                        Text(row.minSpeedText).frame(maxWidth: .infinity, alignment: .trailing)
                        Text(row.radiusText).frame(width: 72, alignment: .trailing)
                            .foregroundStyle(row.underResolved ? .secondary : .primary)
                        Text(row.deltaText).frame(width: 64, alignment: .trailing)
                            .foregroundStyle(row.deltaText.hasPrefix("+") ? Color.red : Color.green)
                    }
                    .font(.caption.monospacedDigit())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
```

- [ ] **Step 4: Wire it into `SessionMapView`.** In `SessionMapContentView.readyContent(_:)`, add the breakdown after the `sectorTable` line inside the `VStack`:

```swift
                CornerBreakdownView(viewModel: viewModel)
```

- [ ] **Step 5: Run the formatter suite + whole-app build gate**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/CornerRowModelTests`
Then: `xcodebuild build -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'`
Expected: test PASS; build SUCCEEDED.

- [ ] **Step 6: Commit**

```bash
git add lapCoachAi/Views/CornerBreakdownView.swift lapCoachAi/Views/SessionMapView.swift lapCoachAiTests/CornerRowModelTests.swift
git commit  # message: "feat(analysis): CornerBreakdownView — corner table under the Session Map"
```

---

### Task 8: Delta strip — Δt-vs-distance synced to the replay head

Add a delta strip below the map: a Swift Charts line of `Δt(s)` (gain green / loss red) with a vertical rule tracking the replay head's station. A pure `DeltaSeries` builder converts `LapDelta` + the replay head's `s` into plottable points and the current readout; the chart itself is a build gate.

**Files:**
- Create: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Views/DeltaStripChart.swift`
- Modify: `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Views/SessionMapView.swift` (add the strip)
- Test (create): `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/DeltaSeriesTests.swift`

**Interfaces:**
- Consumes: `LapDelta` (Task 4), `AlongTrack` (Task 2 — head-station lookup), the VM's `lapDelta`, `ReplayController` (SP2, exposes `current` = `(coordinate, speed, sector)`), the selected lap's projected fixes.
- Produces:
  ```swift
  struct DeltaPoint: Equatable { let s: Double; let dt: Double }
  enum DeltaSeries {
    static func points(_ delta: LapDelta) -> [DeltaPoint]
    static func readout(_ delta: LapDelta, atStation s: Double) -> String   // e.g. "+0.31s" / "-0.12s" / "—"
  }
  struct DeltaStripChart: View { init(delta: LapDelta?, headStation: Double?) }
  ```

- [ ] **Step 1: Write the failing test** `/Users/hassan/Developer/lapCoachAi/lapCoachAiTests/DeltaSeriesTests.swift`:

```swift
// DeltaSeriesTests.swift
// LapCoachAI (SP3a) — delta-strip series + readout formatting.

import Testing
@testable import lapCoachAi

@Suite struct DeltaSeriesTests {

    private func delta() -> LapDelta {
        LapDelta(grid: [0, 1, 2, 3], dt: [0, 0.1, 0.2, 0.3], crossTrack: [0, 0, 0, 0],
                 sectorDeltas: [0.3, nil, nil], sectorResiduals: [0.0])
    }

    @Test func pointsMirrorTheGrid() {
        let pts = DeltaSeries.points(delta())
        #expect(pts.count == 4)
        #expect(pts[3] == DeltaPoint(s: 3, dt: 0.3))
    }

    @Test func readoutInterpolatesAndSignsTheHeadStation() {
        #expect(DeltaSeries.readout(delta(), atStation: 1.5) == "+0.15s")
        #expect(DeltaSeries.readout(LapDelta(grid: [], dt: [], crossTrack: [],
                                             sectorDeltas: [], sectorResiduals: []), atStation: 1) == "—")
    }

    @Test func negativeDeltaReadsAsGain() {
        let d = LapDelta(grid: [0, 1], dt: [0, -0.2], crossTrack: [0, 0],
                         sectorDeltas: [], sectorResiduals: [])
        #expect(DeltaSeries.readout(d, atStation: 1) == "-0.20s")
    }
}
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/DeltaSeriesTests`
Expected: FAIL — `DeltaSeries` undefined.

- [ ] **Step 3: Create `DeltaStripChart.swift`**

```swift
// DeltaStripChart.swift
// LapCoachAI (SP3a) — Δt-vs-distance strip synced to the replay head. DeltaSeries (pure) builds
// the points + readout; the chart draws them with a head rule. Spec §6 (DeltaOverlay).

import SwiftUI
import Charts

struct DeltaPoint: Equatable { let s: Double; let dt: Double }

enum DeltaSeries {
    static func points(_ delta: LapDelta) -> [DeltaPoint] {
        zip(delta.grid, delta.dt).map { DeltaPoint(s: $0, dt: $1) }
    }

    /// Signed running delta at the head's station, e.g. "+0.31s" (losing) / "-0.12s" (gaining) / "—".
    static func readout(_ delta: LapDelta, atStation s: Double) -> String {
        guard let first = delta.grid.first, let last = delta.grid.last, !delta.dt.isEmpty else { return "—" }
        let clamped = min(max(s, first), last)
        var value = delta.dt.last ?? 0
        if clamped <= first { value = delta.dt.first ?? 0 }
        else {
            for i in 1..<delta.grid.count where delta.grid[i] >= clamped {
                let f = (clamped - delta.grid[i - 1]) / (delta.grid[i] - delta.grid[i - 1])
                value = delta.dt[i - 1] + (delta.dt[i] - delta.dt[i - 1]) * f
                break
            }
        }
        return String(format: "%+.2fs", value)
    }
}

struct DeltaStripChart: View {
    let delta: LapDelta?
    let headStation: Double?

    init(delta: LapDelta?, headStation: Double?) {
        self.delta = delta
        self.headStation = headStation
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("DELTA vs BEST").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                if let delta, let s = headStation {
                    Text(DeltaSeries.readout(delta, atStation: s))
                        .font(.caption.monospacedDigit().bold())
                        .foregroundStyle(DeltaSeries.readout(delta, atStation: s).hasPrefix("-") ? Color.green : Color.red)
                }
            }
            if let delta, !delta.grid.isEmpty {
                Chart {
                    ForEach(DeltaSeries.points(delta), id: \.s) { p in
                        LineMark(x: .value("Distance", p.s), y: .value("Delta", p.dt))
                            .foregroundStyle(p.dt <= 0 ? Color.green : Color.red)
                    }
                    RuleMark(y: .value("Zero", 0)).foregroundStyle(.secondary.opacity(0.4))
                    if let s = headStation {
                        RuleMark(x: .value("Head", s)).foregroundStyle(.primary.opacity(0.5))
                    }
                }
                .frame(height: 90)
            } else {
                Text("Select another lap to compare").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
```

- [ ] **Step 4: Wire it into `SessionMapView`.** SP3a needs the replay head's *station*. In `SessionMapContentView`, compute it from the replay head coordinate by projecting onto the VM's centerline is overkill; instead the VM already projects the selected lap — expose the head station via the replay time. Add this computed helper inside `SessionMapContentView`:

```swift
    /// The replay head's along-track station: interpolate the selected lap's projected fixes at
    /// the head's session-time. Nil when there is no delta to plot against.
    private var headStation: Double? {
        guard viewModel.lapDelta != nil else { return nil }
        return viewModel.headStation(atSessionTime: replay.t)
    }
```

Then add the strip in `readyContent(_:)` right after the `CornerBreakdownView(viewModel: viewModel)` line:

```swift
                DeltaStripChart(delta: viewModel.lapDelta, headStation: headStation)
```

And add this method to `SessionAnalysisViewModel` (below `perCornerDeltas()`), so the view does not re-project:

```swift
    /// Along-track station of the selected lap at a session-time (for the delta head rule).
    func headStation(atSessionTime t: SessionTime) -> Double? {
        guard let sel = selectedLapNumber, let fixes = projectedByLap[sel], let first = fixes.first else { return nil }
        if t <= first.t { return first.s }
        if let last = fixes.last, t >= last.t { return last.s }
        for i in 1..<fixes.count where fixes[i].t >= t {
            let a = fixes[i - 1], b = fixes[i]
            let span = b.t - a.t
            let f = span > 0 ? (t - a.t) / span : 0
            return a.s + (b.s - a.s) * f
        }
        return fixes.last?.s
    }
```

- [ ] **Step 5: Run the series suite + whole-app build gate**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/DeltaSeriesTests`
Then: `xcodebuild build -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'`
Expected: test PASS; build SUCCEEDED.

- [ ] **Step 6: Run the full SP3a + regression sweep**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'`
Expected: PASS — all SP1+SP2 suites plus the six new SP3a suites (`AlongTrackCumulativeTests`, `AlongTrackProjectionTests`, `CornerDetectorTests`, `LapDeltaTests`, `CornerOwnBestTests`, `SessionAnalysisCornerTests`, `CornerRowModelTests`, `DeltaSeriesTests`) green.

- [ ] **Step 7: Commit**

```bash
git add lapCoachAi/Views/DeltaStripChart.swift lapCoachAi/Views/SessionMapView.swift lapCoachAi/ViewModels/SessionAnalysisViewModel.swift lapCoachAiTests/DeltaSeriesTests.swift
git commit  # message: "feat(analysis): DeltaStripChart — Δt-vs-distance strip synced to the replay head"
```

---

## Manual verification checklist (device / visual — cannot be unit-asserted)

After Task 8, on a real device with a real recorded session (SP3a's first genuine on-track data):
- [ ] Corner count and placement look right on the satellite map (turns land where the track turns).
- [ ] Per-corner min-speed and radius read plausibly; under-resolved corners show "—", not a wrong number.
- [ ] The delta strip's sign convention is right (behind = +/red, ahead = −/green) and the head rule tracks the replay dot.
- [ ] Per-sector deltas in the strip reconcile with the SP2 sector-time table (they share `SectorTimingEngine`).
- [ ] The physics "optimum" is absent everywhere (reserved for SP3b) — only your-own-best is shown.

## Success criteria (from spec §12)

- Finalized session → Session Map gains a corner-by-corner breakdown (min-speed, radius or "—", delta vs best).
- Continuous Δt-vs-distance renders and stays synced to the replay head; **measured** per-sector deltas sum to the lap-time difference; per-corner deltas decompose corner spans (with the straight remainder making up the sector total) and do NOT individually sum to the lap time; the continuous shape reconciles to the measured sector deltas within a reported residual.
- Your-own-best per corner shows best min-speed + source lap; the composite reads correctly.
- Everything degrades honestly (under-resolved corners, single-lap sessions, divergent lines); every number is measured; the physics "optimum" is visibly absent (SP3b).
