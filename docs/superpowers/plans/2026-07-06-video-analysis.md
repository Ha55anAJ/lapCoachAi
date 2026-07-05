# Video Analysis (SP5) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans. Steps use checkbox (`- [ ]`).

**Goal:** Video synced to telemetry for per-corner review — three ingest paths (phone capture / action-cam import / any import) unified by one sync-offset model, with a replay-synced video panel on the Session Map.

**Architecture:** Pure `VideoSync` (session↔video time) + `VideoClip`/`VideoLibrary` (one clip per session, copy-file storage) + `SessionAnalysisViewModel.sessionTime(atStation:)` are unit-tested; `VideoImporter`, `SessionVideoRecorder`, `VideoReviewPanel`, `VideoAlignView` are AVFoundation, build-gated + a device checklist.

**Tech Stack:** Swift 5 (iOS 26), AVFoundation/AVKit, SwiftData, SwiftUI, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-07-06-video-analysis-design.md`.

## Global Constraints

- iOS 26; Swift 5; `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`. New `.swift` under `lapCoachAi/` auto-include. Swift Testing only. SourceKit "No such module 'Testing'" / "Cannot find type X" are false positives outside `xcodebuild`.
- Per-suite `-only-testing` foreground runs. One commit per task, ending verbatim with:
  ```
  Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB
  ```
- **Correctness rules the spec locked in:** (a) review PLAYS the video at `replay.rate` and only drift-corrects; SCRUB/corner-jump uses a tolerant seek (no 60Hz seek thrash); (b) imports are COPIED into `Videos/` (no security-scoped bookmarks); (c) `VideoLibrary.set` upserts by sessionId and deletes the previous file; (d) `estimateOffset` uses AVAsset `.creationDate` metadata, neutral fallback; (e) capture is isolated (won't crash the run) with a thermal caveat.
- **Device-bound honesty:** Tasks 4–7 (AVFoundation) get a whole-app **build gate** (compile) + the manual device checklist; they are not unit-asserted. Tasks 1–3 are unit-tested.

## Frozen SP1–SP4 interfaces (already in the module — do NOT redefine)

```swift
struct LapSession { var id: UUID; var date: Date; var telemetryFileName: String?
  var anchorWallEpoch: Double?; var anchorUptime: Double?; var trackId: UUID?; var userId: String?; var state: String }
final class ReplayController: ObservableObject { @Published private(set) var t: SessionTime
  var rate: Double; @Published private(set) var isPlaying: Bool; func seek(to: SessionTime); func play(); func pause() }
struct Corner { var index: Int; var apexS: Double; /* … */ }
// SessionAnalysisViewModel (@MainActor) has private projectedByLap:[Int:[AlongTrack.ProjectedFix]], private bestLapNumber:Int?,
//   published corners:[Corner]. AlongTrack.ProjectedFix { s; t: SessionTime; speed; crossTrack }.
// PersistenceController.shared.container; schema in Persistence.swift (two Schema([...]) arrays).
// SessionStore.telemetryDirectory() → <AppSupport>/Telemetry/. Use <AppSupport>/Videos/ for clips.
```

---

### Task 1: `VideoSync` — session↔video time mapping + offset estimators

**Files:** Create `lapCoachAi/Video/VideoSync.swift`; Test `lapCoachAiTests/VideoSyncTests.swift`.

**Interfaces — Produces:**
```swift
enum VideoSource: String, Codable, Equatable { case phone, timestampImport, manualImport }
enum VideoSync {
  static func videoTime(sessionTime: Double, offset: Double, duration: Double) -> Double?
  static func sessionTime(videoTime: Double, offset: Double) -> Double
  static func offsetFromCapture(firstFrameSessionTime: Double) -> Double
  static func estimateOffset(anchorWallEpoch: Double, videoCreationEpoch: Double) -> Double
  static func offsetFromAlignment(sessionTime: Double, videoTime: Double) -> Double
}
```

- [ ] **Step 1: Write the failing test** `VideoSyncTests.swift`:
```swift
import Testing
@testable import lapCoachAi

@Suite struct VideoSyncTests {
    @Test func mapsAndRoundTrips() {
        // offset +5: session t=10 → video t=15; back to 10.
        let v = VideoSync.videoTime(sessionTime: 10, offset: 5, duration: 60)
        #expect(v == 15)
        #expect(VideoSync.sessionTime(videoTime: 15, offset: 5) == 10)
    }
    @Test func outOfClipIsNil() {
        #expect(VideoSync.videoTime(sessionTime: 100, offset: 5, duration: 60) == nil)   // 105 > 60
        #expect(VideoSync.videoTime(sessionTime: -10, offset: 5, duration: 60) == nil)    // -5 < 0
    }
    @Test func captureOffsetNegatesFirstFrame() {
        // First frame at session t=2 → offset -2 so video t=0 maps to session t=2.
        let off = VideoSync.offsetFromCapture(firstFrameSessionTime: 2)
        #expect(off == -2)
        #expect(VideoSync.sessionTime(videoTime: 0, offset: off) == 2)
    }
    @Test func importEstimateFromEpochs() {
        // Video started 3 s before the session anchor → offset +3 (session t=0 is 3 s into the video).
        #expect(VideoSync.estimateOffset(anchorWallEpoch: 1000, videoCreationEpoch: 997) == 3)
    }
    @Test func alignmentOffsetFromMatchedPair() {
        // At session t=8 the frame shown is video t=12 → offset 4.
        #expect(VideoSync.offsetFromAlignment(sessionTime: 8, videoTime: 12) == 4)
    }
}
```

- [ ] **Step 2: Run → FAIL.** **Step 3: Create `VideoSync.swift`:**
```swift
// VideoSync.swift
// LapCoachAI (SP5) — pure session↔video time mapping + the three offset estimators. Spec §5.1.
import Foundation

enum VideoSource: String, Codable, Equatable { case phone, timestampImport, manualImport }

enum VideoSync {
    /// videoTime = sessionTime + offset, or nil when outside [0, duration] ("no footage here").
    static func videoTime(sessionTime: Double, offset: Double, duration: Double) -> Double? {
        let v = sessionTime + offset
        return (v >= 0 && v <= duration) ? v : nil
    }
    static func sessionTime(videoTime: Double, offset: Double) -> Double { videoTime - offset }
    static func offsetFromCapture(firstFrameSessionTime: Double) -> Double { -firstFrameSessionTime }
    static func estimateOffset(anchorWallEpoch: Double, videoCreationEpoch: Double) -> Double {
        anchorWallEpoch - videoCreationEpoch
    }
    static func offsetFromAlignment(sessionTime: Double, videoTime: Double) -> Double { videoTime - sessionTime }
}
```

- [ ] **Step 4: Run → PASS. Step 5: Commit** (`feat(video): VideoSync — session↔video time mapping + offset estimators`).

---

### Task 2: `VideoClip` (SwiftData) + `VideoLibrary` + schema registration

**Files:** Create `lapCoachAi/Models/VideoClip.swift`, `lapCoachAi/Video/VideoLibrary.swift`; Modify `lapCoachAi/Utilities/Persistence.swift` (both `Schema([...])`); Test `lapCoachAiTests/VideoLibraryTests.swift`.

**Interfaces — Produces:**
```swift
@Model final class VideoClip { @Attribute(.unique) var sessionId: UUID; var id: UUID; var relativePath: String
  var offsetSeconds: Double; var durationSeconds: Double; var sourceRaw: String; var aligned: Bool
  var createdEpoch: Double; var schemaTag: Int }
@MainActor struct VideoLibrary { init(context: ModelContext)
  static func videosDir() -> URL
  func set(sessionId: UUID, relativePath: String, offsetSeconds: Double, durationSeconds: Double, source: VideoSource, aligned: Bool)
  func clip(forSession: UUID) -> VideoClip?
  func resolveURL(_ clip: VideoClip) -> URL? }
```

- [ ] **Step 1: Write the failing test** `VideoLibraryTests.swift`:
```swift
import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@MainActor
@Suite("VideoLibrary", .serialized)
struct VideoLibraryTests {
    private func ctx() throws -> ModelContext {
        let schema = Schema([LapSession.self, LapData.self, TrackModel.self, TrackGate.self, VideoClip.self])
        let c = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        return ModelContext(c)
    }
    @Test func upsertOneClipPerSession() throws {
        let lib = VideoLibrary(context: try ctx())
        let sid = UUID()
        lib.set(sessionId: sid, relativePath: "a.mov", offsetSeconds: 1, durationSeconds: 60, source: .manualImport, aligned: false)
        lib.set(sessionId: sid, relativePath: "b.mov", offsetSeconds: 2, durationSeconds: 60, source: .manualImport, aligned: true)
        let clip = lib.clip(forSession: sid)
        #expect(clip != nil)
        #expect(clip?.relativePath == "b.mov")     // replaced, not duplicated
        #expect(clip?.aligned == true)
        #expect(clip?.offsetSeconds == 2)
    }
    @Test func resolveURLNilForMissingFile() throws {
        let lib = VideoLibrary(context: try ctx())
        let sid = UUID()
        lib.set(sessionId: sid, relativePath: "nope.mov", offsetSeconds: 0, durationSeconds: 1, source: .manualImport, aligned: false)
        #expect(lib.resolveURL(lib.clip(forSession: sid)!) == nil)   // no file on disk → nil (re-import prompt)
    }
}
```

- [ ] **Step 2: Run → FAIL. Step 3: Create `VideoClip.swift`:**
```swift
// VideoClip.swift
// LapCoachAI (SP5) — one persisted video clip per session (copied file + sync offset). Spec §5.2.
import Foundation
import SwiftData

@Model final class VideoClip {
    @Attribute(.unique) var sessionId: UUID
    var id: UUID = UUID()
    var relativePath: String
    var offsetSeconds: Double
    var durationSeconds: Double
    var sourceRaw: String
    var aligned: Bool
    var createdEpoch: Double = 0
    var schemaTag: Int = 1

    init(sessionId: UUID, relativePath: String, offsetSeconds: Double, durationSeconds: Double,
         sourceRaw: String, aligned: Bool) {
        self.sessionId = sessionId; self.relativePath = relativePath
        self.offsetSeconds = offsetSeconds; self.durationSeconds = durationSeconds
        self.sourceRaw = sourceRaw; self.aligned = aligned
    }
    var source: VideoSource { VideoSource(rawValue: sourceRaw) ?? .manualImport }
}
```

- [ ] **Step 4: Create `VideoLibrary.swift`:**
```swift
// VideoLibrary.swift
// LapCoachAI (SP5) — upsert one clip per session; copy-file storage under <AppSupport>/Videos/;
// replace deletes the previous file (no orphan). Spec §5.2.
import Foundation
import SwiftData

@MainActor
struct VideoLibrary {
    let context: ModelContext
    init(context: ModelContext) { self.context = context }

    static func videosDir() -> URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("Videos", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var v = URLResourceValues(); v.isExcludedFromBackup = true
            var d = dir; try? d.setResourceValues(v)
        }
        return dir
    }

    func clip(forSession sessionId: UUID) -> VideoClip? {
        let all = (try? context.fetch(FetchDescriptor<VideoClip>())) ?? []
        return all.first { $0.sessionId == sessionId }
    }

    func resolveURL(_ clip: VideoClip) -> URL? {
        let url = Self.videosDir().appendingPathComponent(clip.relativePath)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Upsert by sessionId; on replace, delete the previous copied file first.
    func set(sessionId: UUID, relativePath: String, offsetSeconds: Double, durationSeconds: Double,
             source: VideoSource, aligned: Bool) {
        if let existing = clip(forSession: sessionId) {
            if existing.relativePath != relativePath {
                try? FileManager.default.removeItem(at: Self.videosDir().appendingPathComponent(existing.relativePath))
            }
            existing.relativePath = relativePath; existing.offsetSeconds = offsetSeconds
            existing.durationSeconds = durationSeconds; existing.sourceRaw = source.rawValue; existing.aligned = aligned
        } else {
            context.insert(VideoClip(sessionId: sessionId, relativePath: relativePath, offsetSeconds: offsetSeconds,
                                     durationSeconds: durationSeconds, sourceRaw: source.rawValue, aligned: aligned))
        }
        try? context.save()
    }
}
```

- [ ] **Step 5: Register** `VideoClip.self` in **both** `Persistence.swift` `Schema([...])` arrays.
- [ ] **Step 6: Run → PASS. Step 7: Commit** (`feat(video): VideoClip + VideoLibrary (one clip/session, copy storage) + schema reg`).

---

### Task 3: `SessionAnalysisViewModel.sessionTime(atStation:)` — corner→session-time accessor

**Files:** Modify `lapCoachAi/ViewModels/SessionAnalysisViewModel.swift`; Test add to `lapCoachAiTests/SessionAnalysisCornerTests.swift`.

**Interfaces — Produces:** `func sessionTime(atStation s: Double) -> SessionTime?` (interpolates the reference lap's projected `(s,t)`; used for corner-jump).

- [ ] **Step 1: Add the test** to `SessionAnalysisCornerTests` (reuses its fixture):
```swift
    @Test func sessionTimeAtStationIsWithinTheReferenceLap() async throws {
        let container = try makeContainer()
        let fixture = makeFixture()
        let id = UUID()
        let (dir, fileName) = try await writeTrace(fixture, sessionId: id)
        defer { try? FileManager.default.removeItem(at: dir) }
        let session = insertSession(into: container, id: id, fileName: fileName, state: "complete", fixtureLaps: fixture.laps)
        let vm = SessionAnalysisViewModel(session: session, container: container, telemetryDirectory: dir)
        vm.load()
        // A station in the middle of the loop maps to a session time inside the reference lap.
        if let apexS = vm.corners.first?.apexS, let t = vm.sessionTime(atStation: apexS) {
            #expect(t >= 0)
        } else { Issue.record("expected a corner + a session time") }
    }
```

- [ ] **Step 2: Run → FAIL. Step 3: Add the method** to `SessionAnalysisViewModel` (below `headStation(atSessionTime:)`):
```swift
    /// Session time at an along-track station on the reference lap (for video corner-jump). Nil if unloaded.
    func sessionTime(atStation s: Double) -> SessionTime? {
        guard let ref = bestLapNumber, let fixes = projectedByLap[ref], let first = fixes.first, let last = fixes.last else { return nil }
        if s <= first.s { return first.t }
        if s >= last.s { return last.t }
        for i in 1..<fixes.count where fixes[i].s >= s {
            let a = fixes[i - 1], b = fixes[i]
            let span = b.s - a.s
            let f = span > 0 ? (s - a.s) / span : 0
            return a.t + (b.t - a.t) * f
        }
        return last.t
    }
```

- [ ] **Step 4: Run → PASS. Step 5: Commit** (`feat(video): SessionAnalysisViewModel.sessionTime(atStation:) for corner-jump`).

---

### Task 4: `VideoImporter` — copy + AVAsset-metadata offset (device-bound)

**Files:** Create `lapCoachAi/Video/VideoImporter.swift`; **build gate only.**

- [ ] **Step 1: Create `VideoImporter.swift`** (copies a picked URL into `Videos/`, reads duration + creationDate, returns the values for `VideoLibrary.set`):
```swift
// VideoImporter.swift
// LapCoachAI (SP5) — copy an imported clip into Videos/ and estimate its sync offset from AVAsset
// metadata (not the filesystem date). Neutral offset when the metadata is missing/ambiguous. Spec §5.4.
import Foundation
import AVFoundation

enum VideoImporter {
    struct Imported { var relativePath: String; var duration: Double; var offset: Double; var source: VideoSource; var aligned: Bool }

    /// Copy `sourceURL` into Videos/<uuid>.mov and estimate the offset vs the session anchor.
    static func importClip(from sourceURL: URL, sessionAnchorWallEpoch: Double?) async -> Imported? {
        let name = "\(UUID().uuidString).mov"
        let dest = VideoLibrary.videosDir().appendingPathComponent(name)
        do { try FileManager.default.copyItem(at: sourceURL, to: dest) } catch { return nil }

        let asset = AVURLAsset(url: dest)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        var offset = 0.0
        var source: VideoSource = .manualImport
        var aligned = false
        if let anchor = sessionAnchorWallEpoch,
           let created = try? await asset.load(.creationDate)?.load(.dateValue) ?? nil {
            offset = VideoSync.estimateOffset(anchorWallEpoch: anchor, videoCreationEpoch: created.timeIntervalSince1970)
            source = .timestampImport   // an estimate — still needs confirming via align
        }
        return Imported(relativePath: name, duration: duration, offset: offset, source: source, aligned: aligned)
    }
}
```

- [ ] **Step 2: Whole-app build gate** (`xcodebuild build ...`). Expected SUCCEEDED. **Step 3: Commit** (`feat(video): VideoImporter — copy + AVAsset-metadata offset estimate`).

---

### Task 5: `SessionVideoRecorder` — isolated phone capture (device-bound)

**Files:** Create `lapCoachAi/Video/SessionVideoRecorder.swift`; Modify Info.plist (`NSCameraUsageDescription`); **build gate only.**

- [ ] **Step 1: Add `NSCameraUsageDescription`** to `lapCoachAi/Info.plist` (`"LapCoachAI films your run to review each corner against the telemetry."`).
- [ ] **Step 2: Create `SessionVideoRecorder.swift`** — a dedicated `AVCaptureSession` + `AVCaptureMovieFileOutput` on its own queue; captures `systemUptime` at start (offset via `anchorUptime`); all errors swallowed so telemetry never crashes (spec §5.3). Sub-frame PTS precision is a noted refinement; the manual align covers residual error.
```swift
// SessionVideoRecorder.swift
// LapCoachAI (SP5) — optional phone capture alongside recording, fully isolated so a camera error can
// never crash a telemetry run. Offset from the start systemUptime vs the session anchorUptime. Spec §5.3.
import Foundation
import AVFoundation

@MainActor
final class SessionVideoRecorder: NSObject, AVCaptureFileOutputRecordingDelegate {
    private let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "video.capture")
    private(set) var relativePath: String?
    private(set) var startUptime: Double?
    var onFinish: ((_ relativePath: String, _ startUptime: Double) -> Void)?

    func start(anchorUptime: Double) {
        queue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            if let cam = AVCaptureDevice.default(for: .video),
               let input = try? AVCaptureDeviceInput(device: cam), self.session.canAddInput(input) {
                self.session.addInput(input)
            }
            if self.session.canAddOutput(self.output) { self.session.addOutput(self.output) }
            self.session.commitConfiguration()
            self.session.startRunning()
            let name = "\(UUID().uuidString).mov"
            let url = VideoLibrary.videosDir().appendingPathComponent(name)
            DispatchQueue.main.async {
                self.relativePath = name
                self.startUptime = ProcessInfo.processInfo.systemUptime
                self.output.startRecording(to: url, recordingDelegate: self)
            }
        }
    }

    func stop() { if output.isRecording { output.stopRecording() } }

    nonisolated func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                                from connections: [AVCaptureConnection], error: Error?) {
        Task { @MainActor in
            self.session.stopRunning()
            if error == nil, let name = self.relativePath, let up = self.startUptime {
                self.onFinish?(name, up)   // caller computes offset = -(up - anchorUptime) and persists
            }
        }
    }
}
```

- [ ] **Step 3: Build gate. Step 4: Commit** (`feat(video): SessionVideoRecorder — isolated phone capture (camera usage key)`).

---

### Task 6: `VideoReviewPanel` + `VideoAlignView` — play-in-lockstep / seek-on-scrub (device-bound)

**Files:** Create `lapCoachAi/Views/VideoReviewPanel.swift`, `lapCoachAi/Views/VideoAlignView.swift`; **build gate only.**

- [ ] **Step 1: Create `VideoReviewPanel.swift`** — an `AVPlayer` bound to `ReplayController`; **plays** at `replay.rate` and drift-corrects, **seeks tolerantly** on scrub (spec §5.6):
```swift
// VideoReviewPanel.swift
// LapCoachAI (SP5) — replay-synced video. Playing → run at replay.rate + drift-correct; scrubbing →
// tolerant seek to the mapped time. Avoids 60Hz seek thrash. Spec §5.6.
import SwiftUI
import AVKit

struct VideoReviewPanel: View {
    let url: URL
    let offset: Double
    let duration: Double
    @ObservedObject var replay: ReplayController
    @State private var player: AVPlayer

    init(url: URL, offset: Double, duration: Double, replay: ReplayController) {
        self.url = url; self.offset = offset; self.duration = duration; self.replay = replay
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        VideoPlayer(player: player)
            .frame(minHeight: 200)
            .cornerRadius(12)
            .onChange(of: replay.isPlaying) { _, playing in sync(force: true, play: playing) }
            .onChange(of: replay.t) { _, _ in sync(force: !replay.isPlaying, play: replay.isPlaying) }
            .onDisappear { player.pause() }
    }

    /// force = seek exactly (scrub); else only drift-correct during playback.
    private func sync(force: Bool, play: Bool) {
        guard let vt = VideoSync.videoTime(sessionTime: replay.t, offset: offset, duration: duration) else {
            player.pause(); return
        }
        let cur = player.currentTime().seconds
        if force || abs(cur - vt) > 0.15 {
            let tol = force ? CMTime(seconds: 0.03, preferredTimescale: 600) : CMTime(seconds: 0.2, preferredTimescale: 600)
            player.seek(to: CMTime(seconds: vt, preferredTimescale: 600), toleranceBefore: tol, toleranceAfter: tol)
        }
        if play { player.rate = Float(replay.rate) } else { player.pause() }
    }
}
```

- [ ] **Step 2: Create `VideoAlignView.swift`** — an `AVPlayer` + a "sync here" button that ties the current video time to the current `replay.t` (`VideoSync.offsetFromAlignment`) and calls back with the new offset + a ±0.1 s nudge. (Full SwiftUI/AVKit; build-gated.)
- [ ] **Step 3: Build gate. Step 4: Commit** (`feat(video): VideoReviewPanel + VideoAlignView — play-in-lockstep, seek-on-scrub, manual align`).

---

### Task 7: Wiring — Session Map video panel + import/align; Record capture toggle; Info.plist

**Files:** Modify `lapCoachAi/Views/SessionMapView.swift` (video panel + import/align entry), `lapCoachAi/Views/RecordSessionView.swift` (capture toggle) or `LiveTelemetryView`, `lapCoachAi/Info.plist` (`NSPhotoLibraryUsageDescription`); **build gate + device checklist.**

- [ ] **Step 1:** Add `NSPhotoLibraryUsageDescription` to Info.plist.
- [ ] **Step 2:** In `SessionMapView.readyContent`, add a video section: if `VideoLibrary(context: container).clip(forSession: session.id)` resolves a URL, show `VideoReviewPanel(url:, offset:, duration:, replay: replay)`; else an "Add video" button (document/Photos picker → `VideoImporter.importClip` → `VideoLibrary.set`) and, when a clip exists, an "Align" `NavigationLink` to `VideoAlignView`. Group to stay within the ViewBuilder child limit.
- [ ] **Step 3:** In the record flow (`LiveTelemetryView`), add a "Film this run" toggle that starts/stops a `SessionVideoRecorder` with the session `anchorUptime`; on finish, `VideoLibrary.set` a `.phone` clip with `offset = VideoSync.offsetFromCapture(firstFrameSessionTime: startUptime - anchorUptime)`.
- [ ] **Step 4: Whole-app build gate** (`xcodebuild build ...`) SUCCEEDED, then the full unit sweep (VideoSyncTests, VideoLibraryTests, SessionAnalysisCornerTests) green.
- [ ] **Step 5: Commit** (`feat(video): wire review/import/align into Session Map + capture toggle into record`).

---

## Manual verification (device — the AVFoundation pieces)

- [ ] Import a GoPro clip → it copies, estimates an offset; align it by scrubbing to the start/finish → the frame tracks the replay.
- [ ] Film a run with the phone toggle → the clip needs no align (offset from the session anchor).
- [ ] Play the replay → video plays in lockstep (no stutter); scrub → the frame jumps correctly; jump to a corner → the frame lands there.
- [ ] Re-import → confirm-on-replace; the old file is gone. Delete the file on disk → "re-import" prompt, no crash.
- [ ] Filming never interrupts telemetry; watch the thermal note under sustained capture.

## Success criteria (spec §12)

Three ingest paths each yield a working `VideoClip`; replay plays the video in lockstep and scrub/corner-jump seeks to the frame; align sets/corrects the offset; re-import confirms + leaves no orphan; `VideoSync` unit-tested; nothing crashes a telemetry run. **SP5 completes the five-sub-project roadmap.**
