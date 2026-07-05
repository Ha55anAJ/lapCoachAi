# Sub-project 3b — Analysis Engine: IMU Layer (Design Spec)

**Status:** Draft (adversarially reviewed) · **Date:** 2026-07-05 · **Depends on:** SP1 (recording), SP2 (track model), SP3a (GPS analysis), all complete.

## 1. Thesis

Turn the stored **100 Hz IMU** into the physics a driver reasons about: **vehicle longitudinal
(braking/accel) and lateral (cornering) G**, **where braking begins** for each corner, and a
**data-calibrated traction-circle "optimum"** — the grip limit *your own vehicle* actually reached — so
we can finally show *how much grip you used vs how much you had.* This completes the dual reference
promised in SP3 (your-own-best from SP3a **and** the physics optimum) and the braking-point analysis from
the product vision.

**Grounded in real data.** A real recorded ride (40,500 motion samples, decoded off-device) confirmed the
inputs are usable: **attitude quaternion norm ≈ 1.000 on every sample** (orientation is well-formed),
`userAccel` ~0.2 g typical / 0.5 g p95 with only 0.05 % near the ±32 g clip ceiling (clean, no clipping),
and real rotation-rate dynamics.

**Two honesty boundaries this design commits to:**
- **Rigid coupling, not just any orientation.** The math is valid only when the phone is *rigidly coupled
  to the chassis* (mounted, not handled or loose). Orientation is free; coupling is required. We do not
  assume it — we **test** it at runtime (§4.3, §5.6) and degrade when it fails.
- **Flat chassis on flat ground.** `latG` assumes the vehicle's yaw axis is ≈ parallel to gravity. This
  holds for a car/kart on flat tarmac; it is **wrong on banked corners and on a leaning bike**. So the
  bike ride validated the *pipeline* (valid quaternion, clean accel), **not** the `latG` magnitude. The
  physical sign-off comes from a **rigidly-mounted car/kart on flat ground**.

## 2. Goals & non-goals

**Goals (SP3b) — compute and show, never prescribe**
- **Vehicle G:** per-timestamp longitudinal and lateral acceleration, robust to phone *orientation* and to
  the yaw drift of a magnetometer-free attitude estimate, with an explicit confidence flag.
- **Braking analysis:** per corner, the **deceleration-onset** station, peak deceleration, and brake
  duration — honestly "deceleration onset," since we measure net longitudinal G, not the pedal.
- **Traction optimum:** a per-session grip envelope fit from your own combined-G cloud, and per-corner
  **grip used vs grip left** — the *number*, shown. (The imperative interpretation — "so brake later /
  carry more speed" — is **SP4**, not SP3b.)
- **Integration:** extend SP3a's corner breakdown with entry/apex/exit G, braking markers, a per-corner G
  trace, and a G-G traction diagram.

**Non-goals (deferred)**
- Coaching prescriptions / recommendations / next-session enforcement → **SP4.**
- Video → **SP5.**
- External tyre/vehicle friction database — the optimum is calibrated from your own data, never a library value.
- Absolute heading / magnetometer fusion — deliberately avoided (§4.2).
- Quantitative traction on banked tracks / leaning vehicles — out of scope (flat-chassis assumption, §1).
- Persisting derived series — recomputed from the immutable `.lct` on demand (§9).

## 3. What SP3b consumes (frozen SP1/SP2/SP3a interfaces — verified present)

- **SP1 telemetry:** `TelemetryReader.motionSamples(in: ClosedRange<SessionTime>) -> [MotionSample]`
  (~100 Hz, TelemetryReader.swift:62). `MotionSample { t: SessionTime; userAccel: SIMD3<Float> (g, gravity
  removed, DEVICE frame); rotationRate: SIMD3<Float> (rad/s, device frame); attitude: SIMD4<Float>
  quaternion lane0=w,x,y,z, reference `.xArbitraryZVertical` — Z aligned to gravity (up), yaw arbitrary and
  slowly drifting }`. Plus `gpsSamples(in:)` (speed m/s Doppler, **<0 = invalid**; course deg, <0 invalid).
- **SP3a:** `AlongTrack` (station + `projectLap` → `ProjectedFix{s,t,speed,crossTrack}`), `Corner
  {entryS,apexS,exitS,side,apexRadius: Double?,minSpeed,minSpeedS,resolution,…}` (`apexRadius` is `1/maxκ`
  m, **nil when under-resolved** — SP3b must handle nil). `SessionAnalysisViewModel` already loads per-lap
  GPS (`gpsByLap`), the reference centerline, corners on the common station, and `projectedByLap`.
- **SP2:** `SessionMapView` / `TrackMapView` (to add braking markers + the G overlay).
- **Integration note:** `SessionAnalysisViewModel.load()` opens its `TelemetryReader` as a *local* (not a
  stored property). SP3b therefore reads motion **inside `load()`** into a new `motionByLap: [Int:
  [MotionSample]]` (alongside `gpsByLap`, one reader open) rather than reopening later. **Course** for the
  frame math comes from `gpsByLap` (`GPSSample.course`), not from `ProjectedFix` (which has no course).

## 4. Confirmed design decisions

1. **The G's are two GPS+gyro scalars, not a recovered vehicle frame.** We do **not** rotate `userAccel`
   through the (drifting) horizontal attitude. `lonG` is a GPS-speed quantity; `latG` is a speed×gyro
   quantity. The full device→vehicle forward-axis recovery (mount auto-calibration) is a deferred
   refinement (§11), not the baseline.
2. **From the quaternion, take only the gravity/vertical axis — and take it *slowly*.** Yaw is arbitrary
   and drifts, so we never use the horizontal attitude. Even the gravity direction can *tilt* transiently
   under sustained lateral G (CoreMotion mistaking steady lateral accel for a lean — the tilt-leak; note
   that quaternion norm ≈ 1 proves well-formedness, **not** tilt accuracy under G). A rigidly-mounted phone
   on flat ground has a **near-constant** device→gravity direction, so `ĝ` is estimated as a
   **low-passed / long-window** gravity direction (τ ≈ several seconds), rejecting the transient leak while
   tracking slow vehicle pitch/roll.
3. **Rigid coupling is verified, not assumed.** `latG` from the gyro (`v·ω_vert`) and `latG` from GPS
   curvature (`v²·κ`, SP3a) are two *independent* estimates of the same quantity. Where SP3a gives a
   resolved corner curvature, their **agreement is the coupling/flat-ground gate**: sustained disagreement
   beyond a noise band ⇒ the phone is not rigidly coupled (handled/loose) **or** the corner is banked/lean
   ⇒ that span's G's are flagged **low-confidence** and excluded from the traction fit, not shown as truth.
4. **Longitudinal G from GPS Doppler speed:** `lonG = (d(v_gps)/dt)/9.81` — drift-free ground truth.
   `v_gps < 0` (invalid) samples are **gaps** (dropped, never differenced through, §5.2). The IMU
   *sharpens* it (100 Hz) only in low-yaw, straight-line zones where horizontal accel ≈ longitudinal, via a
   complementary blend with a named crossover threshold; elsewhere GPS is the anchor.
5. **Lateral G from speed × yaw-rate-about-gravity:** `latG = (v_gps · ω_vert)/9.81`, `ω_vert =
   rotationRate · ĝ` — centripetal, 100 Hz, signed by turn direction, needing **no absolute yaw**. Valid
   under the flat-chassis assumption (§1); the §4.3 cross-check flags where it isn't.
6. **Traction optimum is data-calibrated per session** from the *combined* (lonG,latG) cloud boundary
   (§5.5), not per-axis maxima. Dual reference = SP3a own-best **+** this physics limit, on flat tracks.

## 5. Domain design

### 5.1 Motion access & alignment (`MotionSlice`, pure)
- Per analyzable lap, the samples from `motionSamples(in: lapStart...lapEnd)`, aligned by interpolation on
  `SessionTime` to (a) the lap's GPS speed & **course** (from `gpsByLap`) and (b) the SP3a common station
  (via `projectLap`). Produces `[Aligned { t, s, motion, vGps, courseValid }]`.
- `gravityUnit(_ attitude:) -> SIMD3<Float>`: world-down expressed in the device frame (rotate world −Z by
  the conjugate attitude). `smoothedGravity([MotionSample], tau) -> [SIMD3<Float>]`: the low-passed ĝ per
  sample (§4.2), the value actually used downstream.

### 5.2 Vehicle dynamics (`VehicleDynamics`, pure)
Per-sample series `Dyn { t, s, lonG, latG, combinedG, vertG, confidence }` (g). Constants named at the
top of the unit: `straightYawThreshold` (|latG| below which the IMU longitudinal sharpen applies),
`blendTau`, `gravityTau`, `lowpassTau ≈ 0.1 s`, `minValidSpeedRun`.
- **`vertG`** = `userAccel · ĝ` (bump channel; **not** in combinedG).
- **Horizontal accel** = `userAccel − vertG·ĝ`; magnitude `|a_h|`.
- **`ω_vert`** = `rotationRate · ĝ` → **`latG = (v_gps · ω_vert)/9.81`**, signed by `ω_vert`.
- **`lonG`**: baseline `(d(v_gps)/dt)/9.81`. **Invalid-speed handling:** any `v_gps < 0` sample is a gap —
  the derivative is never taken across a gap (no −1 differenced in), and stations without a `minValidSpeedRun`
  of valid speed on both sides get `lonG = nil`, `confidence = .low`. Where `|latG| < straightYawThreshold`
  (near-straight), blend in the 100 Hz `|a_h|` (signed by the GPS derivative) via the complementary filter
  to sharpen braking onset; in the trail-braking zone (`|latG|` large) fall back to the GPS derivative
  (the honest, drift-free value). Light low-pass (`lowpassTau`) on lonG/latG rejects the pothole transients.
- **`combinedG`** = `√(lonG² + latG²)` (horizontal only; nil where lonG nil).
- **`confidence`** per sample = `.low` when speed invalid nearby **or** the §4.3 cross-check fails on this
  span, else `.ok`.

### 5.3 Braking analysis (`BrakingDetector`, pure)
Input: the `Dyn` series on the station + SP3a `Corner`s.
- Per corner, search the approach zone for the **deceleration-onset station**: `lonG` crosses below
  `brakeOnsetG` and *stays* braking into the corner, with **hysteresis** that tolerates a brief positive
  excursion (throttle-blend at apex during trail-braking) so a legitimate brake isn't split. `brakeOnsetG`
  is **per-session-relative** (a fraction of the session's peak decel), not a fixed −0.15 g, so it scales
  from a kart to a road car.
- Reports `Braking { cornerIndex, onsetS, peakDecelG, peakDecelS, brakeDurationS, confidence }`. Labeled
  "deceleration onset," not "brake point."
- No clear braking (constant-speed kink), low-confidence span, or a coverage gap over the braking zone →
  `nil` braking, flagged, not faked.

### 5.4 Coupling / flat-ground gate (`CouplingCheck`, pure)
For each corner with a resolved SP3a `apexRadius` (nil radius → skip), compare `latG` (gyro, v·ω_vert) with
`latG_gps = (v² / apexRadius)/9.81` at the apex. `|Δ|` beyond a noise band over enough corners ⇒ the phone
is not rigidly coupled or the track is banked/lean ⇒ mark the session (or span) **low-confidence**; the G's
are still shown but badged, and excluded from the traction fit. This is the §4.3 invariant made concrete
and is a §12 success criterion (the two estimates must agree on clean data).

### 5.5 Traction envelope (`TractionEnvelope`, pure)
- Fit the grip limit from the **outer boundary of the combined (lonG,latG) cloud**: bin samples by G
  *direction* (angle of `(lonG,latG)`), take a robust high percentile of magnitude per angle bin, and fit a
  smooth closed envelope through the bin maxima — so pure-lon and pure-lat limits and the *combined*
  (trail-brake) boundary all come from real co-occurring samples, not from multiplying independent axis
  maxima.
- **Directional-coverage requirement:** trust the envelope only when the cloud spans enough directions
  (braking, cornering, and combined quadrants) with enough samples. A cloud **dominated by one corner /
  one direction** → degraded state (§8): no envelope, grip-usage suppressed; own-best (SP3a) still stands.
- `gripUsage(lonG, latG)` = radial fraction to the envelope boundary in that direction (1.0 = at limit).
- Only samples with `confidence == .ok` (coupled, flat, valid speed) feed the fit.

### 5.6 Per-corner rollup (`CornerDynamics`, pure)
Per `Corner`: entry/apex/exit `lonG` & `latG`, `peakLatG`, `Braking`, and — at the corner's **limiting
phase, defined as the peak-`combinedG` station within the corner span** — `peakGripUsage` and
`gripLeft = 1 − peakGripUsage`, each carrying the span `confidence`. **Coverage** is defined over the
peak-load region: a motion gap spanning the peak (not just endpoints present) → the corner's G's are
flagged, not silently understated.

## 6. Component decomposition

| Unit | Kind | Responsibility |
|---|---|---|
| `MotionSlice` | pure | per-lap motion access + smoothed gravity + station/speed/course alignment |
| `VehicleDynamics` | pure | IMU + GPS → per-sample `(lonG, latG, combinedG, vertG, confidence)`; invalid-speed gaps |
| `CouplingCheck` | pure | v·ω vs v²·κ agreement → coupling/flat-ground confidence |
| `BrakingDetector` | pure | deceleration-onset / peak / duration per corner (per-session threshold + hysteresis) |
| `TractionEnvelope` | pure | combined-cloud directional boundary + coverage gate + grip usage/left |
| `CornerDynamics` | pure | per-corner rollup at the peak-combinedG limiting phase |
| `SessionAnalysisViewModel` (extend) | @MainActor | read motion per lap in load(); compute dynamics; attach to corners; degraded states |
| `TractionCircleView` / G-trace | SwiftUI | G-G traction diagram + per-corner G trace |
| `SessionMapView` (extend) | SwiftUI | braking-onset markers + G shading on the line |

## 7. Data flow

`SessionAnalysisViewModel.load()` (already resolves corners on the station) additionally reads
`motionSamples(in:)` per analyzable lap into `motionByLap` → `MotionSlice` aligns → `VehicleDynamics` (with
`CouplingCheck` confidence) → `BrakingDetector` + `TractionEnvelope` (session cloud, confident samples
only) → `CornerDynamics` per corner → published to the breakdown view, G trace, and map overlay.

## 8. Error handling & edge cases

- **No motion chunks / legacy session:** SP3b section absent; SP3a (GPS) analysis still shows.
- **Invalid GPS speed (`v_gps < 0`):** treated as gaps — never differenced through (no phantom decel), the
  affected stations get nil G's + low-confidence; a minimum valid-speed run is required before computing G.
- **Not rigidly mounted (handled/loose phone):** the §5.4 coupling check fails (gyro `latG` disagrees with
  GPS `v²·κ`) → session/span low-confidence, G's badged, excluded from the traction fit.
- **Banked corner / leaning vehicle:** same coupling check flags it (turn axis not ∥ gravity); quantitative
  traction is scoped to flat tracks (§1). The bike's `latG` magnitude is explicitly not trusted.
- **Gradient / crest:** road normal ≠ gravity, so the vertG/latG split is slightly off even rigidly mounted
  — minor, noted; the low-pass ĝ and coupling check bound it.
- **Sparse / gappy motion, gap over the peak:** coverage defined on the peak-load region (§5.6); a gap over
  the braking/apex peak → flagged, braking `nil`.
- **Stationary / very low speed:** `latG = v·ω → 0` (correct); braking search ignores sub-walking speed.
- **Bumps / transients:** to the vertical channel + low-pass; never cornering load.
- **Non-diverse traction cloud (one dominant corner/direction):** no envelope, grip-usage suppressed,
  flagged; own-best (SP3a) remains the reference.

## 9. Data & persistence

Ephemeral — all SP3b outputs recomputed from the immutable `.lct` on load (mirrors SP2/SP3a). **No new
SwiftData entities.** If recompute proves slow, a nukeable in-memory cache keyed by session id is the only
addition (not persisted).

## 10. Testing strategy

- **Pure units** with synthetic motion+GPS:
  - `VehicleDynamics`: constant-radius corner at constant speed → `latG ≈ v²/R/9.81`; straight-line brake
    (known decel) → `lonG` matches `d(v)/dt`; **invalid-speed test** — a stream with interleaved `v=−1`
    samples asserts no phantom braking onset and nil/low-confidence G at the gaps; **trail-braking test** —
    a decel ramp overlaid on a corner asserts `lonG` tracks `d(v)/dt` (not `|a_h|`) through the combined
    phase, with correct sign when the GPS derivative is small.
  - `MotionSlice`: `gravityUnit` from a known attitude; `smoothedGravity` rejects an injected transient
    tilt while tracking a slow pitch; station/speed/course alignment. (The synthetic-quaternion case tests
    gravity extraction + `v·ω`, not a full-frame rotation — since only ĝ is used, that is the intended
    coverage.)
  - `CouplingCheck`: matched `v·ω` and `v²·κ` → `.ok`; injected disagreement → `.low`.
  - `BrakingDetector`: decel ramp into a corner → onset at the expected station, correct peak/duration; a
    brief positive throttle-blend excursion does not split the brake; constant-speed kink → `nil`.
  - `TractionEnvelope`: an asymmetric cloud dominated by one corner → the fit is **not** set by that single
    cluster and coverage-gating suppresses an untrustworthy fit; a diverse cloud with known lon/lat/combined
    limits → the envelope recovers them and `gripUsage` = 1.0 on the boundary, < 1 inside, including a
    trail-brake (combined) point.
- **`SessionAnalysisViewModel`:** in-memory `ModelContainer` + a synthetic multi-lap `.lct` carrying
  motion, asserting per-corner G, braking, grip usage, the coupling confidence, and the motion-absent /
  low-confidence degraded states.
- **Views / overlay:** device + visual verification (manual checklist); pure series builders unit-tested,
  diagrams a build gate.

## 11. Risks & open choices

- **Longitudinal sharpening blend** (§5.2): the GPS-anchor + IMU-in-straights complementary filter is the
  honest baseline. Optional refinement — **auto-calibrating the mount** from a clean straight-line brake
  event (fixes the device→vehicle forward axis → full-rate device-frame resolution, including trail-brake
  longitudinal). Deferred; adds a calibration failure mode. Revisit after car data.
- **Coupling-check sensitivity:** the noise band on `|v·ω − v²·κ|` trades false "uncoupled" flags against
  missed loose-phone rides; tune on the car session.
- **1 Hz GPS longitudinal resolution:** where the IMU sharpen can't apply (trail-braking), braking-onset is
  GPS-bounded (a few tenths); surfaced honestly.
- **Fold-into vs sibling view model:** extend `SessionAnalysisViewModel` (reuses its open reader + corners)
  unless the file grows unwieldy, then split a `CornerAnalysisViewModel`.

## 12. Success criteria

- Open a finalized session with motion on a **rigidly-mounted car/kart** → the corner breakdown gains
  per-corner entry/apex/exit longitudinal & lateral G, peak lateral G, a **deceleration-onset** marker, and
  **grip used / grip left** — each badged with confidence.
- **The coupling cross-check passes on clean data:** gyro `latG` (`v·ω_vert`) and GPS `latG` (`v²·κ`) agree
  within the noise band on well-resolved corners; where they don't, the span is visibly low-confidence.
- A **G-G traction diagram** renders the session's cloud with the fitted grip envelope; grip usage reads
  ≈ 1.0 in the hardest corner/brake and the fit is not hijacked by a single dominant corner.
- Longitudinal G reconciles with the GPS speed trace (drift-free); no phantom braking from invalid-speed
  samples.
- Everything degrades honestly (no motion, invalid speed, not-mounted, banked/lean, sparse coverage,
  non-diverse cloud); every number is measured or calibrated from the driver's own data — nothing external,
  nothing prescribed (recommendations are SP4).
- The dual reference is complete on flat tracks: your-own-best (SP3a) **and** the physics optimum (this
  traction circle).
