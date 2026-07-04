# Sub-project 2 — Track Model + 2D Visualization (Design Spec)

**Status:** Draft for review · **Date:** 2026-07-05 · **Depends on:** Sub-project 1 (recording foundation, complete)

## 1. Thesis

Turn the raw per-session telemetry the recording foundation already persists into an
**understandable picture of a lap**: a real-world MapKit view of the driven racing line,
colored by speed, split into sectors 1/2/3 with per-sector times, comparable lap-against-lap,
and replayable with an animated play head. Everything is computed from stored `.lct` traces —
no new capture, no new sensor work.

Two halves, one cohesive deliverable:

- **Track model / sector engine** — derive and persist sector splits for a track, then compute
  per-lap sector times and a theoretical "ideal lap" from the stored GPS.
- **Visualization** — a Session Map screen (MapKit base + fully custom overlays) reachable from
  the existing session detail view.

## 2. Goals & non-goals

**Goals**
- Auto-derive sector 1/2/3 splits for a track and compute per-lap sector times from stored GPS.
- Compute a theoretical best ("ideal") lap = best sector 1 + best sector 2 + best sector 3.
- A Session Map screen showing: speed-colored racing line on real map tiles, shaded sectors +
  sector gate markers, lap-vs-lap **line overlay** (a lap vs the session best), an animated replay
  dot on a scrubber with a synchronized speed + current-sector readout, and a per-lap sector-time
  table (with a best-sector / ideal-lap diff) plus a speed-trace chart.
- Smooth racing line despite ~1 Hz GPS (centripetal Catmull-Rom spline between fixes).
- Robust for legacy/degraded data (missing `.lct`, uncalibrated track, single/zero analyzable laps,
  in-progress sessions).

**Non-goals (deferred, with the sub-project that owns them)**
- **Corner detection & per-corner/braking analysis → SP3** (analysis engine). SP2 stops at sectors.
- **Continuous lap-vs-lap delta** (speed/time difference at the equivalent track position, requiring
  along-track-distance resampling of two laps) → **SP3**. It is the per-position comparison primitive
  the analysis engine owns; SP2's comparison is the visual line overlay + the sector-time-table diff
  only. (See §6.5.)
- **Cross-session canonical centerline** (aligning laps across multiple visits, GPS-bias correction)
  → later refinement. SP2 derives geometry from a single session's reference lap.
- **Manual sector-gate editing** (drag to reposition) → later. SP2 auto-places; re-derivation is the
  only adjustment.
- **3D track ribbon** → later. Altitude is preserved in the trace but unused in SP2's 2D view.
- **Coaching / enforcement / progress → SP4.** **Video → SP5.**

## 3. What SP2 consumes (frozen SP1 interfaces — verified present)

All already exist and are unit-tested:

- `TelemetryReader(fileURL: URL) throws` → `allGPS() -> [GPSSample]`,
  `gpsSamples(in: ClosedRange<SessionTime>) -> [GPSSample]`, `events() -> [TelemetryEvent]`,
  `motionSamples(in:)`, `header: TelemetryHeader`. Chunks are time-ordered; CRC-failed/torn chunks
  are silently skipped.
- `GPSSample { t: SessionTime; latitude, longitude, altitude, speed, speedAccuracy, course,
  courseAccuracy, horizontalAccuracy, verticalAccuracy: Double }`. `speed` m/s (`< 0` if invalid);
  `course` degrees `0..<360` (`< 0` if invalid); `t` monotonic session seconds.
- `LapSession { id, trackName, date, totalLaps, bestLapTime, userId?, telemetryFileName?, trackId?,
  anchorWallEpoch?, anchorUptime?, state, worstThermalState?, lapData: [LapData] }`. `state ∈
  {"recording","complete","recovered"}`.
- `LapData { lapNumber, lapTime, maxSpeed, avgSpeed, id, startT: Double?, endT: Double?,
  isComplete: Bool, isOutLap: Bool }`. `startT`/`endT` are session-relative crossing times — the
  slice indices into the `.lct` trace. **Note:** a stop-mid-lap partial has `isComplete == false`
  but still carries `startT`/`endT`; the out-lap has `isOutLap == true`.
- `TrackModel { id, name, createdAt, userId?, legacyStartLat?, legacyStartLon?, gates: [TrackGate] }`.
- `TrackGate { id, track?, kind: Int (0=startFinish, 1=sector), orderIndex, aLat, aLon, bLat, bLon,
  expectedBearing, needsCalibration }`. **Sector gates already fit the schema** — no migration.
- `TrackStore(context: ModelContext)` (@MainActor) — `allTracks()`, `startFinishGate(for:) -> GateLine?`,
  `calibrateStartFinish(...)`, and a **`private static func gateEndpoints(centerLat:centerLon:
  courseDegrees:width:)`** perpendicular-line helper (pure math; must be relocated to a non-isolated
  shared helper before a pure `SectorGating` can call it — see §5.7).
- `GateLine { aLat, aLon, bLat, bLon, expectedBearing }` and `LapTimingEngine`'s crossing geometry
  (equirectangular projection about the gate midpoint, directional segment intersection, constant-
  acceleration crossing-time interpolation) — the math SP2's sector timing reuses via extraction
  (§5.7). `LapTimingEngineTests` exercise only the public `ingest()` path, so an identical-behavior
  extraction keeps all 7 tests green.
- Telemetry directory: `SessionStore.telemetryDirectory()` → `<AppSupport>/Telemetry/<uuid>.lct`.

## 4. Confirmed decisions (approved 2026-07-05, refined by spec review)

1. **Render tech:** MapKit real tiles + custom overlays. The colored racing line is drawn as
   **color run-length-encoded multi-vertex `MapPolyline`s** — consecutive fixes in the same speed
   bucket coalesce into one `MapPolyline(coordinates:)` run (~20–60 runs/lap, not hundreds of 2-point
   strokes). A `UIViewRepresentable` + **`MKGradientPolylineRenderer`** (per-vertex speed colors, what
   Apple uses for Fitness route coloring) is a co-equal primary option, not merely a fallback; pick
   whichever renders the smoothest continuous speed coloring on device.
2. **Geometry source:** the session's own **reference lap** (fastest analyzable lap, §5.1). No
   cross-session accumulation.
3. **Sector placement:** **auto** equal-thirds by along-track distance; manual editing deferred.
4. **Corners:** deferred to SP3.
5. **Line smoothing:** **centripetal** Catmull-Rom (α = 0.5) between GPS fixes — provably no cusps or
   self-intersecting loops at unevenly-spaced fixes (guaranteed at hairpins, where ~1 Hz fixes are 3–5×
   farther apart). It interpolates through every fix and does **not** denoise GPS jitter (acceptable
   under §9's "claim no more precision than we have").
6. **Earth-radius unification:** SP1 has a pre-existing mismatch (`LapTimingEngine.project` uses
   `6_371_000`, `TrackStore.gateEndpoints` uses `6_378_137`). The §5.7 extraction picks **one** radius
   (`6_371_000`, the mean-Earth value already used by the crossing engine) so gate placement and
   crossing detection agree. Sub-metre effect; free to fix while touching that code.

## 5. Domain design (the model / sector engine)

### 5.1 Reference lap selection (`ReferenceLapSelector`, pure)
Input: a session's `[LapData]` (with `startT`/`endT`) + each lap's stored `[GPSSample]`.
An **analyzable lap** must satisfy: `isComplete && !isOutLap`, `startT != nil && endT != nil`, a
minimum fix count (≥ ~10), and a minimum **along-track distance** (≥ ~200 m — rejects a stationary /
idling lap that has large duration but ~0 distance). Rule: among analyzable laps, pick the **fastest**
(lowest `lapTime`) as the reference. If **no analyzable lap** exists, the screen shows the explicit
"no analyzable lap" empty state (§9) — sectors, ideal lap, and the map are all suppressed.

### 5.2 Sector gate placement (`SectorGating`, pure)
Input: the reference lap's ordered `[GPSSample]` slice.
1. Accumulate along-track distance between consecutive fixes (equirectangular metres via the §5.7
   shared projection). Total `D`.
2. **Degeneracy guard:** if `D` is below the §5.1 minimum or `fixes.count < 2`, return **no sector
   gates** — the view falls back to the raw/smoothed line with no sector shading (never crashes,
   never places garbage gates).
3. Interpolate the coordinate at cumulative distance `D/3` and `2D/3` (linear between bracketing fixes).
4. At each split, build a `width`-metre gate (default 20 m) perpendicular to the local heading (the
   bracketing segment's bearing), via the §5.7 `gateEndpoints`. `kind = 1`, `orderIndex = 1`/`2`,
   `expectedBearing = local heading`, `needsCalibration = false`.
Output: two `GateLine`s (sector-1 boundary, sector-2 boundary); with the start/finish gate these are
the three lines bounding sectors 1/2/3.

### 5.3 Sector persistence (extend `TrackStore`)
- `sectorGates(for trackId: UUID) -> [GateLine]` — persisted `kind == 1` gates, ordered.
- `ensureSectorGates(trackId: UUID, from referenceLap: [GPSSample])` — if none exist and `SectorGating`
  yields gates, persist two `TrackGate` rows on the `TrackModel`.
- If the session has **no `trackId`** or the track has no gates, SP2 derives **ephemeral**
  (unpersisted) sector gates from the reference lap for this session's view. Persistence is a
  consistency optimization, never a prerequisite for the visualization.

### 5.4 Sector timing (`SectorTimingEngine`, pure)
`sectorTimes(lap: [GPSSample], gates: (start: GateLine, s1: GateLine, s2: GateLine)) -> LapSectorTimes`.
For `s1` and `s2` it takes the **first in-lap crossing in the gate's forward direction** — the shared
crossing geometry (§5.7) keeps `LapTimingEngine`'s directional check (movement bearing within a
tolerance of `expectedBearing`), which rejects a return/second pass over the same line (figure-8s,
tracks that pass a split point twice). Then: **S1 = t(s1) − lapStart**, **S2 = t(s2) − t(s1)**,
**S3 = lapEnd − t(s2)**, where `lapStart = startT`, `lapEnd = endT`. Any gate not cleanly crossed
(bad GPS) yields `nil` for the sectors that depend on it.

### 5.5 Ideal lap (`IdealLap`, pure)
Across analyzable laps, take the minimum available S1, S2, S3 independently and sum for the
theoretical-best time, tracking which lap each best sector came from. Undefined if any sector has no
valid time in any lap. (This is the ceiling of SP2's "analysis" — a within-session min-per-sector
aggregate; anything beyond it, e.g. per-position delta or per-corner, is SP3.)

### 5.6 Lap geometry (`LapGeometry`) — the telemetry↔view bridge
For a selected lap: open `TelemetryReader(fileURL)`, slice `gpsSamples(in: startT...endT)`, and produce
a `RenderedLap`:
- ordered raw `[CLLocationCoordinate2D]` and the **centripetal Catmull-Rom** smoothed path
  (`PathSmoother`, `k` subdivisions/segment, default `k = 4` — ~1 Hz fidelity doesn't justify more),
- per-fix speed and a **quantized** speed→bucket assignment (`SpeedColorRamp` maps speed in `[0, vMax]`
  to one of N buckets, default ~7, so adjacent same-bucket points RLE-coalesce; `vMax` = the lap's max
  valid speed),
- **color runs:** contiguous same-bucket runs of smoothed coordinates → the `MapPolyline` runs of §4.1,
- **per-sector segmentation** (which runs belong to sector 1/2/3, from the sector crossing times),
- the bounding `MKCoordinateRegion` (or `MKMapRect`) for camera framing,
- a `position(atSessionTime:) -> (coordinate, speed, sector)` sampler (interpolated) for replay.

`PathSmoother`, `SpeedColorRamp` are pure. Concrete ramp colors follow the **dataviz** skill's palette
guidance at build time.

### 5.7 Shared crossing geometry (`GateGeometry`, pure — extraction)
Extract `LapTimingEngine`'s projection + directional segment-intersection + constant-accel crossing-time
math into a non-isolated `GateGeometry` (relocating the private `Vec2` and taking the projected gate as
parameters). `LapTimingEngine` is refactored to call it (behavior identical → its 7 tests stay green);
`SectorGating` (via a relocated pure `gateEndpoints`) and `SectorTimingEngine` reuse it. This is the one
deliberate SP1 refactor SP2 makes; it also resolves the §4.6 earth-radius mismatch.

## 6. Visualization design

### 6.1 Screen & entry point
New `SessionMapView(session:)` pushed from `SessionDetailView` via a prominent "Session Map" /
"Analyze" `NavigationLink`. The link is shown only when the session is **finalized and has a trace**:
`session.telemetryFileName != nil && session.state != "recording"` (an in-progress/recovering session
over a partial trace is excluded).

### 6.2 `SessionAnalysisViewModel` (@MainActor, ObservableObject)
Owns: the loaded session, the resolved reference lap + sector gates, the per-lap sector-time table,
the ideal lap, the selected lap + `RenderedLap`, the optional comparison lap (session best), and the
`ReplayController`. Opens the `TelemetryReader` once; catches read failures / "no analyzable lap" into
explicit empty states (§9).

### 6.3 `TrackMapView` (SwiftUI `Map` + `MapReader`)
- **Base:** `Map(position:)` with `.mapStyle(.imagery)` (satellite; `.hybrid` if road/pit labels are
  wanted later), camera framed to the selected lap's region/rect.
- **Speed-colored line:** the `RenderedLap` color runs as `ForEach` of multi-vertex
  `MapPolyline(coordinates:).stroke(bucketColor, lineWidth:)`; an optional single wide **casing**
  polyline beneath for contrast on imagery.
- **Sector shading + markers:** runs grouped/tinted by sector; sector gate markers (S/F, S1, S2) as
  `Annotation`s (static — fine in `MapContent`).
- **Lap-vs-lap overlay:** the comparison lap as **one** subdued/dashed `MapPolyline` (no speed coloring),
  visually subordinate.
- **Replay dot:** rendered **outside** the line's `MapContent` — a SwiftUI overlay `Circle` positioned
  each frame via `MapReader`/`MapProxy.convert(coordinate, to: .local)`, so 60 fps head updates never
  re-diff the polyline content. (Putting the dot in `MapContent` would re-evaluate the whole builder
  every frame — the dominant cost, and invisible to a static render benchmark.)

### 6.4 `ReplayController` (@MainActor, ObservableObject)
Drives a play head over `[lapStart, lapEnd]` session-time: play/pause, scrub (slider bound to `t`), and
**1× / 2×** playback (multi-speed beyond 2× is unnecessary for 30–90 s laps). A display-linked timer
writes an **interpolated** coordinate every frame (MapKit does not tween discrete coordinate updates —
smoothness comes from per-frame interpolation, never `.animation` on an annotation). Publishes current
`t`, coordinate, speed, and current sector. **Lap switch:** selecting a different lap pauses, resets the
head to the new `lapStart`, rebuilds the `RenderedLap` + comparison, and re-frames the camera; playback
does not auto-resume.

### 6.5 Readouts & charts
- **Sector-time table:** per lap, S1/S2/S3 + total, best sector highlighted, plus the ideal-lap row —
  this table (best-sector diff) **is** SP2's quantitative lap-vs-lap comparison.
- **Speed-trace chart** (distance or time X, speed Y) with a marker synced to the replay head, via the
  **dataviz** skill. **No continuous speed/time-delta chart in SP2** — that requires along-track
  resampling of two laps and belongs to SP3's analysis engine.

## 7. Component decomposition

| Unit | Kind | Responsibility | Depends on |
|---|---|---|---|
| `GateGeometry` | pure (extracted) | project + directional intersect + interpolate crossing; `gateEndpoints`; one earth radius | — |
| `ReferenceLapSelector` | pure | pick the fastest analyzable lap | `LapData`, along-track distance |
| `SectorGating` | pure | equal-thirds gate placement (+ degeneracy guard) | `GateGeometry` |
| `SectorTimingEngine` | pure | per-lap S1/S2/S3 from gates | `GateGeometry` |
| `IdealLap` | pure | best-of-each-sector composite | sector times |
| `PathSmoother` | pure | centripetal Catmull-Rom | — |
| `SpeedColorRamp` | pure | speed→quantized bucket color | dataviz palette |
| `LapGeometry` | reader-backed | `RenderedLap` (runs, sectors, sampler) | `TelemetryReader`, pure units |
| `TrackStore` (extend) | @MainActor | persist/query sector gates | SwiftData |
| `ReplayController` | @MainActor | play head over session-time | `RenderedLap` |
| `SessionAnalysisViewModel` | @MainActor | orchestration + empty states | all above |
| `TrackMapView` / `SessionMapView` | SwiftUI | the screen | MapKit, view model |
| Speed-trace chart | SwiftUI | speed vs distance/time | dataviz |
| `SessionDetailView` (edit) | SwiftUI | entry `NavigationLink` (finalized+trace gate) | — |

Every pure unit is independently unit-testable; reader-backed and @MainActor units are testable with an
in-memory store + a synthetic `.lct` written via `TelemetryWriter`, exactly as SP1's `SessionRecoveryTests` do.

## 8. Data flow

`SessionDetailView` → tap "Session Map" (only if finalized + trace) → `SessionMapView(session:)` builds
`SessionAnalysisViewModel`, which: opens `TelemetryReader(telemetryFileName)` → `ReferenceLapSelector`
picks the reference (or → "no analyzable lap" state) → `SectorGating` derives gates (persisted via
`TrackStore.ensureSectorGates` if `trackId` present, else ephemeral; or none if degenerate) →
`SectorTimingEngine` computes per-lap sector times + `IdealLap` → `LapGeometry` builds `RenderedLap`s →
`TrackMapView` renders runs/sectors/overlay and the `MapProxy`-positioned replay dot; `ReplayController`
animates, both reading from the view model.

## 9. Error handling & edge cases

- **Legacy / in-progress session** (`telemetryFileName == nil` **or** `state == "recording"`): entry
  point hidden; session detail keeps its lap list only.
- **`.lct` missing/unreadable:** `TelemetryReader` init throws → clear empty state ("Telemetry
  unavailable for this session"), never a crash.
- **No analyzable lap** (all laps out/partial/too-short/idling, or all `endT == nil`): explicit empty
  state ("Not enough lap data to analyze"); map, sectors, ideal lap suppressed.
- **Degenerate reference geometry** (`D` below minimum): raw/smoothed line only, **no sectors**; sector
  table shows "—".
- **Uncalibrated / trackless session:** ephemeral sector gates from the reference lap; map and sector
  times still work.
- **Single analyzable lap:** it is the reference and the only lap; lap-vs-lap comparison disabled.
- **Selected lap is the session best:** comparison would be best-vs-best (all zeros) → disable comparison
  (or auto-pick the next-best lap for the overlay).
- **Sector gate not crossed (GPS dropout):** that lap's affected sector time is "—"; ideal lap ignores
  missing sectors.
- **`endT == nil` on a would-be-analyzable lap:** excluded from analysis (cannot bound the slice).
- **GPS gaps (background/stationary):** the raw line jumps; acceptable. Optional later: mask spans
  bracketed by stored `background`/`gpsGap`/`stationary` events — a nicety, not required.
- **Coarse ~1 Hz line:** mitigated by centripetal smoothing; must not claim more precision than it has.

## 10. Testing strategy

- **Pure units** (`GateGeometry`, `ReferenceLapSelector`, `SectorGating`, `SectorTimingEngine`,
  `IdealLap`, `PathSmoother`, `SpeedColorRamp`): Swift Testing with synthetic GPS, reusing the SP1
  loop-stream generator. Assertions: gates at ~⅓/⅔ distance and perpendicular; degeneracy guard returns
  no gates for `D≈0`; sector times match known crossings; directional check rejects a return pass;
  ideal lap = min-per-sector sum; **centripetal smoother stays within a bounded envelope of the control
  polygon on a synthetic hairpin (no overshoot/loop)**; ramp is monotonic, quantized, clamped;
  reference selection rejects idling/partial/out laps and picks the fastest analyzable.
- **`GateGeometry` extraction:** guarded by the existing `LapTimingEngineTests` (must stay green).
- **`LapGeometry` / `TrackStore` sectors:** integration with an in-memory `ModelContainer` + a synthetic
  `.lct` (via `TelemetryWriter`), asserting per-sector run segmentation and persisted-gate round-trips.
- **`ReplayController`:** deterministic `position(atSessionTime:)` and lap-switch reset behavior.
- **View / map / charts:** device + visual verification — and specifically **benchmark during active
  replay**, not just static display (the replay-frame re-diff cost is invisible to a static render).
  Added to the manual checklist.

## 11. Risks & open choices

- **Rendering cost:** RLE keeps the line at tens of multi-vertex polylines, and the replay dot is a
  `MapProxy` overlay — both keep the declarative SwiftUI `Map` path viable. Still, **benchmark during
  active replay on device**; if `Map` content-diffing stutters, switch the line to the
  `UIViewRepresentable` + `MKGradientPolylineRenderer` path (kept as a co-primary option, not a rescue).
  Also check iOS 26 MapKit release notes for a native data-parameterized / per-vertex gradient
  `MapPolyline`; if one shipped, prefer it over both RLE and the renderer.
- **Speed-color legibility on imagery:** validate contrast over satellite tiles; a casing under the line
  may be required.
- **Sector placement on a noisy reference lap:** equal-thirds by distance is robust; a bad reference
  yields odd gates — re-derivation (choose a different reference lap) is the escape hatch until manual
  editing lands.
- **`k` subdivision:** default `k = 4`; tune down if geometry is heavier than ~1 Hz fidelity justifies.

## 12. Success criteria

- Open any **finalized** session recorded by SP1 → Session Map shows the driven line on real tiles,
  color-run-length-encoded by speed, split into three shaded sectors with a gate marker at each split.
- Per-lap sector times + an ideal-lap row are shown and match hand-computed values on a known synthetic
  trace; the best-sector diff reads correctly.
- Selecting a second lap overlays it (single subdued line) for visual comparison; selecting the best lap
  disables comparison.
- Pressing play animates a dot around the lap with a live speed + current-sector readout; scrubbing
  seeks; switching laps resets cleanly.
- Legacy / in-progress / degenerate / trace-less sessions degrade to clear empty states, never crash.
