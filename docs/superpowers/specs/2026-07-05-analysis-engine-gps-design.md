# Sub-project 3a — Analysis Engine: GPS Layer (Design Spec)

**Status:** Draft for review · **Date:** 2026-07-05 · **Depends on:** SP1 (recording foundation) + SP2 (track model + visualization), both complete.

## 1. Thesis

Turn a session's stored GPS trace into the **corner-and-comparison analysis** a driver actually reasons
with: where the corners are, how much time each one costs you against a reference lap, and where your own
best laps show you can do better. Everything here is derived from ~1 Hz GPS (position, Doppler speed,
course) and is therefore **correct and fully unit-testable now** — no IMU, no physics model, no
device-gated numbers.

This is **SP3a**. The IMU-derived layer (vehicle-frame longitudinal/lateral G, deceleration-onset
detection, the traction-circle theoretical optimum) is **SP3b**, a separate spec whose *correctness* is
gated on a real on-device recording. Splitting on that device-validation boundary is deliberate: SP3a
ships on green CI and is the thing that finally gets a real lap recorded, which is exactly SP3b's
validation input.

## 2. Goals & non-goals

**Goals (SP3a)**
- **Corner detection** — segment each lap into corners (entry / apex / exit) with side, apex radius, and
  minimum corner speed, from GPS heading-curvature and speed.
- **Lap-vs-lap delta** — the continuous cumulative time delta between a lap and a reference lap
  (the SP2-deferred feature), computed the VBOX/MoTeC way from Doppler speed on a common station, plus
  per-corner and per-sector time deltas.
- **Your-own-best per corner/sector** — extend SP2's ideal lap to per-corner: best min-speed and fastest
  through-corner time across your analyzable laps, and the composite "ideal corner set".
- A **corner-by-corner breakdown** screen and a **delta overlay** on the existing SP2 Session Map.

**Non-goals (deferred)**
- **Vehicle-frame G, deceleration-onset ("braking") detection, traction-circle optimum → SP3b.**
- **Coaching advice, "do this next time", enforcement, progress tracking → SP4.** SP3 *computes and
  shows*; SP4 *prescribes*.
- **Theoretical/physics reference (the "should-have" optimum) → SP3b.** SP3a's only reference is your
  own data (your-own-best); the dual reference completes when SP3b lands.
- Persisting derived analysis — recomputed from the immutable `.lct` on demand (§9).

## 3. What SP3a consumes (frozen SP1/SP2 interfaces — verified present)

- **SP1 telemetry:** `TelemetryReader(fileURL:) throws` → `allGPS()`, `gpsSamples(in: ClosedRange<SessionTime>)`.
  `GPSSample { t: SessionTime; latitude, longitude, altitude, speed (m/s, <0 invalid), speedAccuracy,
  course (deg 0..<360, <0 invalid), courseAccuracy, horizontalAccuracy, verticalAccuracy: Double }` (~1 Hz).
- **SP1 models:** `LapSession { lapData, trackId?, telemetryFileName?, state }`,
  `LapData { lapNumber, startT: Double?, endT: Double?, isComplete, isOutLap, lapTime }`.
- **SP2 analysis:** `GateGeometry.distanceMeters(latA:lonA:latB:lonB:)` (equirectangular, R=6_371_000),
  `GateGeometry.project(...)`; `PathSmoother.smooth([CLLocationCoordinate2D], subdivisions:)` (centripetal
  Catmull-Rom); `ReferenceLapSelector.select(laps:gpsByLap:minFixes:minDistanceMeters:) -> LapData?`
  (fastest analyzable lap); `SectorTimingEngine.sectorTimes(...)`, `IdealLapCalculator`, `LapSectorTimes`;
  `LapGeometryBuilder.build(...) -> RenderedLap` (raw+smoothed coords, `region`, `sample(atSessionTime:)`);
  `TrackStore.sectorGates(for:)`; `SessionAnalysisViewModel` (@MainActor; already loads a session's
  analyzable laps + per-lap GPS slices, resolves the reference lap and sector gates).
- **SP2 views:** `SessionMapView` / `TrackMapView` (the map to overlay the delta on),
  `SessionDetailView` entry point.
- **Reuse note:** `SectorGating` already contains a cumulative-along-track-distance loop; SP3a extracts
  that into a shared `AlongTrack` helper (§5.1) so the resampler, corner detector, and delta all share one
  definition of "distance along the lap."

## 4. Confirmed design decisions (from the reviewed design panel)

1. **Delta uses Doppler speed, not position:** `d(Δt)/ds = 1/v_cmp − 1/v_ref` integrated — robust to GPS
   position bias because speed is Doppler, not differentiated position (the VBOX/MoTeC *time-vs-reference-
   distance* method). This is an **approximation, not an identity**: integrating the comparison lap's speed
   over the *reference* station axis measures "time to traverse the reference's stations," which equals the
   comparison lap's own time only when both lines have equal length and heading. A wider/longer line through
   a corner is under-counted by a first-order `Δlength`/`cos θ` term (θ = angle between the car's heading and
   the centerline tangent), which on real data can reach tenths of a second — comparable to the per-corner
   deltas being surfaced. The continuous `Δt(s)` is therefore used for the live *shape* (where you are
   gaining/losing) and reconciled against measured gate times (decision 7); it is not asserted as the exact
   lap-time difference (§5.3, §12).
2. **Common station = the reference lap's centerline arc-length.** Both laps are projected onto the
   reference lap's smoothed path; "same station" then means "same place on track," not "same per-lap
   distance" (a per-lap distance axis drifts with line length and misattributes time to the wrong corner).
3. **Curvature from the GPS `course` field**, not from double-differentiating interpolated position
   (that is an interpolation artifact that rounds off apexes). Unwrapped, `courseAccuracy`-weighted.
4. **Apex = minimum corner speed** (robust to curvature noise); geometric apex (max |κ|) is secondary,
   used only when curvature SNR supports it. **Fallback:** when the min-speed *prominence* across the span
   (min-speed vs the span's entry/exit speeds) is below the speed noise floor — a flat/near-constant-speed
   kink taken without lifting, or a merged double-apex/ess where min-speed and max |κ| pick different bends —
   the apex falls back to the geometric apex (max |κ| station) rather than an entry/exit boundary artifact.
5. **Resolution honesty:** a corner spanning fewer than ~3 usable GPS course epochs is flagged
   `insufficientResolution` — min-speed is still reported, but curvature-derived radius is not.
6. **Reference lap = SP2's `ReferenceLapSelector`** (fastest analyzable lap). The default comparison
   reference is the **session best** lap; the reference *centerline* for the common station is the
   reference lap's smoothed path.
7. **Per-sector delta is authoritative from measured gate crossings, not from the integral.** SP2's
   `SectorTimingEngine` already yields each lap's real sector times from gate-line crossings; the per-sector
   delta is `their difference` (measured, exact, and — because the three sectors *tile the lap* — summing to
   the lap-time difference by construction). The integrated `Δt(s)` is the continuous *shape between* those
   anchored gate values; its value at each gate station is reconciled against the measured sector delta and
   the residual (the line-length/`cos θ` approximation error) is surfaced, not hidden.

## 5. Domain design

### 5.1 Shared along-track station (`AlongTrack`, pure)
- `cumulativeDistances(_ coords: [CLLocationCoordinate2D]) -> [Double]` — cumulative equirectangular metres
  (extracted from `SectorGating`; `SectorGating` is refactored to call it, its tests the regression gate).
- **Reference centerline** = `PathSmoother.smooth(referenceLapCoords)`; its cumulative distances are the
  station axis `s_ref`.
- `project(_ coord, course:, ontoCenterline: [CLLocationCoordinate2D], cumulative: [Double],
  nearPrevS:) -> (s: Double, crossTrack: Double)` — nearest point on the centerline (segment-wise),
  returning its arc-length `s` and the perpendicular cross-track distance (metres). This maps *any* lap's
  fixes onto the common `s_ref` axis and flags off-line laps (large cross-track). To stay on the right
  branch at track crossovers / hairpin returns (nearest-point alone is heading-blind), the search is
  **constrained to a forward `s`-window** around the previous fix's match (`nearPrevS`), sized to cover
  ≥ one sample step even when fixes are sparse (`≥ v·Δt`, i.e. up to ~60 m at speed), **and gated on
  heading agreement** — the candidate segment's tangent must agree with the fix `course` (reject a
  branch whose tangent points the wrong way). A fix whose window admits no heading-agreeing segment is
  flagged ambiguous rather than snapped to the wrong pass.
- **Start/finish seam:** `s_ref` is an open polyline `[0, L]` whose endpoints are the same physical point,
  and the reference path's first/last fixes need not coincide with the `startT`/`endT` gate crossings.
  Projection near the seam is taken **modulo `L`** (a fix just before S/F may match `s ≈ L`, just after
  `s ≈ 0`) with the forward window wrapping; the `Δt = 0` anchor is pinned to the gate crossing, and any
  disagreement between the geometry seam and the timing seam is carried as a flagged offset, not clamped
  into a flat pile of `s = 0`/`s = L` fixes.

### 5.2 Corner detection (`CornerDetector`, pure)
Input: the reference lap's fixes (heading, speed) on the `s_ref` axis.
- **Heading** per fix from `course` when valid (`course ≥ 0 && courseAccuracy ≤ ~15°`), else from the
  bearing of the surrounding smoothed segment. Unwrap to a continuous angle. A corner whose heading is
  substantially course-unusable (falls back to the smoothed-path bearing — the position-derived heading
  §4.3 warns rounds off apexes, and it fires precisely in slow tight hairpins) has its radius flagged
  **low-confidence**, distinct from `insufficientResolution`.
- **Curvature** `κ(s) = Δψ / Δs` between consecutive usable fixes, `courseAccuracy`-weighted. **Smooth
  then threshold on the along-track `s`-grid**, not per raw epoch, so the threshold test is resolution-
  independent (a short moving average over ~2 fixes ≈ a fixed `s`-window). Sign of `κ` = turn direction (L/R).
- **Corners** = spans where curvature holds above threshold with **hysteresis** (Schmitt trigger):
  *enter* a corner when `|κ| ≥ κ_min`, *exit* only when `|κ|` drops below `κ_min · 0.6`. This stops a
  sweeper whose κ flickers near the threshold from fragmenting into several "corners." Default
  `κ_min = 1/100 m⁻¹` (≈ radius ≤ 100 m) to include medium sweepers as well as tight corners; tunable, and
  by design very fast large-radius sweepers (R > ~100 m) may be under-counted (a deliberate floor, noted in
  §11, not a bug).
- **Merge** two detected spans into one corner when separated by **≤ 1–2 consecutive sub-threshold epochs**
  (expressed in epochs, since at 1 Hz one epoch already spans `v·Δt ≈ 15–60 m` — a metre-denominated merge
  gap could never fire). This links an ess / double-apex complex whose κ briefly crosses zero between bends
  into a single corner rather than two.
- Per corner → `Corner { index, side: .left/.right, entryS, apexS, exitS, apexRadius: Double?,
  minSpeed, minSpeedS, radiusConfidence: .ok/.low, resolution: .ok/.insufficient }`. **`apexS` = the
  station of minimum speed** inside the span (the primary apex, per decision 4, with the geometric-apex
  fallback). `apexRadius = 1/κ_apex` where **`κ_apex = max |κ|` within the span** (the tightest point) —
  reported only when `resolution == .ok` (≥3 usable epochs), else `nil`, and labelled as the tightest-radius
  station, which in a decreasing-/increasing-radius corner need not coincide with the min-speed `apexS`.

### 5.3 Lap-vs-lap delta (`LapDelta`, pure)
Input: a comparison lap + a reference lap, both as `(s, speed)` series on the shared `s_ref` axis (§5.1),
plus each lap's measured sector times from `SectorTimingEngine`.
- Resample both onto a common `s`-grid (`ds = 1 m`) by interpolating Doppler speed; drop grid points where
  either lap has no valid nearby speed.
- **Continuous shape:** `Δt(s) = ∫₀ˢ (1/v_cmp − 1/v_ref) ds'` (trapezoidal), anchored `Δt = 0` at the
  start/finish crossing. At `v ≤ ε` the integrand **holds its last valid value** rather than being skipped,
  so the running integral stays additive (skipping removes integrand mass and under-reports a nearly-stopped
  spin/off lap — exactly where a large delta is expected). This is the VBOX *approximation* of decision 1,
  not the exact lap-time difference.
- **Authoritative per-sector delta** = the difference of the two laps' **measured** `SectorTimingEngine`
  gate-crossing times. Because the three sectors tile the lap, these sum to the lap-time difference by
  construction — this is the one "sums to total" invariant SP3a asserts. The continuous `Δt(s)` at each
  gate station is **reconciled** against the measured sector delta; the residual (the line-length/`cos θ`
  error of decision 1) is reported as a confidence band on the shape, not silently absorbed.
- **Per-corner delta** = `Δt(corner.exitS) − Δt(corner.entryS)` — a *decomposition of the corner span only*,
  from the continuous shape. Corners do **not** tile the lap (straights are `|κ| < κ_min` by construction),
  so per-corner deltas do **not** sum to the lap-time difference. Each sector's total delta is presented as
  its corner spans **plus the inter-corner straight remainder** (braking/exit onto the straight — often
  where most of the delta lives), so the pieces visibly reconstruct the measured sector total.
- Output `LapDelta { grid: [s], dt: [Double], crossTrack: [Double], sectorDeltas: [Double],
  sectorResiduals: [Double] }`. Large `crossTrack` on a grid span flags a divergent line (spin/off) rather
  than silently mis-aligning.

### 5.4 Per-corner / per-sector own-best (`CornerOwnBest`, pure)
Across the session's analyzable laps, for each corner (identified by `s_ref` overlap — same corner index
on the shared axis): the **best (highest) min-speed** and the **fastest through-corner time**
(`entryS→exitS` elapsed), each tagged with its source lap. The composite **ideal corner set** = best of
each corner; the per-sector analogue extends SP2's `IdealLap`. This is SP3a's only "should-have" reference
(the physics optimum is SP3b).

## 6. Component decomposition

| Unit | Kind | Responsibility |
|---|---|---|
| `AlongTrack` | pure | cumulative distance + centerline projection (shared station); `SectorGating` refactored onto it |
| `CornerDetector` | pure | curvature-from-course → corner segments (entry/apex/exit, side, radius, min-speed) |
| `LapDelta` | pure | speed-based `Δt(s)` on the common station + per-corner/sector deltas + cross-track |
| `CornerOwnBest` | pure | best-of per corner/sector across laps → ideal corner set |
| `CornerAnalysisViewModel` | @MainActor | orchestrate: reference lap + centerline → corners → per-lap projections → deltas + own-best; empty states |
| `CornerBreakdownView` | SwiftUI | corner-by-corner table (time delta, min-speed vs best, radius, resolution flag) |
| `DeltaOverlay` (extend `TrackMapView` / a delta strip) | SwiftUI | Δt-vs-distance strip synced to replay + colored gain/loss on the line |
| `SessionMapView` (extend) | SwiftUI | add the corner breakdown + delta section under the map |

Every pure unit is independently unit-testable with synthetic GPS (reusing the SP1/SP2 loop-stream
generators). The view model is testable with an in-memory `ModelContainer` + a synthetic `.lct`, exactly
as SP2's `SessionAnalysisViewModelTests` do.

## 7. Data flow

`SessionMapView` (a session that `canShowSessionMap`) → `CornerAnalysisViewModel.load()` opens
`TelemetryReader`, slices GPS per analyzable lap (reusing SP2's logic), resolves the reference lap
(`ReferenceLapSelector`) and its smoothed centerline (`PathSmoother` + `AlongTrack`) → `CornerDetector`
on the reference lap → each lap's fixes projected onto `s_ref` (`AlongTrack.project`) → `LapDelta`
(selected lap vs session-best) + `CornerOwnBest` across laps → published to `CornerBreakdownView` and the
delta overlay. Reuses the SP2 view model's already-loaded laps/gates where possible (may be folded into
`SessionAnalysisViewModel` rather than a parallel loader — decided at plan time to avoid double-reading
the trace).

## 8. Error handling & edge cases

- **Fewer than 2 analyzable laps:** corners + own-best still compute for the single lap; lap-vs-lap delta
  is disabled (nothing to compare) — mirrors SP2's comparison-disabled rule.
- **Selected lap is the reference/best:** delta is against itself (all zeros) → disable, or compare vs
  next-best (as SP2 does for the overlay).
- **Corner with `insufficientResolution`:** report min-speed + time delta; omit apex radius; label it.
- **Divergent line (large cross-track on a span):** flag that span in the delta as unreliable rather than
  attributing its time to a corner.
- **No valid course (low speed / poor accuracy) through a corner:** fall back to smoothed-path bearing for
  heading; if still unusable, the corner is `insufficientResolution`.
- **A lap with `startT`/`endT` but sparse GPS:** excluded from corner/delta the same way SP2 excludes it
  from analyzable laps.
- **Legacy / in-progress / trace-less session:** inherits SP2's gate (`canShowSessionMap`); the analysis
  section is simply absent.

## 9. Data & persistence

Ephemeral: all SP3a outputs are recomputed from the immutable `.lct` on load (mirrors SP2's `RenderedLap`).
**No new SwiftData entities, no persisted derived series** — avoids caching soon-to-be-refined numbers into
a migration surface. If profiling later shows recompute is too slow, a small nukeable in-memory cache keyed
by session id is the only addition (not persisted).

## 10. Testing strategy

- **Pure units** (`AlongTrack`, `CornerDetector`, `LapDelta`, `CornerOwnBest`): Swift Testing with
  synthetic GPS. Assertions: cumulative distance matches known offsets; a synthetic constant-radius corner
  yields the expected `apexRadius`, side, and apex-at-min-speed; an ess with a one-epoch zero-κ gap merges
  into a single corner (hysteresis + epoch merge), and a near-`κ_min` sweeper does **not** fragment;
  `insufficientResolution` triggers on a <3-epoch corner and `radiusConfidence == .low` on a course-
  unusable one; two synthetic laps with a known speed difference yield the expected `Δt(s)`; the
  **per-sector** delta (from measured gate times) sums to the total lap-time difference, and the continuous
  `Δt(s)` reconciles to it within the expected residual on an equal-line trace **and diverges by the
  predicted line-length term on a deliberately wider-line trace** (guards against re-asserting exactness);
  a two-lap trace identical through every corner but differing on the straights shows the delta on the
  straight remainder, **not** zero (guards against the false per-corner-tiling invariant); own-best picks
  the right source lap; the centerline projection returns the correct `s`/cross-track for on- and off-line
  points and stays on the correct branch through a synthetic crossover (heading gate).
- **`AlongTrack` extraction** guarded by the existing `SectorGatingTests` (behaviour unchanged).
- **`CornerAnalysisViewModel`:** integration with an in-memory `ModelContainer` + a synthetic multi-lap
  `.lct` (via `TelemetryWriter`), asserting corner count, per-corner/sector deltas, own-best, and the
  empty/degenerate states.
- **Views / overlay:** device + visual verification (added to the manual checklist); the delta *series*
  builder is unit-tested (like SP2's `SpeedTraceSeries`), the chart/overlay itself is a build gate.

## 11. Risks & open choices

- **1 Hz curvature resolution:** short/tight corners (<~2 s) get few course epochs → `apexRadius`
  suppressed; min-speed and time-delta still hold. This is a data limit, honestly surfaced, not a bug.
- **Delta is the VBOX approximation, not an identity:** the continuous `Δt(s)` is blind to time lost purely
  to a longer line (§4.1). Mitigated by anchoring the authoritative per-sector delta to measured gate times
  (§5.3) and surfacing the reconciliation residual; a `v_cmp·cos θ` / `ds_cmp/ds_ref` correction to the
  integrand is a possible future refinement (noted, not built in SP3a).
- **Centerline projection ambiguity** at self-crossing points (figure-8 / hairpin returns): nearest-point
  is heading-blind and can jump to the wrong pass. Mitigation (§5.1): a forward `s`-window around the
  previous match sized ≥ one sample step, a heading-agreement gate against the fix `course`, and an
  ambiguous-fix flag; the window's safe size can be empty when sampling is very sparse, in which case the
  fix is flagged rather than force-matched.
- **Corner identity across laps** relies on `s_ref` overlap; a lap that skips a corner (off) leaves a gap —
  handled by the cross-track flag, not by faking a corner.
- **κ_min floor** under-counts very fast large-radius sweepers by design (§5.2); the default trades a few
  missed sweepers for noise immunity and is tunable per track.
- **Fold-into vs parallel view model:** whether SP3a extends `SessionAnalysisViewModel` or adds a sibling
  is a plan-time call; the constraint is one `TelemetryReader` open per load. **Deciding fact:** the data
  SP3a needs — `gpsByLap`, resolved `sectorGates`, `bestLapNumber` — are `private` on
  `SessionAnalysisViewModel` today, exposing only rendered/derived output. Folding SP3a in gets that state
  for free; a sibling VM must either re-open the trace or those three fields must be surfaced. Folding in is
  the default unless the file grows unwieldy.

## 12. Success criteria

- Open a finalized session → the Session Map gains a corner-by-corner breakdown: each corner's min-speed,
  apex radius (or "—" when under-resolved), and time delta vs your best lap.
- The continuous Δt-vs-distance delta renders and stays synced to the replay head; **per-sector** deltas
  (from measured gate crossings) match hand-computed values on a synthetic trace and sum to the lap-time
  difference; per-corner deltas decompose each corner span and, together with the inter-corner straight
  remainder, reconstruct the sector total (they do **not** individually sum to the lap-time difference —
  that would drop the straights); the continuous shape reconciles to the measured sector deltas within a
  reported residual.
- Your-own-best per corner is shown (best min-speed + source lap); the composite ideal corner set reads
  correctly.
- Everything degrades honestly (under-resolved corners, single-lap sessions, divergent lines) and every
  number is measured — nothing invented. The physics "optimum" is visibly absent, reserved for SP3b.
