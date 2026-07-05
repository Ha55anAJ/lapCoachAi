# Sub-project 5 — Video Analysis (Design Spec)

**Status:** Draft for review · **Date:** 2026-07-06 · **Depends on:** SP1–SP4, all complete. **Last sub-project of the roadmap.**

## 1. Thesis

Add video, **synced to the telemetry**, so a corner can be watched at the exact frame it happened. Three
ingest paths — **phone records during the run**, **action-cam / GoPro import**, **any-clip import** — all
reduce to **one model**: a `VideoClip` carrying a single **sync offset** that maps session time ↔ video
time. The per-corner review then seeks the player to `videoTime(sessionTime)` as the SP2 replay head moves.
The paths differ only in how the offset is *initially* obtained; a manual align can always correct it.

**Grounded in SP1.** `LapSession.anchorWallEpoch` (the wall-clock epoch at session t=0, which SP1 already
stores and even labels "video-sync anchor") is the pivot: a session moment `t_s` happened at wall clock
`anchorWallEpoch + t_s`, and a video moment `t_v` at `videoStartEpoch + t_v`; aligning them gives the offset.

**Honesty — the least unit-testable SP.** Only the sync *math* (`VideoSync`) is cleanly testable. Capture
(`AVCaptureSession`), playback/seeking (`AVPlayer`), import, and manual alignment are inherently visual and
device-bound — they get a **build gate + a device checklist**, not green-CI proof. SP5 also assumes the
telemetry is trustworthy (still device-unvalidated).

## 2. Goals & non-goals

**Goals (SP5)**
- **`VideoSync`** — pure session↔video time mapping + initial-offset estimators, unit-tested.
- **Three ingest paths** unified by `VideoClip { offset, source }`: phone-capture (exact offset),
  timestamp import (estimated offset), any-clip import (manual offset).
- **Manual align** to set/correct the offset by matching a known moment.
- **Per-corner / replay-synced video panel** on the Session Map.

**Non-goals (deferred)**
- Automatic visual/audio sync (detect a landmark or engine-rev spike to auto-align) — manual align now; auto later.
- Per-frame computer vision (line detection from video) — future.
- Video export / overlay rendering (burning telemetry onto video) — future.
- Multi-camera. Cloud video upload/sharing.
- Correcting camera **clock drift** over a long clip with a two-point (rate) align — single constant offset
  now; note the limit (§11).

## 3. What SP5 consumes (frozen SP1–SP4 interfaces — verified present)

- `LapSession { id: UUID; date: Date; telemetryFileName: String?; anchorWallEpoch: Double?;
  anchorUptime: Double?; trackId: UUID?; userId: String?; state: String }` — `anchorWallEpoch` is the sync
  pivot.
- `TelemetryReader(fileURL:) throws` exposes `let header: TelemetryHeader` (also carries `anchorWallEpoch`)
  — a fallback anchor source.
- SP2 replay: `ReplayController.t: SessionTime` (the scrubbable session-time head), `RenderedLap`
  (`lapStart/lapEnd: SessionTime`), and the Session Map transport already scrub `replay.t`. The video panel
  binds to `replay.t`.
- SP3a `Corner.apexS` + the VM's per-lap projected fixes `(s, t)` — to jump the replay (and thus the video)
  to a corner's session time.
- `PersistenceController.shared.container`; the schema lives in `Persistence.swift` (two `Schema([...])`).

## 4. Confirmed design decisions

1. **One offset model.** `videoTime = sessionTime + offset`; `sessionTime = videoTime − offset`. Every
   ingest path yields an `offset`; only its provenance differs. A `VideoClip.source` records which.
2. **Phone-capture offset is exact.** When the phone films during the run, the movie is written alongside
   the telemetry and its start is stamped from the same session anchor → `offset` is computed, not guessed.
3. **Import offset is estimated then correctable.** From the file's creation timestamp vs `anchorWallEpoch`
   (coarse, assumes roughly-synced device clocks); the manual align refines it. Any-clip import starts at a
   neutral offset and relies entirely on the align.
4. **Manual align is always available** and authoritative: match a known session moment (start/finish
   crossing time, or any scrubbed replay position) to the visible video frame → `offset = t_v − t_s`.
5. **Files live in app storage; imports are copied (or security-scoped bookmarked).** A `VideoClip` persists
   the reference; a missing/moved file degrades to a re-import prompt, never a crash.
6. **Review reuses the SP2 replay.** The video panel seeks `AVPlayer` to `videoTime(replay.t)` on head
   change; per-corner review = scrub the existing replay to the corner, video follows. No new timeline.

## 5. Domain design

### 5.1 Sync (`VideoSync`, pure)
- `videoTime(sessionTime: Double, offset: Double, duration: Double) -> Double` — `sessionTime + offset`,
  clamped to `[0, duration]`; returns nil-equivalent (a sentinel or optional) when out of the clip.
- `sessionTime(videoTime: Double, offset: Double) -> Double` — `videoTime − offset`.
- `estimateOffset(anchorWallEpoch: Double, videoStartEpoch: Double) -> Double` — `anchorWallEpoch − videoStartEpoch`.
- `offsetFromAlignment(sessionTime: Double, videoTime: Double) -> Double` — `videoTime − sessionTime`.
- Pure, deterministic, fully unit-tested (mapping round-trips, clamping, both estimators).

### 5.2 Clip model & storage (`VideoClip` SwiftData + `VideoLibrary`)
- `@Model VideoClip { id: UUID; @Attribute(.unique) sessionId-scoped? no — one session may have one clip:
  keyed by (sessionId); sessionId: UUID; storageRef: Data /* security-scoped bookmark or relative-path
  bytes */; isBookmarked: Bool; offsetSeconds: Double; durationSeconds: Double; sourceRaw: String
  (phone/timestampImport/manualImport); createdEpoch: Double; schemaTag: Int }`. Additive migration;
  registered in **both** `Persistence.swift` `Schema([...])` arrays.
- `VideoLibrary` (model context): `set(forSession:...)` (upsert — one clip per session), `clip(forSession:)`,
  `resolveURL(_ clip:) -> URL?` (resolve bookmark / app-storage path, handling stale bookmarks).

### 5.3 Capture (phone path — `SessionVideoRecorder`)
- An `AVCaptureSession` + `AVCaptureMovieFileOutput` recording to `<AppSupport>/Videos/<sessionUUID>.mov`,
  started/stopped with the recording lifecycle (a toggle in the record flow). On stop, create a `VideoClip`
  with `source = .phone` and `offset` from the capture-start session time (exact). **Coexistence & failure:**
  runs only in the foreground; camera + `CLLocationManager` + motion is heavy, so it is opt-in and, on any
  capture error, **the telemetry recording continues without video** (video is never allowed to break a run).
  Requires camera permission (`NSCameraUsageDescription`).

### 5.4 Import (action-cam / any — `VideoImporter`)
- A file/Photos picker → copy into `<AppSupport>/Videos/` (or retain a security-scoped bookmark for large
  files) → read the asset's `duration` and creation date → `VideoClip` with `source = .timestampImport`
  (offset via `estimateOffset`) or `.manualImport` (neutral offset). Requires photo-library permission for
  the Photos path (`NSPhotoLibraryUsageDescription`).

### 5.5 Align (`VideoAlignView`)
- Plays the clip (`AVPlayer`) beside the telemetry replay; the user scrubs the video to the frame of a known
  moment and taps "sync here" at the current `replay.t` → `offsetFromAlignment` → persist. A ±0.1 s nudge
  fine-tunes. A one-tap "align to start/finish" pre-seeks the replay to the lap start crossing.

### 5.6 Review (`VideoReviewPanel`)
- On the Session Map, an `AVPlayer` view that, whenever `replay.t` changes, seeks to
  `VideoSync.videoTime(replay.t, offset, duration)` (skips seeks outside the clip). Scrubbing the replay (or
  jumping to a corner) moves the frame; playing the replay plays the video in lockstep.

## 6. Component decomposition

| Unit | Kind | Responsibility |
|---|---|---|
| `VideoSync` | pure | session↔video time mapping + offset estimators (unit-tested) |
| `VideoClip` + `VideoLibrary` | SwiftData | one clip per session; URL resolution; upsert |
| `SessionVideoRecorder` | AVFoundation | optional phone capture alongside recording (exact offset) |
| `VideoImporter` | AVFoundation | import + copy/bookmark + estimated offset |
| `VideoAlignView` | SwiftUI/AVKit | manual align (match a moment → offset) |
| `VideoReviewPanel` | SwiftUI/AVKit | replay-synced video frame on the Session Map |
| record + Session Map wiring | SwiftUI | capture toggle, import/align entry, review panel |

`VideoSync` is fully unit-tested; `VideoLibrary` via in-memory container; capture/import/playback/align are
build-gated + a device checklist.

## 7. Data flow

- **Phone capture:** record toggle on → `SessionVideoRecorder` films → on stop, `VideoLibrary.set` a
  `.phone` clip (exact offset).
- **Import:** Session Map → import → `VideoImporter` copies + estimates → `VideoLibrary.set`.
- **Align:** Session Map → align → match a moment → offset saved.
- **Review:** Session Map replay head → `VideoReviewPanel` seeks the player via `VideoSync`.

## 8. Error handling & edge cases

- **No clip for a session:** the video panel/entry is simply absent.
- **Missing / moved file (stale bookmark):** `resolveURL` returns nil → a "re-import video" prompt, no crash.
- **Offset unset / bad estimate:** falls back to the manual align; a visible "not aligned yet" state.
- **Video shorter than the session / seeks outside the clip:** clamp; the panel shows "no footage here."
- **Phone capture failure / permission denied:** telemetry recording continues without video; a note.
- **Photo-library / camera permission denied:** import/capture disabled with an explanation.
- **Large storage:** videos are big — app-storage under a nukeable `Videos/` dir; deleting a session's clip
  reclaims space.
- **Whole-trace / no-lap session:** review still works off `replay.t`; "align to start/finish" falls back to
  the trace start.

## 9. Data & persistence / config

- **New `VideoClip`** — additive lightweight migration; registered in both `Persistence.swift` schema arrays.
- **Info.plist:** add `NSCameraUsageDescription` (phone capture) and `NSPhotoLibraryUsageDescription`
  (Photos import). Video files in `<AppSupport>/Videos/`, excluded from backup, deletable per session.

## 10. Testing strategy

- **`VideoSync` (pure):** mapping round-trips (`sessionTime(videoTime(t)) == t`), clamping to `[0,duration]`,
  `estimateOffset` from known epochs, `offsetFromAlignment` from a matched pair.
- **`VideoClip` / `VideoLibrary`:** in-memory `ModelContainer` — upsert one-clip-per-session, URL resolution
  for the app-storage path (bookmark resolution is device-only, noted).
- **Capture / import / playback / align:** device + visual (manual checklist); build-gated compilation.

## 11. Risks & open choices

- **Phone-capture coexistence** (camera + location + motion): thermal/battery heavy; opt-in, foreground-only,
  and never allowed to break a telemetry run. The riskiest, most device-bound piece — validate early on device.
- **Camera clock drift** (GoPro): a single constant offset assumes video and session clocks run at the same
  rate; over a long clip they can drift. A two-point (rate + offset) align is the fix — deferred; noted so a
  long import isn't misread as perfectly synced.
- **Security-scoped bookmarks** for imported files can go stale (file moved/deleted) → re-import path.
- **Storage** growth from video — per-session delete + a nukeable `Videos/` dir.
- **Least CI-provable SP** — accept a heavier manual device checklist here than SP1–SP4.

## 12. Success criteria

- A session can get video three ways (phone capture, action-cam import, any import); each produces a
  `VideoClip` with a working offset.
- On the Session Map, scrubbing the replay (or jumping to a corner) **moves the video to the matching frame**;
  playing the replay plays the video in lockstep.
- The manual align sets/corrects the offset from a matched moment; phone-capture needs no align.
- `VideoSync` round-trips and clamps correctly (unit-tested); everything degrades honestly (no clip, missing
  file, unaligned, out-of-range, permission denied) and never breaks a telemetry run.
- Completing SP5 finishes the five-sub-project roadmap; what remains is on-device validation + ship, not new features.
