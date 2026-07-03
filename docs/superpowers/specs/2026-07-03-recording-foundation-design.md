# Recording Foundation — Design Spec

**Date:** 2026-07-03
**Status:** Approved (shape) — pending final spec review
**Sub-project:** 1 of 5 in the LapCoach AI decomposition
**Depends on:** nothing (this is the base layer)
**Consumed by:** track visualization (2), analysis engine (3), coaching loop (4), video analysis (5)

---

## 1. Context and purpose

LapCoach AI records a karting session with the phone's sensors and, over five sub-projects, turns it into per-corner coaching: track visualization → sector/corner analysis → braking-point and racing-line feedback → progress tracking → video synced to telemetry.

This sub-project builds **only the recording foundation**: capture and persist analysis-grade telemetry so that a saved session on disk contains everything the later sub-projects need. When it is done, sectors, corners, braking curves, racing-line comparison, 3D replay, and video sync must all be computable **from stored data alone, without re-recording**. This document is the contract those sub-projects build against.

It replaces the current recording implementation, which has correctness bugs that make its data unfit for analysis (detailed in §3).

## 2. Scope

**In scope**

- Correct GPS session recording: quality-filtered fixes, all fixes retained, background-safe.
- 100 Hz motion capture (CoreMotion DeviceMotion), stored raw.
- Correct lap timing: start/finish **line crossing** with time interpolation, armed/out-lap state, no partial-lap corruption.
- A single monotonic session clock that GPS and motion both map onto (also the anchor for future video sync).
- Persistent per-session telemetry (full traces + motion), plus queryable SwiftData summaries.
- A track + gate model (start/finish now, sector gates reserved for sub-project 2/3).
- Crash recovery, background survival, migration from the existing schema.
- Removal of dead/duplicate recording code.

**Out of scope** (later sub-projects or explicit non-goals — see §12)

- Sectors, corners, braking analysis, racing line, replay, coaching, video.
- Cloud sync of any kind (the app is local-only; see §2.1).
- On-device sensor fusion (Kalman/complementary filtering). Raw is stored; fusion is a downstream/offline concern.
- A track-map editor UI (drive-through gate calibration only).
- External GPS/OBD hardware (one protocol seam is left; no implementation).

### 2.1 Confirmed assumptions

1. **Local-only.** All data lives on-device (SwiftData + files in Application Support). No Firestore/Storage sync is designed or built. `userId` is populated on sessions **only** to fix an existing correctness bug (the current query returns every signed-in account's sessions together); it is not a sync affordance.
2. **Phone mounting not guaranteed.** Mounted is ideal, pocket is tolerated. The design never assumes device orientation: motion is stored raw and oriented offline. The UI nudges toward a mount but does not require one.
3. **iPhone-only baseline.** No external hardware now. A `LocationSampleSource` protocol seam is left so a BLE GPS (e.g. RaceBox/Dual XGPS, 10–25 Hz) could be added later without a schema change. The BLE source is not built here.

## 3. Problems in the current implementation (what we are fixing)

Verified by reading the code on branch `merge-resolve`:

1. **Lap detection is a point geofence, not a line.** `SessionViewModel.checkStartLineProximity` completes a lap on re-entry into a circular radius around a single start point. No heading/direction check, no line-segment crossing, no crossing-time interpolation. Timing resolution is bounded by GPS fix cadence and a kart passing *near* the point (or GPS jitter into the radius) triggers a false lap.
2. **Lap 1 starts at the button press.** `startLapTimer()` is called in `startSession`, so the out-lap from the pit/paddock is recorded as a normal lap and pollutes `bestLapTime`. There is no armed/waiting-for-first-crossing state.
3. **Stop finalizes the in-progress partial lap as a real lap**, so a half-lap can become the session's "best."
4. **Timing is wall-clock, not monotonic.** A 0.1 s `Foundation.Timer` plus `Date()` diffs drive lap times; a system-clock step mid-session corrupts them. GPS fix timestamps are not used for lap boundaries.
5. **No motion capture at all.** No CoreMotion anywhere; braking/cornering acceleration (the core of the product) is not recorded. GPS speed alone at ~1 Hz cannot yield braking-point analysis.
6. **Traces are discarded on save.** `lapCoordinates` live only in memory; `LapData`/`LapSession` persist no coordinates, so no saved session can be replayed or analyzed.
7. **Background recording is declared but broken.** `Info.plist` has `UIBackgroundModes = ["Location"]` (capitalized — an invalid value iOS ignores), and both location managers set `allowsBackgroundLocationUpdates = false`. Locking the phone mid-session suspends GPS.
8. **Every fix is accepted** regardless of `horizontalAccuracy` or age, and only `locations.last` is read (dropping batched background fixes).
9. **Dead/duplicate code.** `Services/GPSService.swift` is an unused second `CLLocationManager` owner. `LiveRecordingView` (modern MapKit, polyline) is orphaned while the older inline `LiveTelemetryView` is the one actually wired in. Phase-1A mock-data methods still live in `SessionViewModel`.

## 4. Architecture

The recording responsibilities currently tangled inside `SessionViewModel` are split into focused, single-purpose units. `SessionViewModel` becomes a thin UI adapter that mirrors the coordinator's published state, so existing views keep binding to it with minimal edits.

| Unit | Type | Single responsibility |
|---|---|---|
| `RecordingCoordinator` | `@Observable` `@MainActor` | Session lifecycle state machine; wires sources → writer + timing engine; owns and publishes live UI state |
| `LocationService` | class, `CLLocationManagerDelegate` | Sole `CLLocationManager` owner; correct config; emits every fix; quality tagging |
| `MotionService` | class | `CMMotionManager` DeviceMotion @ 100 Hz on a dedicated queue; emits raw samples + rolling quality metrics |
| `ClockSync` | value type | Captures the wall/uptime anchor; maps every source's timestamps onto one monotonic session clock; emits re-anchor records |
| `LapTimingEngine` | pure `struct` (no framework imports) | Line-crossing detection, crossing-time interpolation, armed/out-lap/lapping state machine |
| `TelemetryWriter` | `actor` | Owns the append-only `.lct` file; buffers and flushes chunks; finalize/abort |
| `SessionStore` | `ModelActor` | The only writer of SwiftData rows: session at start, one lap row per crossing, finalize at stop |
| `SessionRecoveryService` | class | On launch, rebuilds an unfinalized session's laps by replaying `LapTimingEngine` over its persisted `.lct` |
| `TelemetryReader` | class | `mmap` + chunk index; `samples(in: ClosedRange<TimeInterval>)`; the read API sub-project 2 consumes |
| `TrackStore` | class | `TrackModel`/`TrackGate` CRUD; seeds sample tracks; runs gate calibration |

### 4.1 Data flow (recording)

```
CLLocationManager ─▶ LocationService ─┬─▶ TelemetryWriter  (raw GPS chunk)
                                      └─▶ LapTimingEngine  (quality-gated fixes)
                                              │
                                              ├─ LapEvent ─▶ SessionStore (insert LapData) + TelemetryWriter (event chunk)
                                              └─ state ────▶ RecordingCoordinator ─▶ SessionViewModel ─▶ views

CMMotionManager ──▶ MotionService ────┬─▶ TelemetryWriter  (raw motion chunk + quality chunk)
                                      └─▶ RecordingCoordinator (live G readout)

ClockSync: consulted by LocationService, MotionService, LapTimingEngine to stamp everything on the monotonic session clock;
           emits periodic re-anchor records to TelemetryWriter.
```

`RecordingCoordinator` state machine: `idle → armed → (outLap) → lapping ⇄ lapping → stopping → idle`. `armed` begins at Start; the transition out of the out-lap happens on the **first** valid start/finish crossing, not the button press.

## 5. Data model

Two stores: **SwiftData** for small, queryable summaries; a **per-session binary file** for the high-rate sample streams. 100 Hz motion into SwiftData is not viable, so samples never touch the row store on the hot path.

### 5.1 SwiftData (additive only → automatic lightweight migration)

Existing class names are kept so `HomeView`/`LeaderboardView` `@Query`s compile unchanged. Every new property is optional or defaulted.

**`LapSession`** — add:
- `id: UUID` — already present; kept as the stable key.
- `telemetryFileName: String?` — `"<sessionUUID>.lct"`; nil for legacy sessions.
- `trackId: UUID?` — reference to `TrackModel` (currently only `trackName: String` exists).
- `anchorWallEpoch: Double?` — `Date().timeIntervalSince1970` at session t=0 (video-sync anchor).
- `anchorUptime: Double?` — `ProcessInfo.systemUptime` at session t=0.
- `state: String` — `"recording" | "complete" | "recovered"`, default `"complete"` for legacy rows.
- `schemaVersion: Int` — default `2`.
- `worstThermalState: Int?` — max `ProcessInfo.ThermalState` observed during the session.
- `userId` — already exists; **now populated** from `FirebaseManager` at session start (bug fix; `fetchAllSessions` gains a `userId` predicate).

**`LapData`** — add:
- `id: UUID` — new stable key (default `UUID()`).
- `startT: Double?` / `endT: Double?` — session-relative seconds of the lap's start/finish crossings (interpolated). **These are the join key** that slices the `.lct` file for a lap.
- `isComplete: Bool` — default `true`; a stop-mid-lap partial is `false`.
- `isOutLap: Bool` — default `false`; the pit-out lap before the first crossing.
- `maxSpeed` / `avgSpeed` — already exist; kept as stored fields, now **computed at lap close** from the lap's GPS slice so existing UI stays honest.

`bestLapTime` is only ever set from laps with `isComplete == true && isOutLap == false`. `LeaderboardView` already filters `bestLapTime > 0`, so it stays correct.

**`TrackModel`** (new `@Model`)
- `id: UUID`, `name: String`, `createdAt: Date`, `userId: String?`
- `legacyStartLat: Double?`, `legacyStartLon: Double?` — seeded from the old hardcoded `Track.sampleTracks`.
- `@Relationship(deleteRule: .cascade) gates: [TrackGate]`

**`TrackGate`** (new `@Model`) — one entity serves start/finish now and sector splits later.
- `id: UUID`, `track: TrackModel?` (inverse)
- `kind: Int` — `0 = startFinish`, `1 = sector` (only `startFinish` used in this sub-project).
- `orderIndex: Int` — sector ordering (0 for start/finish).
- `aLat, aLon, bLat, bLon: Double` — the gate line's two endpoints.
- `expectedBearing: Double` — expected crossing course, degrees (0–360).
- `needsCalibration: Bool` — `true` until a clean drive-through captures the real line.

The Codable `Track` struct in `Models/LapData.swift` is replaced by `TrackModel` in `SessionViewModel` and the `RecordSessionView` picker (a contained edit). `trackName` on `LapSession` is retained for display.

### 5.2 Binary telemetry file (`.lct`)

Location: `Application Support/Telemetry/<sessionUUID>.lct`, `isExcludedFromBackup = true`, little-endian, append-only, chunk-structured. Format version in the header enables additive evolution; readers skip unknown chunk kinds by length.

**Header (fixed 128 bytes)**

| Field | Type | Bytes |
|---|---|---|
| magic `"LCT1"` | 4×UInt8 | 4 |
| formatVersion | UInt16 | 2 |
| flags | UInt16 | 2 |
| sessionUUID | 16×UInt8 | 16 |
| anchorWallEpoch | Float64 | 8 |
| anchorUptime | Float64 | 8 |
| reserved | — | 88 |

**Chunk header (20 bytes), then payload**

| Field | Type | Bytes | Meaning |
|---|---|---|---|
| kind | UInt8 | 1 | 1=gps, 2=motion, 3=event, 4=reanchor, 5=quality |
| codec | UInt8 | 1 | 0=raw, 1=lzfse |
| sampleCount | UInt16 | 2 | records in this chunk |
| firstT | Float64 | 8 | session-relative seconds of first sample (seek index) |
| byteLength | UInt32 | 4 | payload length on disk (post-codec) |
| crc32 | UInt32 | 4 | CRC of the payload |

**GPS record (52 bytes logical, ~1 Hz), one per accepted `CLLocation`**

`t: Float64` (session-relative s), `lat: Float64`, `lon: Float64`, `altitude: Float32`, `speed: Float32`, `speedAccuracy: Float32`, `course: Float32`, `courseAccuracy: Float32`, `horizontalAccuracy: Float32`, `verticalAccuracy: Float32` — three Float64 (24 B) plus seven Float32 (28 B).
`lat`/`lon` are Float64 — Float32 quantizes to ~0.8 m, not analysis-grade. **All** fixes are stored with their accuracy fields; only the timing engine gates on quality, so downstream can re-filter.

**Motion record (24 bytes logical, 100 Hz), int16-quantized, `lzfse` per chunk**

`t: Float32` (session-relative s), `userAccel x/y/z: Int16` (scale 1 mg = 0.001 g), `rotationRate x/y/z: Int16` (scale 0.001 rad/s), `attitude quaternion w/x/y/z: Int16` (scale 1/32767). Device-frame, reference frame `.xArbitraryZVertical` (no magnetometer). Yaw is arbitrary at capture and resolved offline against GPS course — the foundation stores the raw inputs, it does not fuse.

**Event record (16 bytes)** — `t: Float64` (interpolated crossing time for laps), `kind: UInt8` (lapCrossing/background/foreground/gpsGap/stationary), `flags: UInt8` (isOutLap/isComplete bits), `lapNumber: UInt16`, `pad` (`flags` precedes `lapNumber` so the `UInt16` stays 2-byte-aligned).

**Reanchor record (16 bytes)** — `wallEpoch: Float64`, `uptime: Float64`; written every ~30 s so wall-clock steps are detectable and correctable offline.

**Quality record (16 bytes, per motion flush)** — `firstT: Float32`, `vibrationRMS: Float32` (high-frequency energy proxy for mount quality), `clipCount: UInt16`, `backgrounded: UInt8`, `thermalState: UInt8`, `pad`.

**Write strategy.** `TelemetryWriter` buffers per-kind and flushes on a ~2 s timer (or when a buffer fills), so crash/jetsam loses ≤ 2 s of samples. Fixed-width records + per-chunk CRC mean a torn tail is detectable and the rest of the file stays valid. Zero SwiftData writes on the hot path; `SessionStore` writes one `LapData` row per crossing (~1 write / 45–90 s) so completed laps survive a crash independently of the blob.

**Byte budget (30-minute session)**

- GPS: 1,800 × 52 B ≈ **94 KB**
- Motion: 180,000 × 24 B ≈ **4.32 MB** raw → ~2.4 MB after `lzfse` on quantized data
- Events + reanchors + quality + chunk overhead: **< 60 KB**
- **Total ≈ 2.5 MB compressed on disk** (~4.5 MB uncompressed). A 2-hour track day ≈ **~10 MB**. No cleanup policy needed yet.

## 6. Algorithms

### 6.1 Lap timing — line crossing with interpolation

Project fixes to a local ENU plane about the gate midpoint (equirectangular: `x = (lon − lon₀)·cos(lat₀)·R⊕`, `y = (lat − lat₀)·R⊕`). For each consecutive accepted fix pair `(P₁, t₁) → (P₂, t₂)`, run a 2D segment-intersection test of `P₁P₂` against the gate segment `A–B`.

Accept a crossing only if **all** hold:
- direction within ±60° of `expectedBearing` (rejects reverse/pit crossings),
- speed > 3 m/s,
- both fixes `horizontalAccuracy ≤ 15 m`,
- ≥ 10 s **and** ≥ 100 m travelled since the last crossing (debounce).

Crossing time: solve the intersection parameter `s ∈ [0,1]` along `P₁→P₂`; `t_cross = t₁ + s·(t₂ − t₁)`, refined with a constant-acceleration model from `v₁, v₂` when both speeds are valid. Timestamps are the **session-clock** values (§6.2), never `Timer` ticks.

State machine: `armed` at Start → first accepted crossing closes the out-lap (`lapNumber = 0`, `isOutLap = true`, excluded from best) and starts lap 1 → each subsequent crossing finalizes a lap and starts the next → Stop mid-lap stores the partial with `isComplete = false`, which can never set `bestLapTime`.

If `hAcc ≤ 15 m` yields no crossings for 3 minutes, fall back to `≤ 20 m` with a `degraded` timing flag surfaced in the UI — never end a session silently lap-less.

`LapTimingEngine` is a pure value type over `(fix stream, TrackGate)` with no framework imports, so it is unit-tested against synthetic streams **and** re-run by `SessionRecoveryService` over a stored blob to rebuild laps after a crash. Same code, three call sites (live, test, recovery).

### 6.2 Clock — one monotonic session axis

At Start, capture `anchorWallEpoch = Date().timeIntervalSince1970` and `anchorUptime = ProcessInfo.systemUptime`; store both in the header and on `LapSession`.

- **Session time is monotonic:** `sessionT = currentUptime − anchorUptime`.
- **Motion:** `CMDeviceMotion.timestamp` is boot-relative (uptime domain), so `sessionT = motion.timestamp − anchorUptime` directly.
- **GPS:** `CLLocation.timestamp` is the **wall clock** (NTP-steppable), not GPS time. Each fix is stamped on arrival with `arrivalUptime`, and mapped as `sessionT = (arrivalUptime − anchorUptime) − fixAge`, where `fixAge = Date().timeIntervalSince1970 − location.timestamp` at arrival. This grounds GPS on the monotonic clock while correcting for delivery latency, and is robust to wall-clock steps.
- **Reanchor records** every ~30 s let offline tooling reconstruct the wall↔uptime relationship piecewise and separate a wall-clock step (uptime continuous → re-fit, laps unaffected) from a delivery gap.

The live lap clock is rendered with `TimelineView` against uptime — the demoted 0.1 s display timer is never authoritative.

### 6.3 Motion capture and the orientation contract

`MotionService` runs `startDeviceMotionUpdates(using: .xArbitraryZVertical)` at `deviceMotionUpdateInterval = 0.01` (100 Hz) on a dedicated `OperationQueue` (`maxConcurrentOperationCount = 1`, never main). It stores raw device-frame `userAcceleration`, `rotationRate`, and the attitude quaternion.

The foundation's contract is: **store enough that offline analysis can reconstruct orientation and total specific force.** Total specific force `f = userAccel + R(q)ᵀ·[0,0,−g]` is recoverable per sample, and GPS course provides an absolute yaw reference to resolve the arbitrary yaw offline. The design does **not** claim capture-time orientation is exact — CoreMotion's attitude estimate degrades under sustained lateral g and kart vibration — which is exactly why raw + per-chunk quality metrics are stored and fusion is deferred. Kart vibration (~100–250 Hz) aliases into the braking band at any sample rate and no filter undoes it; the `vibrationRMS`/`clipCount` metrics let downstream weight each window's trust, and the UI recommends a damped mount.

### 6.4 Track gate calibration

Sample tracks seed `TrackModel` rows with a provisional start/finish gate derived from the legacy point (`needsCalibration = true`). The first clean drive-through the point's neighbourhood captures the actual crossing course and writes a gate line perpendicular to it (default width 20 m, centred on the crossing), clearing the flag. A "re-capture start line" affordance in track settings lets a bad line be reset. No map-drawing UI is built.

## 7. Location & motion configuration (exact)

`CLLocationManager` (classic delegate — chosen over `CLLocationUpdate.liveUpdates` because liveUpdates does not expose these knobs and auto-pauses when stationary, which looks like a GPS outage on a grid/red-flag):

- `desiredAccuracy = kCLLocationAccuracyBestForNavigation`
- `distanceFilter = kCLDistanceFilterNone` (the current 5 m filter starves slow-corner fixes where braking analysis matters most)
- `activityType = .automotiveNavigation`
- `pausesLocationUpdatesAutomatically = false`
- `allowsBackgroundLocationUpdates = true` — **only after** asserting the plist contains `location` (else iOS throws `NSInvalidArgumentException`)
- `showsBackgroundLocationIndicator = true`
- iterate **all** of `didUpdateLocations` (background delivery batches fixes; `locations.last` drops them)
- timing-engine gate: `hAcc ∈ (0, 15] m`, age ≤ 1.5 s, monotonic timestamps — but **every** fix is written to the blob regardless.

Authorization: **when-in-use** is sufficient with the corrected `location` background mode; Always is not requested.

## 8. Background, lifecycle, recovery

- **Info.plist:** `UIBackgroundModes` `["Location"] → ["location"]`; add `NSMotionUsageDescription`.
- **Idle timer:** `UIApplication.isIdleTimerDisabled = true` while the recording screen is visible.
- **Thermal:** observe `ProcessInfo.thermalState`; at `.serious` drop the live map redraw, at `.critical` warn the user. Recording (GPS + motion + file writes) is the last thing shed. Worst state is persisted on the session.
- **Crash recovery:** the session row is written `state = "recording"` at Start. On launch, `SessionRecoveryService` finds any `state == "recording"` session, replays `LapTimingEngine` over its `.lct`, rebuilds `LapData`, and marks it `state = "recovered"`. Orphan `.lct` files with no row are deleted after 7 days.
- **Foreground/background transitions** are written as events so downstream can mask backgrounded windows.

## 9. Migration & compatibility

- All SwiftData changes are additive optionals/defaults → automatic lightweight migration. **Verify once against a copy of a real on-device store before shipping.**
- `PersistenceController` replaces its `fatalError` on container-build failure with **backup-and-recreate** (rename the corrupt store, start fresh) so a migration failure never becomes a crash loop; the user keeps a recoverable backup file.
- Legacy sessions have `telemetryFileName == nil`; every downstream feature must tolerate a nil blob (a permanent code path, enforced by optionality).
- The 4 hardcoded sample tracks migrate to `TrackModel` rows with provisional gates (§6.4).
- `saveSession()`'s double-insert of lap rows (`SessionViewModel.swift:263–265`) is removed — the cascade relationship already inserts them.

## 10. Permissions & App Store

- `NSMotionUsageDescription` — required; CoreMotion motion-activity APIs crash without it and coaching features will want them.
- `PrivacyInfo.xcprivacy` — declares `NSPrivacyAccessedAPICategorySystemBootTime` (reason `35F9.1`, "measure elapsed time") for the `systemUptime` clock anchor. **Without this manifest, App Store Connect rejects the upload (ITMS-91053).**

## 11. Error handling & edge cases

- **GPS permission denied:** recording is blocked with a direct explanation and a Settings deep link (UC-011).
- **No motion sensor / motion unavailable:** recording proceeds GPS-only; motion chunks are absent and downstream tolerates it.
- **Poor GPS the whole session:** the degraded-timing fallback (§6.1) still produces laps, flagged.
- **Zero valid laps at Stop:** the session is still saved (traces have value); it is marked as having no complete laps rather than rejected.
- **Disk full on flush:** stop recording, surface the error, keep what was flushed (fixed-width records make the truncated file valid up to the last good chunk).
- **App killed mid-lap:** the in-progress lap's row is lost but its samples survive to the last flush, and recovery rebuilds it from the blob.

## 12. Explicitly deferred (non-goals)

No Firestore/Storage sync (local-only). No on-device fusion. No sector/corner/braking/racing-line/replay/coaching/video. No track-map editor. No compression beyond `lzfse`. No Always-location auth. No BLE-GPS implementation (protocol seam only). The `.lct` format and clock anchors are the frozen contract these build on.

## 13. Testing strategy

- **`LapTimingEngine` (pure) — golden-file unit tests** over synthetic fix streams: clean multi-lap, out-lap exclusion, a dropped fix straddling the line, GPS jitter near the line, reverse/pit crossing rejection, stop-mid-lap partial, degraded-accuracy fallback. This is where timing correctness is proven.
- **Binary format:** encode/decode round-trip, truncated-tail tolerance, per-chunk CRC, unknown-chunk skip-by-length.
- **`ClockSync`:** synthetic NTP-step and suspend-gap sequences assert lap times stay correct and steps are distinguishable from gaps.
- **Migration:** run the V1→V2 store against a copy of a real on-device store in a test; assert no data loss and old `@Query`s still resolve.
- **`SessionRecoveryService`:** kill-and-recover test rebuilds laps identically to a live run over the same blob.
- **On-device checklist** (can't be unit-tested): lap-time repeatability vs. a stopwatch, battery %/hr mounted vs. pocket, thermal over 30 min, background survival with the screen locked, storage per session. Run on a real iPhone (GPS is unreliable in the simulator).

## 14. Risks & honest precision framing

- **iPhone GPS is ~1 Hz.** Absolute lap time ≈ ±0.3 s; lap-to-lap **delta** ≈ ±0.1–0.2 s (correlated position error partly cancels between laps at the same gate). This is **coaching-grade, not transponder-grade**, and the UI must say so. External BLE GPS later closes the gap via the `LocationSampleSource` seam with no schema change.
- **Pocket mounting** makes per-corner longitudinal/lateral decomposition noisy; magnitude-G stays usable. The stored quality metrics flag it; the UI nudges toward a mount.
- **SwiftData lightweight migration** is assumed automatic because all changes are additive — but must be verified against a real store (mitigated by the backup-and-recreate fallback).
- **Battery/thermal** on a mounted phone with the screen on in direct sun is the real limiter (~15–25 %/h, throttling risk), not the sensors. Mitigated by thermal-aware UI shedding and a between-stints stop nudge.
- **The custom binary format is bespoke code** (~250 lines writer+reader); a bug corrupts sessions silently. Mitigated by golden-file round-trip tests, per-chunk CRC, and the versioned header from day one.

## 15. Downstream contract (what sub-project 2 consumes)

A completed session provides: a `LapSession` row (track, laps, anchors, state) with `LapData` rows carrying `startT`/`endT` join keys; and a `.lct` file readable via `TelemetryReader.samples(in:)` giving time-ranged GPS (position, speed, course, accuracy) and 100 Hz motion (raw device-frame accel/gyro + attitude quaternion) with per-window quality metrics, all on one monotonic clock anchored to wall time for future video sync. Sectors and corners are computed from `TrackGate`s and this data; nothing in sub-projects 2–5 requires re-recording.
