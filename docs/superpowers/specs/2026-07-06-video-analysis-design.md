# Sub-project 5 — Video Analysis (Design Spec)

**Status:** Draft (adversarially reviewed) · **Date:** 2026-07-06 · **Depends on:** SP1–SP4, all complete. **Last sub-project of the roadmap.**

## 1. Thesis

Add video, **synced to the telemetry**, so a corner can be watched at the exact frame it happened. Three
ingest paths — **phone records during the run**, **action-cam / GoPro import**, **any-clip import** — all
reduce to **one model**: a `VideoClip` carrying a single **sync offset** mapping session time ↔ video time.
The paths differ only in how the offset is *initially* obtained; a manual align can always correct it.

**Grounded in SP1.** The monotonic session clock anchor `LapSession.anchorUptime` (from `ClockSync`) is the
precise pivot; `anchorWallEpoch` (adjustable wall clock) is the coarse pivot used only for import estimates.

**Testable core is small but real.** `VideoSync` (time mapping) and its offset estimators, plus
`VideoLibrary` (persistence/upsert), are unit-tested. Capture (`AVCaptureSession`), playback/seeking
(`AVPlayer`), import, and manual alignment are inherently visual and device-bound — a **build gate + device
checklist**. SP5 also assumes the telemetry is trustworthy (still device-unvalidated).

## 2. Goals & non-goals

**Goals (SP5)**
- **`VideoSync`** — pure session↔video mapping + initial-offset estimators (unit-tested).
- **Three ingest paths** unified by `VideoClip { offset, source }`: phone-capture (precise offset via the
  capture host-clock → `anchorUptime`), timestamp import (estimated from AVAsset metadata), any-clip import
  (manual).
- **Manual align** to set/correct the offset by matching a known moment.
- **Per-corner / replay-synced video panel** on the Session Map (play in lockstep; seek on scrub/corner-jump).

**Non-goals (deferred)**
- Automatic visual/audio sync (auto-detect a landmark/rev spike) — manual align now.
- Per-frame computer vision (line detection). Video export / telemetry-burn-in. Multi-camera. Cloud upload.
- Camera **clock-drift** correction via a two-point (rate) align — single constant offset now (§11).

## 3. What SP5 consumes (frozen SP1–SP4 interfaces — verified present)

- `LapSession { id; date; telemetryFileName: String?; anchorWallEpoch: Double?; anchorUptime: Double?;
  trackId: UUID?; userId: String?; state }` — `anchorUptime` (monotonic) is the sync pivot for phone
  capture; `anchorWallEpoch` for import estimates.
- `TelemetryReader.header: TelemetryHeader` (also carries `anchorWallEpoch`/`anchorUptime`) — fallback anchor.
- SP2 replay: `ReplayController { @Published private(set) t: SessionTime; rate; isPlaying; func seek(to:);
  play(); pause() }` — advanced by a `CADisplayLink` during playback. The video panel **observes** `t`,
  `rate`, `isPlaying` (never mutates `t`).
- SP3a `Corner.apexS`, and the per-lap projected fixes `(s, t)`. **`projectedByLap` is `private`** on
  `SessionAnalysisViewModel`, so SP5 adds a small public accessor `sessionTime(atStation:) -> SessionTime?`
  (interpolating the reference lap's `(s,t)`), used for corner-jump. Corner-jump therefore operates on the
  **reference lap** (the timeline corners were detected on); the video offset itself is session-wide.
- `PersistenceController.shared.container`; schema in `Persistence.swift` (two `Schema([...])` arrays).

## 4. Confirmed design decisions

1. **One offset model.** `videoTime = sessionTime + offset`; `sessionTime = videoTime − offset`. Every path
   yields an `offset`; `VideoClip.source` records provenance.
2. **Phone-capture offset is precise (earned), and still alignable.** Not "the wall time of the
   `startRecording` call" — that has latency. Instead, the first written `CMSampleBuffer`'s presentation
   time is mapped through the capture session's host-time clock (`mach_absolute_time`, same domain as
   `ProcessInfo.systemUptime`/`ClockSync.anchorUptime`) to a session time `t_firstFrame`; then `offset =
   0 − t_firstFrame` (video t=0 corresponds to session `t_firstFrame`). Manual align stays available as a
   correction, but should be unnecessary.
3. **Import offset is estimated from AVAsset metadata, then corrected.** From `AVAsset.creationDate`
   (QuickTime metadata — *not* the filesystem date, which resets on copy) vs `anchorWallEpoch`. Creation
   metadata is often local wall time without a timezone; if the timezone is absent/ambiguous or the metadata
   is missing, use a **neutral offset + a visible "not aligned yet"** rather than a plausible-but-wrong one.
4. **Manual align is authoritative** and always available: match a known session moment (a scrubbed replay
   position, or the lap-start crossing) to the visible frame → `offset = videoTime − sessionTime`.
5. **Imported files are always COPIED into app storage** (`<AppSupport>/Videos/<uuid>.mov`) — no
   security-scoped bookmarks (PHPicker can't persist one anyway, and bookmarks break the storage/backup
   guarantees). Copies are backup-excluded, deletable per session, and reclaimable.
6. **Review reuses the SP2 replay, distinguishing play from scrub (§5.6).** No new timeline.

## 5. Domain design

### 5.1 Sync (`VideoSync`, pure)
- `videoTime(sessionTime: Double, offset: Double, duration: Double) -> Double?` — `sessionTime + offset`,
  `nil` when outside `[0, duration]` (the "no footage here" state).
- `sessionTime(videoTime: Double, offset: Double) -> Double` — `videoTime − offset`.
- `offsetFromCapture(firstFrameSessionTime: Double) -> Double` — `−firstFrameSessionTime` (phone path).
- `estimateOffset(anchorWallEpoch: Double, videoCreationEpoch: Double) -> Double` — `anchorWallEpoch −
  videoCreationEpoch` (import path; caller supplies the epoch from AVAsset metadata or nil→neutral).
- `offsetFromAlignment(sessionTime: Double, videoTime: Double) -> Double` — `videoTime − sessionTime`.
- Pure, deterministic; round-trips, clamping, and all three estimators are unit-tested.

### 5.2 Clip model & storage (`VideoClip` SwiftData + `VideoLibrary`)
- `@Model VideoClip { @Attribute(.unique) var sessionId: UUID; var id: UUID; var relativePath: String
  (under Videos/); var offsetSeconds: Double; var durationSeconds: Double; var sourceRaw: String
  (phone | timestampImport | manualImport); var aligned: Bool; var createdEpoch: Double; var schemaTag: Int }`.
  Uniqueness on `sessionId` (one clip per session; upsert). Registered in **both** `Persistence.swift`
  `Schema([...])` arrays. Additive lightweight migration.
- `VideoLibrary` (model context): `set(forSession:...)` — **confirm-on-replace** at the call site, and it
  **deletes the previous copied file** before writing the new row (no orphan leak); `clip(forSession:)`;
  `resolveURL(_ clip:) -> URL?` (`<AppSupport>/Videos/` + `relativePath`; nil if the file is gone →
  re-import prompt).

### 5.3 Capture (phone path — `SessionVideoRecorder`)
- A **dedicated** `AVCaptureSession` + `AVCaptureMovieFileOutput` on its **own queue**, recording to
  `Videos/<sessionUUID>.mov`, started/stopped with the recording lifecycle (an opt-in toggle). Captures the
  first-frame host time (§4.2) → precise `offset`; on stop, `VideoLibrary.set` a `.phone` clip.
- **Isolation guarantee is "won't *crash* the run," not "won't degrade":** the capture session shares no
  clock or lifecycle dependency with `RecordingCoordinator`; all capture errors are caught and swallowed so
  telemetry keeps logging. **Thermal caveat:** camera + `CLLocationManager` + CoreMotion together raise
  thermal state, which the pipeline already tracks (`worstThermalState`) and which can degrade GPS/motion
  sampling *without* firing a capture error. So capture is opt-in, foreground-only, and surfaces a thermal
  note. Requires `NSCameraUsageDescription`.

### 5.4 Import (action-cam / any — `VideoImporter`)
- Document picker (files) or PHPicker (Photos) → **copy** the asset into `Videos/<uuid>.mov` immediately
  (PHPicker's temp URL is consumed at once) → read `AVAsset.duration` + `.creationDate` metadata → `VideoClip`
  with `source = .timestampImport` (offset via `estimateOffset`, `aligned = false`) or `.manualImport`
  (neutral offset, `aligned = false`). Photos path requires `NSPhotoLibraryUsageDescription`.

### 5.5 Align (`VideoAlignView`)
- Plays the clip (`AVPlayer`) beside the telemetry replay; scrub the video to a known moment and tap "sync
  here" at the current `replay.t` → `offsetFromAlignment` → persist (`aligned = true`); a ±0.1 s nudge
  fine-tunes. A one-tap "align to lap start" pre-seeks the replay to the lap-start crossing.

### 5.6 Review (`VideoReviewPanel`)
- Binds to `replay.t`/`rate`/`isPlaying`. **Playing:** seek once to `videoTime(replay.t)`, set
  `player.rate = replay.rate`, and let the video run as its own clock; only re-seek if measured drift
  exceeds a threshold (~0.15 s). **Scrubbing / corner-jump (not playing):** `player.seek(to:, toleranceBefore:,
  toleranceAfter:)` with a small non-zero tolerance to the mapped time. Seeks outside `[0, duration]` show
  "no footage here." This is what makes lockstep playback actually work (no 60 Hz seek thrash).

## 6. Component decomposition

| Unit | Kind | Responsibility |
|---|---|---|
| `VideoSync` | pure | session↔video mapping + offset estimators (unit-tested) |
| `VideoClip` + `VideoLibrary` | SwiftData | one clip per session; copy-file storage; upsert + old-file delete |
| `SessionVideoRecorder` | AVFoundation | isolated phone capture; precise offset via first-frame host time |
| `VideoImporter` | AVFoundation | copy import + AVAsset-metadata offset estimate |
| `VideoAlignView` | SwiftUI/AVKit | manual align (match a moment → offset) |
| `VideoReviewPanel` | SwiftUI/AVKit | replay-synced video: play-in-lockstep, seek-on-scrub |
| `SessionAnalysisViewModel.sessionTime(atStation:)` | @MainActor | corner→session-time accessor (new surface) |
| record + Session Map wiring | SwiftUI | capture toggle, import/align entry, review panel |

`VideoSync` + its estimators + `VideoLibrary` (in-memory container) are unit-tested; capture/import/playback/
align are build-gated + a device checklist.

## 7. Data flow

- **Phone capture:** record toggle on → isolated `SessionVideoRecorder` films → on stop, `.phone` clip with
  precise offset.
- **Import:** Session Map → import → copy + estimate → `VideoLibrary.set` (confirm if replacing).
- **Align:** Session Map → align → match a moment → offset saved (`aligned = true`).
- **Review:** replay head → `VideoReviewPanel` plays-in-lockstep / seeks-on-scrub via `VideoSync`.

## 8. Error handling & edge cases

- **No clip:** the video panel/entry is absent.
- **Missing / moved file:** `resolveURL` nil → "re-import video" prompt, no crash.
- **Unaligned import (`aligned == false`):** review still plays but shows a "sync not confirmed — align it"
  affordance; the estimate may be off.
- **Video shorter than the session / seek outside clip:** `videoTime` returns nil → "no footage here."
- **Capture failure / camera denied:** telemetry recording continues (won't crash); a note. **Thermal:**
  surfaced (§5.3), may degrade sampling.
- **Photos / camera permission denied:** import/capture disabled with an explanation.
- **Re-import over an exact/aligned clip:** **confirm-on-replace**; on confirm, the old copied file is
  deleted (no orphan) and the new offset replaces it.
- **Whole-trace / no-lap session:** review works off `replay.t`; "align to lap start" falls back to the
  trace start; corner-jump absent if no corners.

## 9. Data & persistence / config

- **New `VideoClip`** — additive lightweight migration; registered in both `Persistence.swift` schema arrays.
- **Info.plist:** `NSCameraUsageDescription` + `NSPhotoLibraryUsageDescription`. Video files in
  `<AppSupport>/Videos/`, backup-excluded, deletable per session (copies only — no external references).

## 10. Testing strategy

- **`VideoSync` (pure):** mapping round-trips (`sessionTime(videoTime(t)) == t`), out-of-range → nil,
  `offsetFromCapture`, `estimateOffset` from known epochs, `offsetFromAlignment` from a matched pair.
- **`VideoLibrary`:** in-memory `ModelContainer` — upsert one-clip-per-session, replace-deletes-old,
  app-storage `resolveURL` for the copied path.
- **Capture / import / playback / align:** device + visual (manual checklist); build-gated compilation.

## 11. Risks & open choices

- **Phone-capture coexistence & thermal** (§5.3): the riskiest, most device-bound piece — validate early on
  device. Isolation prevents crashes; thermal can still degrade sampling.
- **Camera clock drift** (GoPro): a single constant offset assumes equal clock rates; ~30–90 ms over a
  10–30 min clip (≈1–3 frames), fine for corner review and neutralized by re-aligning near the region of
  interest. Two-point rate align deferred.
- **AVAsset creation-date timezone ambiguity** (§4.3): mitigated by the neutral-offset + "not aligned"
  fallback and the always-available manual align.
- **Storage** growth — per-session delete + nukeable `Videos/`.
- **Least CI-provable SP** — a heavier manual device checklist than SP1–SP4.

## 12. Success criteria

- A session can get video three ways (phone capture, action-cam import, any import); each produces a
  `VideoClip` with a working offset (phone: no align needed; imports: estimate + align).
- On the Session Map, **playing** the replay plays the video in lockstep (no seek thrash), and **scrubbing**
  or jumping to a corner moves the video to the matching frame.
- The manual align sets/corrects the offset; re-import confirms before replacing and leaves no orphan file.
- `VideoSync` round-trips and clamps correctly (unit-tested); everything degrades honestly (no clip, missing
  file, unaligned, out-of-range, permission denied) and **never crashes a telemetry run**.
- Completing SP5 finishes the five-sub-project roadmap; what remains is on-device validation + ship.
